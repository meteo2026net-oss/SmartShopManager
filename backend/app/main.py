import hashlib
import json

from fastapi import Depends, FastAPI, HTTPException, status
from fastapi.middleware.cors import CORSMiddleware
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from app.config import settings
from app.database import get_db
from app.dependencies import get_current_user, require_company_membership
from app.models import Branch, CashAccount, CashTransaction, Company, Contact, Membership, Product, PurchaseLine, PurchaseOrder, PurchaseReceipt, RepairOrder, RepairPart, Sale, SaleLine, SalesReturn, SalesReturnLine, StockMovement, User, Warehouse
from app.schemas import BranchCreate, BranchResponse, CashAccountBalanceResponse, CashAccountCreate, CashAccountResponse, CashTransactionCreate, CashTransactionResponse, CompanyResponse, ContactCreate, ContactResponse, CustomerBalanceResponse, LoginRequest, ProductCreate, ProductResponse, PurchaseCreate, PurchaseReceiveCreate, PurchaseResponse, RepairCreate, RepairResponse, RepairTransition, SupplierBalanceResponse, SaleCreate, SaleResponse, SalesReturnCreate, SalesReturnResponse, StockBalanceResponse, StockMovementCreate, StockMovementResponse, TokenResponse, UserResponse, WarehouseCreate, WarehouseResponse, WorkspaceCreate
from app.security import create_access_token, hash_password, verify_password

app = FastAPI(title="SmartShopManager API", version="0.1.0", docs_url="/docs" if settings.app_env != "production" else None)
app.add_middleware(CORSMiddleware, allow_origins=settings.allowed_origins, allow_credentials=True, allow_methods=["GET", "POST", "PATCH", "DELETE"], allow_headers=["Authorization", "Content-Type", "X-Company-ID"])


@app.get("/health/live")
def live():
    return {"status": "ok", "service": "smartshopmanager-api"}


@app.get("/health/ready")
def ready(db: Session = Depends(get_db)):
    from sqlalchemy import text
    db.execute(text("SELECT 1"))
    return {"status": "ready", "database": "connected"}


@app.post(settings.api_v1_prefix + "/auth/register-workspace", response_model=TokenResponse, status_code=201)
def register_workspace(payload: WorkspaceCreate, db: Session = Depends(get_db)):
    email = payload.email.lower()
    if db.query(User).filter_by(email=email).first():
        raise HTTPException(status_code=409, detail="Email is already registered")
    currency = payload.currency_code.upper()
    if not currency.isalpha():
        raise HTTPException(status_code=422, detail="Currency code must contain three letters")
    user = User(email=email, full_name=payload.full_name.strip(), password_hash=hash_password(payload.password))
    company = Company(name=payload.company_name.strip(), base_currency=currency)
    db.add_all([user, company])
    db.flush()
    db.add(Membership(user_id=user.id, company_id=company.id, role="owner"))
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        raise HTTPException(status_code=409, detail="Workspace could not be created") from None
    token, expires = create_access_token(user.id)
    return TokenResponse(access_token=token, expires_in=expires)


@app.post(settings.api_v1_prefix + "/auth/login", response_model=TokenResponse)
def login(payload: LoginRequest, db: Session = Depends(get_db)):
    user = db.query(User).filter_by(email=payload.email.lower()).first()
    if user is None or not user.is_active or not verify_password(payload.password, user.password_hash):
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Incorrect email or password")
    token, expires = create_access_token(user.id)
    return TokenResponse(access_token=token, expires_in=expires)


@app.get(settings.api_v1_prefix + "/auth/me", response_model=UserResponse)
def me(user: User = Depends(get_current_user)):
    return user


@app.get(settings.api_v1_prefix + "/companies", response_model=list[CompanyResponse])
def list_companies(user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    rows = db.query(Company, Membership.role).join(Membership, Membership.company_id == Company.id).filter(Membership.user_id == user.id).all()
    return [CompanyResponse(id=company.id, name=company.name, base_currency=company.base_currency, role=role) for company, role in rows]


@app.post(settings.api_v1_prefix + "/branches", response_model=BranchResponse, status_code=201)
def create_branch(payload: BranchCreate, scope: tuple[User, str, str] = Depends(require_company_membership), db: Session = Depends(get_db)):
    _, company_id, role = scope
    if role not in {"owner", "admin", "manager"}:
        raise HTTPException(status_code=403, detail="Insufficient role")
    if payload.id:
        existing = db.query(Branch).filter_by(id=payload.id, company_id=company_id).first()
        if existing:
            if existing.name == payload.name.strip() and existing.code == payload.code.strip().upper():
                return existing
            raise HTTPException(status_code=409, detail="Client branch ID already exists with different data")
    branch_values = {"company_id": company_id, "name": payload.name.strip(), "code": payload.code.strip().upper()}
    if payload.id:
        branch_values["id"] = payload.id
    branch = Branch(**branch_values)
    db.add(branch)
    try:
        db.commit()
        db.refresh(branch)
    except IntegrityError:
        db.rollback()
        raise HTTPException(status_code=409, detail="Branch code already exists in this company") from None
    return branch


@app.get(settings.api_v1_prefix + "/branches", response_model=list[BranchResponse])
def list_branches(scope: tuple[User, str, str] = Depends(require_company_membership), db: Session = Depends(get_db)):
    _, company_id, _ = scope
    return db.query(Branch).filter_by(company_id=company_id).order_by(Branch.name).all()


@app.post(settings.api_v1_prefix + "/products", response_model=ProductResponse, status_code=201)
def create_product(payload: ProductCreate, scope: tuple[User, str, str] = Depends(require_company_membership), db: Session = Depends(get_db)):
    _, company_id, role = scope
    if role not in {"owner", "admin", "manager", "inventory"}:
        raise HTTPException(status_code=403, detail="Insufficient role")
    if payload.id:
        existing = db.query(Product).filter_by(id=payload.id, company_id=company_id).first()
        if existing:
            same = (
                existing.sku == payload.sku.strip()
                and existing.name == payload.name.strip()
                and existing.barcode == payload.barcode
                and existing.unit_price_minor == payload.unit_price_minor
                and existing.cost_price_minor == payload.cost_price_minor
            )
            if same:
                return existing
            raise HTTPException(status_code=409, detail="Client product ID already exists with different data")
    values = payload.model_dump(exclude={"id"})
    values["sku"] = payload.sku.strip()
    values["name"] = payload.name.strip()
    if payload.id:
        values["id"] = payload.id
    product = Product(company_id=company_id, **values)
    db.add(product)
    try:
        db.commit()
        db.refresh(product)
    except IntegrityError:
        db.rollback()
        raise HTTPException(status_code=409, detail="SKU already exists in this company") from None
    return product


@app.get(settings.api_v1_prefix + "/products", response_model=list[ProductResponse])
def list_products(scope: tuple[User, str, str] = Depends(require_company_membership), db: Session = Depends(get_db)):
    _, company_id, _ = scope
    return db.query(Product).filter_by(company_id=company_id, is_active=True).order_by(Product.name).all()


@app.post(settings.api_v1_prefix + "/contacts", response_model=ContactResponse, status_code=201)
def create_contact(payload: ContactCreate, scope: tuple[User, str, str] = Depends(require_company_membership), db: Session = Depends(get_db)):
    _, company_id, role = scope
    if role not in {"owner", "admin", "manager", "sales", "inventory"}:
        raise HTTPException(status_code=403, detail="Insufficient role")
    values = payload.model_dump()
    if values.get("email"):
        values["email"] = values["email"].lower()
    contact = Contact(company_id=company_id, name=payload.name.strip(), **{k: v for k, v in values.items() if k != "name"})
    db.add(contact)
    db.commit()
    db.refresh(contact)
    return contact


@app.get(settings.api_v1_prefix + "/contacts", response_model=list[ContactResponse])
def list_contacts(contact_type: str | None = None, include_archived: bool = False, scope: tuple[User, str, str] = Depends(require_company_membership), db: Session = Depends(get_db)):
    if contact_type is not None and contact_type not in {"customer", "supplier", "both"}:
        raise HTTPException(status_code=422, detail="Invalid contact type")
    _, company_id, _ = scope
    query = db.query(Contact).filter_by(company_id=company_id)
    if contact_type is not None:
        query = query.filter(Contact.contact_type.in_([contact_type, "both"]))
    if not include_archived:
        query = query.filter_by(is_active=True)
    return query.order_by(Contact.name).all()


@app.post(settings.api_v1_prefix + "/contacts/{contact_id}/archive", response_model=ContactResponse)
def archive_contact(contact_id: str, scope: tuple[User, str, str] = Depends(require_company_membership), db: Session = Depends(get_db)):
    _, company_id, role = scope
    if role not in {"owner", "admin", "manager", "sales", "inventory"}:
        raise HTTPException(status_code=403, detail="Insufficient role")
    contact = db.query(Contact).filter_by(id=contact_id, company_id=company_id).first()
    if contact is None:
        raise HTTPException(status_code=404, detail="Contact not found")
    contact.is_active = False
    db.commit()
    db.refresh(contact)
    return contact


@app.post(settings.api_v1_prefix + "/sales", response_model=SaleResponse, status_code=201)
def create_sale(payload: SaleCreate, scope: tuple[User, str, str] = Depends(require_company_membership), db: Session = Depends(get_db)):
    _, company_id, role = scope
    if role not in {"owner", "admin", "manager", "sales"}:
        raise HTTPException(status_code=403, detail="Insufficient role")
    if payload.customer_id:
        customer = db.query(Contact).filter_by(id=payload.customer_id, company_id=company_id, is_active=True).first()
        if customer is None or customer.contact_type not in {"customer", "both"}:
            raise HTTPException(status_code=422, detail="Customer does not belong to this company or is not active")
    if payload.branch_id and db.query(Branch).filter_by(id=payload.branch_id, company_id=company_id).first() is None:
        raise HTTPException(status_code=422, detail="Branch does not belong to this company")
    if payload.warehouse_id and db.query(Warehouse).filter_by(id=payload.warehouse_id, company_id=company_id, is_active=True).first() is None:
        raise HTTPException(status_code=422, detail="Warehouse does not belong to this company or is inactive")
    product_ids = {line.product_id for line in payload.lines}
    products = db.query(Product).filter(Product.company_id == company_id, Product.id.in_(product_ids), Product.is_active.is_(True)).all()
    product_by_id = {product.id: product for product in products}
    if len(product_by_id) != len(product_ids):
        raise HTTPException(status_code=422, detail="One or more products are unavailable in this company")
    line_values = []
    subtotal = 0
    for line in payload.lines:
        product = product_by_id[line.product_id]
        price = product.unit_price_minor if line.unit_price_minor is None else line.unit_price_minor
        amount = (line.quantity_milli * price + 500) // 1000
        subtotal += amount
        line_values.append({
            "product_id": product.id,
            "description": product.name,
            "quantity_milli": line.quantity_milli,
            "unit_price_minor": price,
            "line_total_minor": amount,
        })
    if payload.discount_minor > subtotal:
        raise HTTPException(status_code=422, detail="Discount cannot exceed invoice subtotal")
    if payload.id:
        existing = db.query(Sale).filter_by(id=payload.id, company_id=company_id).first()
        if existing:
            existing_lines = db.query(SaleLine).filter_by(company_id=company_id, sale_id=existing.id).all()
            expected_lines = sorted(
                [(v["product_id"], v["quantity_milli"], v["unit_price_minor"]) for v in line_values]
            )
            actual_lines = sorted(
                [(v.product_id, v.quantity_milli, v.unit_price_minor) for v in existing_lines]
            )
            same = (
                existing.invoice_number == payload.invoice_number.strip()
                and existing.customer_id == payload.customer_id
                and existing.branch_id == payload.branch_id
                and existing.warehouse_id == payload.warehouse_id
                and existing.discount_minor == payload.discount_minor
                and expected_lines == actual_lines
            )
            if same:
                existing.lines = existing_lines
                return existing
            raise HTTPException(status_code=409, detail="Client sale ID already exists with different data")
    sale_values = {
        "company_id": company_id,
        "invoice_number": payload.invoice_number.strip(),
        "customer_id": payload.customer_id,
        "branch_id": payload.branch_id,
        "warehouse_id": payload.warehouse_id,
        "status": "draft",
        "subtotal_minor": subtotal,
        "discount_minor": payload.discount_minor,
        "total_minor": subtotal - payload.discount_minor,
        "notes": payload.notes,
    }
    if payload.id:
        sale_values["id"] = payload.id
    sale = Sale(
        **sale_values
    )
    db.add(sale)
    db.flush()
    for values in line_values:
        db.add(SaleLine(company_id=company_id, sale_id=sale.id, **values))
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        raise HTTPException(status_code=409, detail="Invoice number or client ID already exists in this company") from None
    db.refresh(sale)
    sale.lines = db.query(SaleLine).filter_by(company_id=company_id, sale_id=sale.id).all()
    return sale



@app.get(settings.api_v1_prefix + "/sales", response_model=list[SaleResponse])
def list_sales(scope: tuple[User, str, str] = Depends(require_company_membership), db: Session = Depends(get_db)):
    _, company_id, _ = scope
    sales = db.query(Sale).filter_by(company_id=company_id).order_by(Sale.created_at.desc()).limit(200).all()
    for sale in sales:
        sale.lines = db.query(SaleLine).filter_by(company_id=company_id, sale_id=sale.id).all()
    return sales


@app.post(settings.api_v1_prefix + "/sales/{sale_id}/post", response_model=SaleResponse)
def post_sale(sale_id: str, scope: tuple[User, str, str] = Depends(require_company_membership), db: Session = Depends(get_db)):
    _, company_id, role = scope
    if role not in {"owner", "admin", "manager", "sales"}:
        raise HTTPException(status_code=403, detail="Insufficient role")
    sale = db.query(Sale).filter_by(id=sale_id, company_id=company_id).with_for_update().first()
    if sale is None:
        raise HTTPException(status_code=404, detail="Invoice not found")
    if sale.status == "posted":
        sale.lines = db.query(SaleLine).filter_by(company_id=company_id, sale_id=sale.id).all()
        return sale
    if sale.status != "draft":
        raise HTTPException(status_code=409, detail="Only draft invoices can be posted")
    if not sale.warehouse_id:
        raise HTTPException(status_code=422, detail="Select a warehouse before posting this invoice")
    warehouse = db.query(Warehouse).filter_by(
        id=sale.warehouse_id, company_id=company_id, is_active=True
    ).first()
    if warehouse is None:
        raise HTTPException(status_code=422, detail="Invoice warehouse is unavailable")

    lines = db.query(SaleLine).filter_by(company_id=company_id, sale_id=sale.id).order_by(SaleLine.id).all()
    requested: dict[str, int] = {}
    for line in lines:
        requested[line.product_id] = requested.get(line.product_id, 0) + line.quantity_milli

    # Lock product rows in stable order so concurrent issues for the same SKU serialize.
    product_ids = sorted(requested)
    products = db.query(Product).filter(
        Product.company_id == company_id, Product.id.in_(product_ids), Product.is_active.is_(True)
    ).order_by(Product.id).with_for_update().all()
    if len(products) != len(product_ids):
        raise HTTPException(status_code=409, detail="One or more invoice products are no longer available")

    from sqlalchemy import func
    balances = dict(
        db.query(StockMovement.product_id, func.coalesce(func.sum(StockMovement.quantity_delta_milli), 0))
        .filter(
            StockMovement.company_id == company_id,
            StockMovement.warehouse_id == sale.warehouse_id,
            StockMovement.product_id.in_(product_ids),
        )
        .group_by(StockMovement.product_id)
        .all()
    )
    for product_id, required in requested.items():
        available = int(balances.get(product_id, 0))
        if available < required:
            raise HTTPException(
                status_code=409,
                detail=f"Insufficient stock for product {product_id}: available {available}, required {required}",
            )

    # Invoice status and all stock issues are committed together; a retry cannot double-deduct.
    from app.models import utc_now
    for line in lines:
        db.add(StockMovement(
            company_id=company_id,
            warehouse_id=sale.warehouse_id,
            product_id=line.product_id,
            quantity_delta_milli=-line.quantity_milli,
            movement_type="issue",
            reference=sale.invoice_number,
            idempotency_key=f"sale-post:{sale.id}:{line.id}",
            notes="Automatic stock issue on invoice posting",
        ))
    sale.status = "posted"
    sale.posted_at = utc_now()
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        raise HTTPException(status_code=409, detail="Invoice posting conflicted with another stock operation") from None
    db.refresh(sale)
    sale.lines = db.query(SaleLine).filter_by(company_id=company_id, sale_id=sale.id).all()
    return sale

@app.post(settings.api_v1_prefix + "/warehouses", response_model=WarehouseResponse, status_code=201)
def create_warehouse(payload: WarehouseCreate, scope: tuple[User, str, str] = Depends(require_company_membership), db: Session = Depends(get_db)):
    _, company_id, role = scope
    if role not in {"owner", "admin", "manager", "inventory"}:
        raise HTTPException(status_code=403, detail="Insufficient role")
    if payload.branch_id and db.query(Branch).filter_by(id=payload.branch_id, company_id=company_id).first() is None:
        raise HTTPException(status_code=422, detail="Branch does not belong to this company")
    if payload.id:
        existing = db.query(Warehouse).filter_by(id=payload.id, company_id=company_id).first()
        if existing:
            same = existing.name == payload.name.strip() and existing.code == payload.code.strip().upper() and existing.branch_id == payload.branch_id
            if same:
                return existing
            raise HTTPException(status_code=409, detail="Client warehouse ID already exists with different data")
    warehouse_values = {
        "company_id": company_id,
        "name": payload.name.strip(),
        "code": payload.code.strip().upper(),
        "branch_id": payload.branch_id,
    }
    if payload.id:
        warehouse_values["id"] = payload.id
    warehouse = Warehouse(**warehouse_values)
    db.add(warehouse)
    try:
        db.commit()
        db.refresh(warehouse)
    except IntegrityError:
        db.rollback()
        raise HTTPException(status_code=409, detail="Warehouse code already exists in this company") from None
    return warehouse


@app.get(settings.api_v1_prefix + "/warehouses", response_model=list[WarehouseResponse])
def list_warehouses(scope: tuple[User, str, str] = Depends(require_company_membership), db: Session = Depends(get_db)):
    _, company_id, _ = scope
    return db.query(Warehouse).filter_by(company_id=company_id, is_active=True).order_by(Warehouse.name).all()


@app.post(settings.api_v1_prefix + "/inventory/movements", response_model=StockMovementResponse, status_code=201)
def create_stock_movement(payload: StockMovementCreate, scope: tuple[User, str, str] = Depends(require_company_membership), db: Session = Depends(get_db)):
    _, company_id, role = scope
    if role not in {"owner", "admin", "manager", "inventory"}:
        raise HTTPException(status_code=403, detail="Insufficient role")
    if payload.movement_type in {"receipt", "return"} and payload.quantity_delta_milli < 0:
        raise HTTPException(status_code=422, detail="Receipt and return quantities must be positive")
    if payload.movement_type == "issue" and payload.quantity_delta_milli > 0:
        raise HTTPException(status_code=422, detail="Issue quantities must be negative")
    if payload.idempotency_key:
        existing = db.query(StockMovement).filter_by(company_id=company_id, idempotency_key=payload.idempotency_key).first()
        if existing:
            same = (
                existing.warehouse_id == payload.warehouse_id
                and existing.product_id == payload.product_id
                and existing.quantity_delta_milli == payload.quantity_delta_milli
                and existing.movement_type == payload.movement_type
                and existing.reference == payload.reference
            )
            if not same:
                raise HTTPException(status_code=409, detail="Idempotency key was already used for a different movement")
            return existing
    warehouse = db.query(Warehouse).filter_by(id=payload.warehouse_id, company_id=company_id, is_active=True).first()
    if warehouse is None:
        raise HTTPException(status_code=422, detail="Warehouse is unavailable in this company")
    product = db.query(Product).filter_by(id=payload.product_id, company_id=company_id, is_active=True).with_for_update().first()
    if product is None:
        raise HTTPException(status_code=422, detail="Product is unavailable in this company")
    from sqlalchemy import func
    current = db.query(func.coalesce(func.sum(StockMovement.quantity_delta_milli), 0)).filter_by(
        company_id=company_id, warehouse_id=payload.warehouse_id, product_id=payload.product_id
    ).scalar() or 0
    if current + payload.quantity_delta_milli < 0:
        raise HTTPException(status_code=409, detail="Insufficient stock for this movement")
    movement = StockMovement(company_id=company_id, **payload.model_dump())
    db.add(movement)
    try:
        db.commit()
        db.refresh(movement)
    except IntegrityError:
        db.rollback()
        raise HTTPException(status_code=409, detail="Duplicate or conflicting stock movement") from None
    return movement


@app.get(settings.api_v1_prefix + "/inventory/movements", response_model=list[StockMovementResponse])
def list_stock_movements(
    warehouse_id: str | None = None,
    product_id: str | None = None,
    limit: int = 100,
    scope: tuple[User, str, str] = Depends(require_company_membership),
    db: Session = Depends(get_db),
):
    _, company_id, _ = scope
    query = db.query(StockMovement).filter(StockMovement.company_id == company_id)
    if warehouse_id:
        query = query.filter(StockMovement.warehouse_id == warehouse_id)
    if product_id:
        query = query.filter(StockMovement.product_id == product_id)
    return query.order_by(StockMovement.created_at.desc()).limit(max(1, min(limit, 200))).all()


@app.get(settings.api_v1_prefix + "/inventory/balances", response_model=list[StockBalanceResponse])
def list_stock_balances(warehouse_id: str | None = None, scope: tuple[User, str, str] = Depends(require_company_membership), db: Session = Depends(get_db)):
    from sqlalchemy import func
    _, company_id, _ = scope
    query = db.query(
        StockMovement.warehouse_id,
        StockMovement.product_id,
        func.sum(StockMovement.quantity_delta_milli).label("quantity_milli"),
    ).filter(StockMovement.company_id == company_id)
    if warehouse_id:
        query = query.filter(StockMovement.warehouse_id == warehouse_id)
    rows = query.group_by(StockMovement.warehouse_id, StockMovement.product_id).order_by(
        StockMovement.warehouse_id, StockMovement.product_id
    ).all()
    return [
        StockBalanceResponse(warehouse_id=row.warehouse_id, product_id=row.product_id, quantity_milli=row.quantity_milli)
        for row in rows
    ]


@app.post(settings.api_v1_prefix + "/cash-accounts", response_model=CashAccountResponse, status_code=201)
def create_cash_account(payload: CashAccountCreate, scope: tuple[User, str, str] = Depends(require_company_membership), db: Session = Depends(get_db)):
    _, company_id, role = scope
    if role not in {"owner", "admin", "manager", "cashier"}:
        raise HTTPException(status_code=403, detail="Insufficient role")
    company = db.query(Company).filter_by(id=company_id).first()
    currency = payload.currency_code.upper()
    if company is None or currency != company.base_currency:
        raise HTTPException(status_code=422, detail="Cash account currency must match the company's base currency")
    account = CashAccount(company_id=company_id, code=payload.code.strip().upper(), name=payload.name.strip(), currency_code=currency)
    db.add(account)
    try:
        db.commit()
        db.refresh(account)
    except IntegrityError:
        db.rollback()
        raise HTTPException(status_code=409, detail="Cash account code already exists in this company") from None
    return account


@app.get(settings.api_v1_prefix + "/cash-accounts", response_model=list[CashAccountResponse])
def list_cash_accounts(scope: tuple[User, str, str] = Depends(require_company_membership), db: Session = Depends(get_db)):
    _, company_id, _ = scope
    return db.query(CashAccount).filter_by(company_id=company_id, is_active=True).order_by(CashAccount.name).all()


@app.get(settings.api_v1_prefix + "/cash-accounts/balances", response_model=list[CashAccountBalanceResponse])
def list_cash_account_balances(scope: tuple[User, str, str] = Depends(require_company_membership), db: Session = Depends(get_db)):
    from sqlalchemy import case, func
    _, company_id, _ = scope
    rows = db.query(
        CashAccount.id.label("cash_account_id"),
        CashAccount.currency_code,
        func.coalesce(func.sum(case(
            (CashTransaction.direction == "in", CashTransaction.amount_minor),
            else_=-CashTransaction.amount_minor,
        )), 0).label("balance_minor"),
    ).outerjoin(
        CashTransaction,
        (CashTransaction.company_id == CashAccount.company_id)
        & (CashTransaction.cash_account_id == CashAccount.id),
    ).filter(CashAccount.company_id == company_id, CashAccount.is_active.is_(True)).group_by(
        CashAccount.id, CashAccount.currency_code
    ).order_by(CashAccount.id).all()
    return [
        CashAccountBalanceResponse(
            cash_account_id=row.cash_account_id,
            currency_code=row.currency_code,
            balance_minor=row.balance_minor,
        )
        for row in rows
    ]


@app.post(settings.api_v1_prefix + "/cash-transactions", response_model=CashTransactionResponse, status_code=201)
def create_cash_transaction(payload: CashTransactionCreate, scope: tuple[User, str, str] = Depends(require_company_membership), db: Session = Depends(get_db)):
    _, company_id, role = scope
    if role not in {"owner", "admin", "manager", "cashier", "sales"}:
        raise HTTPException(status_code=403, detail="Insufficient role")
    if payload.sale_id and payload.direction != "in":
        raise HTTPException(status_code=422, detail="A sale can only be linked to an incoming customer receipt")
    if payload.sales_return_id and (payload.direction != "out" or payload.sale_id):
        raise HTTPException(status_code=422, detail="A sales return can only be linked to an outgoing refund")

    if payload.idempotency_key:
        existing = db.query(CashTransaction).filter_by(
            company_id=company_id, idempotency_key=payload.idempotency_key
        ).first()
        if existing:
            same_link = (
                existing.sales_return_id == payload.sales_return_id
                if payload.sales_return_id
                else existing.sale_id == payload.sale_id
            )
            same = (
                existing.cash_account_id == payload.cash_account_id
                and same_link
                and (payload.contact_id is None or existing.contact_id == payload.contact_id)
                and existing.direction == payload.direction
                and existing.amount_minor == payload.amount_minor
                and existing.payment_method == payload.payment_method
                and existing.reference == payload.reference
            )
            if not same:
                raise HTTPException(status_code=409, detail="Idempotency key was already used for a different cash transaction")
            return existing

    account = db.query(CashAccount).filter_by(
        id=payload.cash_account_id, company_id=company_id, is_active=True
    ).with_for_update().first()
    if account is None:
        raise HTTPException(status_code=422, detail="Cash account is unavailable in this company")

    contact_id = payload.contact_id
    transaction_sale_id = payload.sale_id
    if contact_id:
        contact = db.query(Contact).filter_by(
            id=contact_id, company_id=company_id, is_active=True
        ).first()
        if contact is None:
            raise HTTPException(status_code=422, detail="Contact is unavailable in this company")

    if payload.sales_return_id:
        sales_return = db.query(SalesReturn).filter_by(
            id=payload.sales_return_id, company_id=company_id
        ).with_for_update().first()
        if sales_return is None:
            raise HTTPException(status_code=422, detail="Sales return is unavailable")
        sale = db.query(Sale).filter_by(
            id=sales_return.sale_id, company_id=company_id
        ).with_for_update().first()
        if sale is None or sale.status != "posted":
            raise HTTPException(status_code=422, detail="Refund requires a posted invoice")
        if contact_id and contact_id != sale.customer_id:
            raise HTTPException(status_code=422, detail="Refund customer does not match the invoice customer")
        contact_id = sale.customer_id
        transaction_sale_id = sale.id
        from sqlalchemy import func
        refunded = db.query(func.coalesce(func.sum(CashTransaction.amount_minor), 0)).filter_by(
            company_id=company_id, sales_return_id=sales_return.id, direction="out"
        ).scalar() or 0
        refundable = sales_return.total_credit_minor - int(refunded)
        if payload.amount_minor > refundable:
            raise HTTPException(status_code=409, detail=f"Refund exceeds remaining return credit of {refundable} minor units")

    if payload.sale_id:
        sale = db.query(Sale).filter_by(
            id=payload.sale_id, company_id=company_id
        ).with_for_update().first()
        if sale is None or sale.status != "posted":
            raise HTTPException(status_code=422, detail="Only posted invoices can receive payments")
        if sale.customer_id and contact_id and contact_id != sale.customer_id:
            raise HTTPException(status_code=422, detail="Receipt customer does not match the invoice customer")
        if sale.customer_id is None and contact_id is not None:
            raise HTTPException(status_code=422, detail="An anonymous invoice cannot be linked to a customer receipt")
        contact_id = sale.customer_id
        from sqlalchemy import func
        received = db.query(func.coalesce(func.sum(CashTransaction.amount_minor), 0)).filter_by(
            company_id=company_id, sale_id=sale.id, direction="in"
        ).scalar() or 0
        returned = db.query(func.coalesce(func.sum(SalesReturn.total_credit_minor), 0)).filter_by(
            company_id=company_id, sale_id=sale.id
        ).scalar() or 0
        due = sale.total_minor - int(received) - int(returned)
        if payload.amount_minor > due:
            raise HTTPException(status_code=409, detail=f"Receipt exceeds invoice balance of {due} minor units")

    if payload.direction == "out":
        from sqlalchemy import case, func
        current_balance = db.query(func.coalesce(func.sum(case(
            (CashTransaction.direction == "in", CashTransaction.amount_minor),
            else_=-CashTransaction.amount_minor,
        )), 0)).filter_by(company_id=company_id, cash_account_id=account.id).scalar() or 0
        if int(current_balance) < payload.amount_minor:
            raise HTTPException(status_code=409, detail=f"Insufficient cash balance: available {int(current_balance)} minor units")

    transaction = CashTransaction(
        company_id=company_id,
        cash_account_id=account.id,
        sale_id=transaction_sale_id,
        sales_return_id=payload.sales_return_id,
        contact_id=contact_id,
        direction=payload.direction,
        amount_minor=payload.amount_minor,
        payment_method=payload.payment_method,
        reference=payload.reference,
        idempotency_key=payload.idempotency_key,
        notes=payload.notes,
    )
    db.add(transaction)
    try:
        db.commit()
        db.refresh(transaction)
    except IntegrityError:
        db.rollback()
        raise HTTPException(status_code=409, detail="Duplicate or conflicting cash transaction") from None
    return transaction

@app.get(settings.api_v1_prefix + "/cash-transactions", response_model=list[CashTransactionResponse])
def list_cash_transactions(
    cash_account_id: str | None = None,
    sale_id: str | None = None,
    limit: int = 100,
    scope: tuple[User, str, str] = Depends(require_company_membership),
    db: Session = Depends(get_db),
):
    _, company_id, _ = scope
    query = db.query(CashTransaction).filter(CashTransaction.company_id == company_id)
    if cash_account_id:
        query = query.filter(CashTransaction.cash_account_id == cash_account_id)
    if sale_id:
        query = query.filter(CashTransaction.sale_id == sale_id)
    return query.order_by(CashTransaction.created_at.desc()).limit(max(1, min(limit, 200))).all()


@app.get(settings.api_v1_prefix + "/customer-balances", response_model=list[CustomerBalanceResponse])
def list_customer_balances(scope: tuple[User, str, str] = Depends(require_company_membership), db: Session = Depends(get_db)):
    from sqlalchemy import func
    _, company_id, _ = scope
    customers = db.query(Contact).filter(
        Contact.company_id == company_id,
        Contact.is_active.is_(True),
        Contact.contact_type.in_(["customer", "both"]),
    ).order_by(Contact.name).all()
    invoiced = dict(
        db.query(Sale.customer_id, func.coalesce(func.sum(Sale.total_minor), 0))
        .filter(Sale.company_id == company_id, Sale.status == "posted", Sale.customer_id.is_not(None))
        .group_by(Sale.customer_id).all()
    )
    returned = dict(
        db.query(Sale.customer_id, func.coalesce(func.sum(SalesReturn.total_credit_minor), 0))
        .join(SalesReturn, (SalesReturn.company_id == Sale.company_id) & (SalesReturn.sale_id == Sale.id))
        .filter(Sale.company_id == company_id, Sale.customer_id.is_not(None))
        .group_by(Sale.customer_id).all()
    )
    received = dict(
        db.query(CashTransaction.contact_id, func.coalesce(func.sum(CashTransaction.amount_minor), 0))
        .filter(
            CashTransaction.company_id == company_id,
            CashTransaction.direction == "in",
            CashTransaction.contact_id.is_not(None),
        ).group_by(CashTransaction.contact_id).all()
    )
    refunded = dict(
        db.query(CashTransaction.contact_id, func.coalesce(func.sum(CashTransaction.amount_minor), 0))
        .filter(
            CashTransaction.company_id == company_id,
            CashTransaction.direction == "out",
            CashTransaction.sales_return_id.is_not(None),
            CashTransaction.contact_id.is_not(None),
        ).group_by(CashTransaction.contact_id).all()
    )
    return [
        CustomerBalanceResponse(
            contact_id=customer.id,
            customer_name=customer.name,
            invoiced_minor=int(invoiced.get(customer.id, 0)) - int(returned.get(customer.id, 0)),
            received_minor=int(received.get(customer.id, 0)) - int(refunded.get(customer.id, 0)),
            balance_minor=(
                int(invoiced.get(customer.id, 0)) - int(returned.get(customer.id, 0))
                - int(received.get(customer.id, 0)) + int(refunded.get(customer.id, 0))
            ),
        )
        for customer in customers
    ]


@app.post(settings.api_v1_prefix + "/purchases", response_model=PurchaseResponse, status_code=201)
def create_purchase(payload: PurchaseCreate, scope: tuple[User, str, str] = Depends(require_company_membership), db: Session = Depends(get_db)):
    _, company_id, role = scope
    if role not in {"owner", "admin", "manager", "inventory", "purchasing"}:
        raise HTTPException(status_code=403, detail="Insufficient role")
    supplier = db.query(Contact).filter_by(
        id=payload.supplier_id, company_id=company_id, is_active=True
    ).first()
    if supplier is None or supplier.contact_type not in {"supplier", "both"}:
        raise HTTPException(status_code=422, detail="Supplier does not belong to this company or is inactive")
    warehouse = db.query(Warehouse).filter_by(
        id=payload.warehouse_id, company_id=company_id, is_active=True
    ).first()
    if warehouse is None:
        raise HTTPException(status_code=422, detail="Warehouse is unavailable in this company")
    product_ids = {line.product_id for line in payload.lines}
    products = db.query(Product).filter(
        Product.company_id == company_id,
        Product.id.in_(product_ids),
        Product.is_active.is_(True),
    ).all()
    product_by_id = {product.id: product for product in products}
    if len(product_by_id) != len(product_ids):
        raise HTTPException(status_code=422, detail="One or more purchase products are unavailable")
    subtotal = 0
    line_values = []
    for line in payload.lines:
        product = product_by_id[line.product_id]
        cost = product.cost_price_minor if line.unit_cost_minor is None else line.unit_cost_minor
        line_total = (line.quantity_ordered_milli * cost + 500) // 1000
        subtotal += line_total
        line_values.append({
            "product_id": product.id,
            "description": product.name,
            "quantity_ordered_milli": line.quantity_ordered_milli,
            "quantity_received_milli": 0,
            "unit_cost_minor": cost,
            "line_total_minor": line_total,
        })
    order = PurchaseOrder(
        company_id=company_id,
        order_number=payload.order_number.strip(),
        supplier_id=supplier.id,
        warehouse_id=warehouse.id,
        status="ordered",
        subtotal_minor=subtotal,
        notes=payload.notes,
    )
    db.add(order)
    db.flush()
    for values in line_values:
        db.add(PurchaseLine(company_id=company_id, purchase_order_id=order.id, **values))
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        raise HTTPException(status_code=409, detail="Purchase order number already exists in this company") from None
    db.refresh(order)
    order.lines = db.query(PurchaseLine).filter_by(company_id=company_id, purchase_order_id=order.id).all()
    return order


@app.get(settings.api_v1_prefix + "/purchases", response_model=list[PurchaseResponse])
def list_purchases(scope: tuple[User, str, str] = Depends(require_company_membership), db: Session = Depends(get_db)):
    _, company_id, _ = scope
    orders = db.query(PurchaseOrder).filter_by(company_id=company_id).order_by(
        PurchaseOrder.created_at.desc()
    ).limit(200).all()
    for order in orders:
        order.lines = db.query(PurchaseLine).filter_by(
            company_id=company_id, purchase_order_id=order.id
        ).all()
    return orders


@app.post(settings.api_v1_prefix + "/purchases/{purchase_id}/receive", response_model=PurchaseResponse)
def receive_purchase(
    purchase_id: str,
    payload: PurchaseReceiveCreate,
    scope: tuple[User, str, str] = Depends(require_company_membership),
    db: Session = Depends(get_db),
):
    _, company_id, role = scope
    if role not in {"owner", "admin", "manager", "inventory", "purchasing"}:
        raise HTTPException(status_code=403, detail="Insufficient role")
    canonical_lines = sorted(
        [{"purchase_line_id": line.purchase_line_id, "quantity_milli": line.quantity_milli} for line in payload.lines],
        key=lambda item: item["purchase_line_id"],
    )
    if len({line["purchase_line_id"] for line in canonical_lines}) != len(canonical_lines):
        raise HTTPException(status_code=422, detail="A purchase line may appear only once per receipt")
    payload_hash = hashlib.sha256(json.dumps(canonical_lines, sort_keys=True).encode("utf-8")).hexdigest()
    existing_receipt = db.query(PurchaseReceipt).filter_by(
        company_id=company_id, idempotency_key=payload.idempotency_key
    ).first()
    if existing_receipt:
        if existing_receipt.purchase_order_id != purchase_id or existing_receipt.payload_hash != payload_hash:
            raise HTTPException(status_code=409, detail="Receiving idempotency key was used for a different request")
        existing_order = db.query(PurchaseOrder).filter_by(id=purchase_id, company_id=company_id).first()
        if existing_order is None:
            raise HTTPException(status_code=404, detail="Purchase order not found")
        existing_order.lines = db.query(PurchaseLine).filter_by(
            company_id=company_id, purchase_order_id=existing_order.id
        ).all()
        return existing_order

    order = db.query(PurchaseOrder).filter_by(
        id=purchase_id, company_id=company_id
    ).with_for_update().first()
    if order is None:
        raise HTTPException(status_code=404, detail="Purchase order not found")
    if order.status in {"received", "cancelled"}:
        raise HTTPException(status_code=409, detail="Purchase order cannot receive more items")
    # Recheck after locking the order to make concurrent retries idempotent.
    existing_receipt = db.query(PurchaseReceipt).filter_by(
        company_id=company_id, idempotency_key=payload.idempotency_key
    ).first()
    if existing_receipt:
        if existing_receipt.purchase_order_id != purchase_id or existing_receipt.payload_hash != payload_hash:
            raise HTTPException(status_code=409, detail="Receiving idempotency key was used for a different request")
        order.lines = db.query(PurchaseLine).filter_by(
            company_id=company_id, purchase_order_id=order.id
        ).all()
        return order
    line_ids = [item["purchase_line_id"] for item in canonical_lines]
    lines = db.query(PurchaseLine).filter(
        PurchaseLine.company_id == company_id,
        PurchaseLine.purchase_order_id == order.id,
        PurchaseLine.id.in_(line_ids),
    ).order_by(PurchaseLine.product_id, PurchaseLine.id).all()
    line_by_id = {line.id: line for line in lines}
    if len(line_by_id) != len(line_ids):
        raise HTTPException(status_code=422, detail="One or more purchase lines do not belong to this order")
    for item in canonical_lines:
        line = line_by_id[item["purchase_line_id"]]
        if line.quantity_received_milli + item["quantity_milli"] > line.quantity_ordered_milli:
            raise HTTPException(status_code=409, detail=f"Received quantity exceeds ordered quantity for {line.description}")

    product_ids = sorted({line.product_id for line in lines})
    locked_products = db.query(Product).filter(
        Product.company_id == company_id, Product.id.in_(product_ids)
    ).order_by(Product.id).with_for_update().all()
    if len(locked_products) != len(product_ids):
        raise HTTPException(status_code=409, detail="One or more products are unavailable")

    receipt = PurchaseReceipt(
        company_id=company_id,
        purchase_order_id=order.id,
        idempotency_key=payload.idempotency_key,
        payload_hash=payload_hash,
    )
    db.add(receipt)
    db.flush()
    for item in canonical_lines:
        line = line_by_id[item["purchase_line_id"]]
        quantity = item["quantity_milli"]
        line.quantity_received_milli += quantity
        db.add(StockMovement(
            company_id=company_id,
            warehouse_id=order.warehouse_id,
            product_id=line.product_id,
            quantity_delta_milli=quantity,
            movement_type="receipt",
            reference=order.order_number,
            idempotency_key=f"purchase-receipt:{receipt.id}:{line.id}",
            notes="Automatic stock receipt from purchase order",
        ))
    fully_received = all(
        line.quantity_received_milli == line.quantity_ordered_milli for line in
        db.query(PurchaseLine).filter_by(company_id=company_id, purchase_order_id=order.id).all()
    )
    order.status = "received" if fully_received else "partial"
    if fully_received:
        from app.models import utc_now
        order.received_at = utc_now()
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        raise HTTPException(status_code=409, detail="Purchase receipt conflicted with another operation") from None
    db.refresh(order)
    order.lines = db.query(PurchaseLine).filter_by(
        company_id=company_id, purchase_order_id=order.id
    ).all()
    return order


@app.get(settings.api_v1_prefix + "/supplier-balances", response_model=list[SupplierBalanceResponse])
def list_supplier_balances(scope: tuple[User, str, str] = Depends(require_company_membership), db: Session = Depends(get_db)):
    from sqlalchemy import func
    _, company_id, _ = scope
    suppliers = db.query(Contact).filter(
        Contact.company_id == company_id,
        Contact.is_active.is_(True),
        Contact.contact_type.in_(["supplier", "both"]),
    ).order_by(Contact.name).all()
    received_cost: dict[str, int] = {}
    received_lines = db.query(PurchaseOrder.supplier_id, PurchaseLine).join(
        PurchaseLine,
        (PurchaseLine.company_id == PurchaseOrder.company_id)
        & (PurchaseLine.purchase_order_id == PurchaseOrder.id),
    ).filter(
        PurchaseOrder.company_id == company_id,
        PurchaseOrder.status.in_(["partial", "received"]),
    ).all()
    for supplier_id, line in received_lines:
        amount = (line.quantity_received_milli * line.unit_cost_minor + 500) // 1000
        received_cost[supplier_id] = received_cost.get(supplier_id, 0) + amount
    paid = dict(
        db.query(CashTransaction.contact_id, func.coalesce(func.sum(CashTransaction.amount_minor), 0))
        .filter(
            CashTransaction.company_id == company_id,
            CashTransaction.direction == "out",
            CashTransaction.contact_id.is_not(None),
        ).group_by(CashTransaction.contact_id).all()
    )
    return [
        SupplierBalanceResponse(
            contact_id=supplier.id,
            supplier_name=supplier.name,
            received_cost_minor=received_cost.get(supplier.id, 0),
            paid_minor=int(paid.get(supplier.id, 0)),
            balance_minor=received_cost.get(supplier.id, 0) - int(paid.get(supplier.id, 0)),
        )
        for supplier in suppliers
    ]


@app.post(settings.api_v1_prefix + "/repairs", response_model=RepairResponse, status_code=201)
def create_repair(payload: RepairCreate, scope: tuple[User, str, str] = Depends(require_company_membership), db: Session = Depends(get_db)):
    _, company_id, role = scope
    if role not in {"owner", "admin", "manager", "technician", "repair"}:
        raise HTTPException(status_code=403, detail="Insufficient role")
    if payload.customer_id:
        customer = db.query(Contact).filter_by(
            id=payload.customer_id, company_id=company_id, is_active=True
        ).first()
        if customer is None or customer.contact_type not in {"customer", "both"}:
            raise HTTPException(status_code=422, detail="Customer is unavailable in this company")
    if payload.branch_id and db.query(Branch).filter_by(
        id=payload.branch_id, company_id=company_id
    ).first() is None:
        raise HTTPException(status_code=422, detail="Branch does not belong to this company")
    warehouse = db.query(Warehouse).filter_by(
        id=payload.warehouse_id, company_id=company_id, is_active=True
    ).first()
    if warehouse is None:
        raise HTTPException(status_code=422, detail="Warehouse is unavailable in this company")
    product_ids = {part.product_id for part in payload.parts}
    products = db.query(Product).filter(
        Product.company_id == company_id,
        Product.id.in_(product_ids),
        Product.is_active.is_(True),
    ).all() if product_ids else []
    product_by_id = {product.id: product for product in products}
    if len(product_by_id) != len(product_ids):
        raise HTTPException(status_code=422, detail="One or more repair parts are unavailable")
    part_values = []
    for part in payload.parts:
        product = product_by_id[part.product_id]
        price = product.unit_price_minor if part.unit_price_minor is None else part.unit_price_minor
        part_values.append({
            "product_id": product.id,
            "description": product.name,
            "quantity_milli": part.quantity_milli,
            "unit_price_minor": price,
            "line_total_minor": (part.quantity_milli * price + 500) // 1000,
        })
    if payload.id:
        existing = db.query(RepairOrder).filter_by(id=payload.id, company_id=company_id).first()
        if existing:
            existing_parts = db.query(RepairPart).filter_by(company_id=company_id, repair_order_id=existing.id).all()
            expected_parts = sorted((v["product_id"], v["quantity_milli"], v["unit_price_minor"]) for v in part_values)
            actual_parts = sorted((v.product_id, v.quantity_milli, v.unit_price_minor) for v in existing_parts)
            same = (
                existing.ticket_number == payload.ticket_number.strip()
                and existing.customer_id == payload.customer_id
                and existing.branch_id == payload.branch_id
                and existing.warehouse_id == payload.warehouse_id
                and existing.device_type == payload.device_type.strip()
                and existing.issue_description == payload.issue_description.strip()
                and existing.brand == payload.brand
                and existing.model == payload.model
                and existing.serial_number == payload.serial_number
                and existing.imei == payload.imei
                and existing.estimated_cost_minor == payload.estimated_cost_minor
                and expected_parts == actual_parts
            )
            if same:
                existing.parts = existing_parts
                return existing
            raise HTTPException(status_code=409, detail="Client repair ID already exists with different data")
    repair_values = {
        "company_id": company_id,
        "ticket_number": payload.ticket_number.strip(),
        "customer_id": payload.customer_id,
        "branch_id": payload.branch_id,
        "warehouse_id": payload.warehouse_id,
        "device_type": payload.device_type.strip(),
        "brand": payload.brand,
        "model": payload.model,
        "serial_number": payload.serial_number,
        "imei": payload.imei,
        "issue_description": payload.issue_description.strip(),
        "status": "received",
        "estimated_cost_minor": payload.estimated_cost_minor,
        "notes": payload.notes,
    }
    if payload.id:
        repair_values["id"] = payload.id
    repair = RepairOrder(
        **repair_values
    )
    db.add(repair)
    db.flush()
    for values in part_values:
        db.add(RepairPart(company_id=company_id, repair_order_id=repair.id, **values))
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        raise HTTPException(status_code=409, detail="Ticket number, IMEI, or client ID already exists in this company") from None
    db.refresh(repair)
    repair.parts = db.query(RepairPart).filter_by(company_id=company_id, repair_order_id=repair.id).all()
    return repair




@app.get(settings.api_v1_prefix + "/repairs", response_model=list[RepairResponse])
def list_repairs(
    status_filter: str | None = None,
    scope: tuple[User, str, str] = Depends(require_company_membership),
    db: Session = Depends(get_db),
):
    _, company_id, _ = scope
    query = db.query(RepairOrder).filter(RepairOrder.company_id == company_id)
    if status_filter:
        allowed = {"received", "diagnosing", "waiting_parts", "in_progress", "completed", "delivered", "cancelled"}
        if status_filter not in allowed:
            raise HTTPException(status_code=422, detail="Invalid repair status")
        query = query.filter(RepairOrder.status == status_filter)
    orders = query.order_by(RepairOrder.created_at.desc()).limit(200).all()
    for order in orders:
        order.parts = db.query(RepairPart).filter_by(company_id=company_id, repair_order_id=order.id).all()
    return orders


@app.post(settings.api_v1_prefix + "/repairs/{repair_id}/transition", response_model=RepairResponse)
def transition_repair(
    repair_id: str,
    payload: RepairTransition,
    scope: tuple[User, str, str] = Depends(require_company_membership),
    db: Session = Depends(get_db),
):
    _, company_id, role = scope
    if role not in {"owner", "admin", "manager", "technician", "repair"}:
        raise HTTPException(status_code=403, detail="Insufficient role")
    repair = db.query(RepairOrder).filter_by(
        id=repair_id, company_id=company_id
    ).with_for_update().first()
    if repair is None:
        raise HTTPException(status_code=404, detail="Repair ticket not found")

    transitions = {
        "received": {"diagnosing", "cancelled"},
        "diagnosing": {"waiting_parts", "in_progress", "cancelled"},
        "waiting_parts": {"in_progress", "cancelled"},
        "in_progress": {"completed", "cancelled"},
        "completed": {"delivered"},
        "delivered": set(),
        "cancelled": set(),
    }
    if payload.status == repair.status:
        if payload.diagnosis is not None:
            repair.diagnosis = payload.diagnosis
        if payload.final_cost_minor is not None:
            repair.final_cost_minor = payload.final_cost_minor
        repair.parts = db.query(RepairPart).filter_by(company_id=company_id, repair_order_id=repair.id).all()
        return repair
    if payload.status not in transitions[repair.status]:
        raise HTTPException(status_code=409, detail=f"Invalid repair transition: {repair.status} -> {payload.status}")

    if payload.status == "completed":
        warehouse = db.query(Warehouse).filter_by(
            id=repair.warehouse_id, company_id=company_id, is_active=True
        ).first()
        if warehouse is None:
            raise HTTPException(status_code=409, detail="Repair parts warehouse is unavailable")
        parts = db.query(RepairPart).filter_by(
            company_id=company_id, repair_order_id=repair.id
        ).order_by(RepairPart.product_id, RepairPart.id).all()
        requested: dict[str, int] = {}
        for part in parts:
            requested[part.product_id] = requested.get(part.product_id, 0) + part.quantity_milli
        product_ids = sorted(requested)
        locked_products = db.query(Product).filter(
            Product.company_id == company_id,
            Product.id.in_(product_ids),
            Product.is_active.is_(True),
        ).order_by(Product.id).with_for_update().all() if product_ids else []
        if len(locked_products) != len(product_ids):
            raise HTTPException(status_code=409, detail="One or more repair parts are no longer available")
        from sqlalchemy import func
        balances = dict(
            db.query(StockMovement.product_id, func.coalesce(func.sum(StockMovement.quantity_delta_milli), 0))
            .filter(
                StockMovement.company_id == company_id,
                StockMovement.warehouse_id == repair.warehouse_id,
                StockMovement.product_id.in_(product_ids),
            )
            .group_by(StockMovement.product_id).all()
        ) if product_ids else {}
        for product_id, required in requested.items():
            available = int(balances.get(product_id, 0))
            if available < required:
                raise HTTPException(status_code=409, detail=f"Insufficient stock for repair part {product_id}")
        for part in parts:
            db.add(StockMovement(
                company_id=company_id,
                warehouse_id=repair.warehouse_id,
                product_id=part.product_id,
                quantity_delta_milli=-part.quantity_milli,
                movement_type="issue",
                reference=repair.ticket_number,
                idempotency_key=f"repair-complete:{repair.id}:{part.id}",
                notes="Automatic spare-part issue on repair completion",
            ))
        from app.models import utc_now
        repair.completed_at = utc_now()
    if payload.diagnosis is not None:
        repair.diagnosis = payload.diagnosis
    if payload.final_cost_minor is not None:
        repair.final_cost_minor = payload.final_cost_minor
    if payload.status == "delivered":
        from app.models import utc_now
        repair.delivered_at = utc_now()
    repair.status = payload.status
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        raise HTTPException(status_code=409, detail="Repair transition conflicted with an inventory operation") from None
    db.refresh(repair)
    repair.parts = db.query(RepairPart).filter_by(company_id=company_id, repair_order_id=repair.id).all()
    return repair


@app.post(settings.api_v1_prefix + "/sales/{sale_id}/returns", response_model=SalesReturnResponse, status_code=201)
def create_sales_return(
    sale_id: str,
    payload: SalesReturnCreate,
    scope: tuple[User, str, str] = Depends(require_company_membership),
    db: Session = Depends(get_db),
):
    _, company_id, role = scope
    if role not in {"owner", "admin", "manager", "sales", "cashier"}:
        raise HTTPException(status_code=403, detail="Insufficient role")
    canonical_lines = sorted(
        [{"sale_line_id": line.sale_line_id, "quantity_milli": line.quantity_milli} for line in payload.lines],
        key=lambda item: item["sale_line_id"],
    )
    if len({line["sale_line_id"] for line in canonical_lines}) != len(canonical_lines):
        raise HTTPException(status_code=422, detail="A sale line may appear only once per return")
    request_body = {
        "sale_id": sale_id,
        "return_number": payload.return_number,
        "warehouse_id": payload.warehouse_id,
        "reason": payload.reason,
        "lines": canonical_lines,
        "refund_minor": payload.refund_minor,
        "cash_account_id": payload.cash_account_id,
        "payment_method": payload.payment_method,
    }
    request_hash = hashlib.sha256(json.dumps(request_body, sort_keys=True).encode("utf-8")).hexdigest()
    existing = db.query(SalesReturn).filter_by(
        company_id=company_id, idempotency_key=payload.idempotency_key
    ).first()
    if existing:
        if existing.sale_id != sale_id or existing.request_hash != request_hash:
            raise HTTPException(status_code=409, detail="Return idempotency key was used for a different request")
        existing.lines = db.query(SalesReturnLine).filter_by(
            company_id=company_id, sales_return_id=existing.id
        ).all()
        return existing

    account = None
    if payload.refund_minor > 0:
        if not payload.cash_account_id:
            raise HTTPException(status_code=422, detail="Select a cash account for the refund")
        account = db.query(CashAccount).filter_by(
            id=payload.cash_account_id, company_id=company_id, is_active=True
        ).with_for_update().first()
        if account is None:
            raise HTTPException(status_code=422, detail="Refund cash account is unavailable")

    sale = db.query(Sale).filter_by(
        id=sale_id, company_id=company_id
    ).with_for_update().first()
    if sale is None or sale.status != "posted":
        raise HTTPException(status_code=422, detail="Only posted invoices can be returned")
    # Recheck after locking the sale so concurrent retries cannot duplicate a return.
    existing = db.query(SalesReturn).filter_by(
        company_id=company_id, idempotency_key=payload.idempotency_key
    ).first()
    if existing:
        if existing.sale_id != sale_id or existing.request_hash != request_hash:
            raise HTTPException(status_code=409, detail="Return idempotency key was used for a different request")
        existing.lines = db.query(SalesReturnLine).filter_by(
            company_id=company_id, sales_return_id=existing.id
        ).all()
        return existing
    warehouse = db.query(Warehouse).filter_by(
        id=payload.warehouse_id, company_id=company_id, is_active=True
    ).first()
    if warehouse is None:
        raise HTTPException(status_code=422, detail="Return warehouse is unavailable")

    line_ids = [line["sale_line_id"] for line in canonical_lines]
    sale_lines = db.query(SaleLine).filter(
        SaleLine.company_id == company_id,
        SaleLine.sale_id == sale.id,
        SaleLine.id.in_(line_ids),
    ).order_by(SaleLine.product_id, SaleLine.id).all()
    line_by_id = {line.id: line for line in sale_lines}
    if len(line_by_id) != len(line_ids):
        raise HTTPException(status_code=422, detail="One or more return lines do not belong to this invoice")

    from sqlalchemy import func
    already_returned = dict(
        db.query(SalesReturnLine.sale_line_id, func.coalesce(func.sum(SalesReturnLine.quantity_milli), 0))
        .join(SalesReturn, (SalesReturn.company_id == SalesReturnLine.company_id) & (SalesReturn.id == SalesReturnLine.sales_return_id))
        .filter(SalesReturn.company_id == company_id, SalesReturn.sale_id == sale.id)
        .group_by(SalesReturnLine.sale_line_id).all()
    )
    gross_return_minor = 0
    for item in canonical_lines:
        line = line_by_id[item["sale_line_id"]]
        previously_returned = int(already_returned.get(line.id, 0))
        remaining = line.quantity_milli - previously_returned
        if item["quantity_milli"] > remaining:
            raise HTTPException(status_code=409, detail=f"Return quantity exceeds remaining sold quantity for {line.description}")
        gross_return_minor += (item["quantity_milli"] * line.unit_price_minor + 500) // 1000

    previous_credit = db.query(func.coalesce(func.sum(SalesReturn.total_credit_minor), 0)).filter_by(
        company_id=company_id, sale_id=sale.id
    ).scalar() or 0
    remaining_credit = max(0, sale.total_minor - int(previous_credit))
    discount_share = (
        (gross_return_minor * sale.discount_minor + sale.subtotal_minor // 2) // sale.subtotal_minor
        if sale.subtotal_minor > 0 else 0
    )
    total_credit = min(remaining_credit, max(0, gross_return_minor - discount_share))
    if payload.refund_minor > total_credit:
        raise HTTPException(status_code=409, detail=f"Refund exceeds return credit of {total_credit} minor units")

    if payload.refund_minor > 0:
        from sqlalchemy import case
        current_balance = db.query(func.coalesce(func.sum(case(
            (CashTransaction.direction == "in", CashTransaction.amount_minor),
            else_=-CashTransaction.amount_minor,
        )), 0)).filter_by(company_id=company_id, cash_account_id=account.id).scalar() or 0
        if int(current_balance) < payload.refund_minor:
            raise HTTPException(status_code=409, detail=f"Insufficient cash balance for refund: available {int(current_balance)} minor units")

    sales_return = SalesReturn(
        company_id=company_id,
        sale_id=sale.id,
        return_number=payload.return_number.strip(),
        warehouse_id=warehouse.id,
        reason=payload.reason.strip(),
        total_credit_minor=total_credit,
        idempotency_key=payload.idempotency_key,
        request_hash=request_hash,
    )
    db.add(sales_return)
    db.flush()
    for item in canonical_lines:
        line = line_by_id[item["sale_line_id"]]
        quantity = item["quantity_milli"]
        line_gross = (quantity * line.unit_price_minor + 500) // 1000
        return_line = SalesReturnLine(
            company_id=company_id,
            sales_return_id=sales_return.id,
            sale_line_id=line.id,
            product_id=line.product_id,
            quantity_milli=quantity,
            unit_price_minor=line.unit_price_minor,
            line_credit_minor=line_gross,
        )
        db.add(return_line)
        db.add(StockMovement(
            company_id=company_id,
            warehouse_id=warehouse.id,
            product_id=line.product_id,
            quantity_delta_milli=quantity,
            movement_type="return",
            reference=payload.return_number,
            idempotency_key=f"sales-return:{sales_return.id}:{line.id}",
            notes="Stock restored from customer sales return",
        ))
    if payload.refund_minor > 0:
        db.add(CashTransaction(
            company_id=company_id,
            cash_account_id=account.id,
            sale_id=sale.id,
            sales_return_id=sales_return.id,
            contact_id=sale.customer_id,
            direction="out",
            amount_minor=payload.refund_minor,
            payment_method=payload.payment_method,
            reference=payload.return_number,
            idempotency_key=f"sales-return-refund:{sales_return.id}",
            notes="Customer refund for sales return",
        ))
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        raise HTTPException(status_code=409, detail="Sales return conflicted with another return or stock operation") from None
    db.refresh(sales_return)
    sales_return.lines = db.query(SalesReturnLine).filter_by(
        company_id=company_id, sales_return_id=sales_return.id
    ).all()
    return sales_return


@app.get(settings.api_v1_prefix + "/sales/{sale_id}/returns", response_model=list[SalesReturnResponse])
def list_sales_returns(
    sale_id: str,
    scope: tuple[User, str, str] = Depends(require_company_membership),
    db: Session = Depends(get_db),
):
    _, company_id, _ = scope
    if db.query(Sale.id).filter_by(id=sale_id, company_id=company_id).first() is None:
        raise HTTPException(status_code=404, detail="Invoice not found")
    returns = db.query(SalesReturn).filter_by(
        company_id=company_id, sale_id=sale_id
    ).order_by(SalesReturn.created_at.desc()).all()
    for item in returns:
        item.lines = db.query(SalesReturnLine).filter_by(
            company_id=company_id, sales_return_id=item.id
        ).all()
    return returns
