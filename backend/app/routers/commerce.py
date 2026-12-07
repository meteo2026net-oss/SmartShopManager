import hashlib
import json
import uuid
from datetime import date, datetime, time, timedelta, timezone
from collections import defaultdict
import csv
import io

from fastapi import APIRouter, Depends, Header, HTTPException, Query, status
from fastapi.responses import StreamingResponse
from pydantic import BaseModel, Field
from sqlalchemy import func, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from ..accounting_service import ensure_default_chart, post_system_journal
from ..database import get_db
from ..idempotency import lock_idempotency_scope
from ..dependencies import get_current_user, require_company_membership
from ..models import Branch, Product, StockMovement, User, Warehouse
from ..commerce_models import (
    IdempotencyRecord, InvoicePayment, OperatingExpense, PurchaseOrder, PurchaseOrderLine,
    SalesInvoice, SalesInvoiceLine, SalesReturn, SalesReturnLine,
)

router = APIRouter(tags=["commerce"])


class SaleLineInput(BaseModel):
    id: uuid.UUID | None = None
    product_id: uuid.UUID
    quantity: int = Field(gt=0, le=100000)
    unit_price_minor: int = Field(ge=0, le=1000000000)


class SaleCreate(BaseModel):
    id: uuid.UUID | None = None
    branch_id: uuid.UUID
    warehouse_id: uuid.UUID
    invoice_number: str = Field(min_length=1, max_length=80)
    customer_name: str | None = Field(default=None, max_length=160)
    discount_minor: int = Field(default=0, ge=0)
    lines: list[SaleLineInput] = Field(min_length=1, max_length=200)
    initial_payment_minor: int = Field(default=0, ge=0)
    payment_method: str = Field(default="cash", pattern="^(cash|card|bank_transfer|other)$")


class SalesReturnLineInput(BaseModel):
    invoice_line_id: uuid.UUID
    quantity: int = Field(gt=0, le=100000)


class SalesReturnCreate(BaseModel):
    return_number: str = Field(min_length=1, max_length=80)
    reason: str = Field(min_length=3, max_length=500)
    refund_method: str = Field(default="cash", pattern="^(cash|card|bank_transfer|other)$")
    lines: list[SalesReturnLineInput] = Field(min_length=1, max_length=200)


class PaymentInput(BaseModel):
    amount_minor: int = Field(gt=0, le=1000000000)
    method: str = Field(pattern="^(cash|card|bank_transfer|other)$")
    reference: str | None = Field(default=None, max_length=120)


class PurchaseLineInput(BaseModel):
    id: uuid.UUID | None = None
    product_id: uuid.UUID
    quantity: int = Field(gt=0, le=1000000)
    unit_cost_minor: int = Field(ge=0, le=1000000000)


class PurchaseCreate(BaseModel):
    id: uuid.UUID | None = None
    branch_id: uuid.UUID
    warehouse_id: uuid.UUID
    order_number: str = Field(min_length=1, max_length=80)
    supplier_name: str = Field(min_length=2, max_length=180)
    lines: list[PurchaseLineInput] = Field(min_length=1, max_length=200)


class ReceiptLineInput(BaseModel):
    order_line_id: uuid.UUID
    quantity: int = Field(gt=0, le=1000000)


class PurchaseReceive(BaseModel):
    lines: list[ReceiptLineInput] = Field(min_length=1, max_length=200)
    reference: str | None = Field(default=None, max_length=100)


class ExpenseCreate(BaseModel):
    id: uuid.UUID | None = None
    branch_id: uuid.UUID | None = None
    category: str = Field(min_length=2, max_length=60)
    description: str = Field(min_length=2, max_length=2000)
    amount_minor: int = Field(gt=0, le=1000000000)
    payment_method: str = Field(pattern="^(cash|card|bank_transfer|other)$")


def _idempotency_hash(payload: BaseModel) -> str:
    canonical = json.dumps(payload.model_dump(mode="json"), sort_keys=True, separators=(",", ":"))
    return hashlib.sha256(canonical.encode("utf-8")).hexdigest()


def _company_branch_warehouse(db: Session, company_id: uuid.UUID, branch_id: uuid.UUID, warehouse_id: uuid.UUID):
    branch = db.scalar(select(Branch).where(
        Branch.id == branch_id, Branch.company_id == company_id, Branch.is_active.is_(True)
    ))
    warehouse = db.scalar(select(Warehouse).where(
        Warehouse.id == warehouse_id, Warehouse.company_id == company_id, Warehouse.branch_id == branch_id
    ))
    if branch is None or warehouse is None:
        raise HTTPException(status_code=404, detail="Branch or warehouse not found")
    return branch, warehouse



@router.get("/companies/{company_id}/reports/summary")
def company_report_summary(
    company_id: uuid.UUID,
    branch_id: uuid.UUID | None = None,
    date_from: date | None = None,
    date_to: date | None = None,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    require_company_membership(company_id, user, db)
    if date_from is not None and date_to is not None and date_from > date_to:
        raise HTTPException(status_code=422, detail="date_from must be on or before date_to")
    start_at = datetime.combine(date_from, time.min, tzinfo=timezone.utc) if date_from else None
    end_at = datetime.combine(date_to + timedelta(days=1), time.min, tzinfo=timezone.utc) if date_to else None
    from ..models import RepairOrder

    sales_query = select(
        func.count(SalesInvoice.id),
        func.coalesce(func.sum(SalesInvoice.total_minor), 0),
        func.coalesce(func.sum(SalesInvoice.paid_minor), 0),
    ).where(SalesInvoice.company_id == company_id)
    expense_query = select(
        func.count(OperatingExpense.id),
        func.coalesce(func.sum(OperatingExpense.amount_minor), 0),
    ).where(OperatingExpense.company_id == company_id)
    purchase_query = select(func.count(PurchaseOrder.id)).where(
        PurchaseOrder.company_id == company_id
    )
    stock_query = select(func.coalesce(func.sum(StockMovement.quantity_delta), 0)).where(
        StockMovement.company_id == company_id
    )
    repairs_query = select(func.count(RepairOrder.id)).where(
        RepairOrder.company_id == company_id,
        RepairOrder.status.notin_({"delivered", "cancelled"}),
    )
    if start_at is not None:
        sales_query = sales_query.where(SalesInvoice.created_at >= start_at)
        expense_query = expense_query.where(OperatingExpense.created_at >= start_at)
        purchase_query = purchase_query.where(PurchaseOrder.created_at >= start_at)
        stock_query = stock_query.where(StockMovement.created_at >= start_at)
        repairs_query = repairs_query.where(RepairOrder.created_at >= start_at)
    if end_at is not None:
        sales_query = sales_query.where(SalesInvoice.created_at < end_at)
        expense_query = expense_query.where(OperatingExpense.created_at < end_at)
        purchase_query = purchase_query.where(PurchaseOrder.created_at < end_at)
        stock_query = stock_query.where(StockMovement.created_at < end_at)
        repairs_query = repairs_query.where(RepairOrder.created_at < end_at)

    if branch_id is not None:
        branch = db.scalar(select(Branch).where(
            Branch.id == branch_id, Branch.company_id == company_id
        ))
        if branch is None:
            raise HTTPException(status_code=404, detail="Branch not found")
        sales_query = sales_query.where(SalesInvoice.branch_id == branch_id)
        expense_query = expense_query.where(OperatingExpense.branch_id == branch_id)
        purchase_query = purchase_query.where(PurchaseOrder.branch_id == branch_id)
        stock_query = stock_query.where(StockMovement.branch_id == branch_id)
        repairs_query = repairs_query.where(RepairOrder.intake_branch_id == branch_id)

    sales_count, sales_total, sales_paid = db.execute(sales_query).one()
    expense_count, expense_total = db.execute(expense_query).one()
    return {
        "sales_count": int(sales_count or 0),
        "sales_total_minor": int(sales_total or 0),
        "sales_paid_minor": int(sales_paid or 0),
        "sales_due_minor": int((sales_total or 0) - (sales_paid or 0)),
        "expenses_count": int(expense_count or 0),
        "expenses_total_minor": int(expense_total or 0),
        "purchase_orders_count": int(db.scalar(purchase_query) or 0),
        "stock_units_net": int(db.scalar(stock_query) or 0),
        "active_repairs_count": int(db.scalar(repairs_query) or 0),
    }


@router.get("/companies/{company_id}/reports/summary.csv")
def export_company_report_summary(
    company_id: uuid.UUID,
    branch_id: uuid.UUID | None = None,
    date_from: date | None = None,
    date_to: date | None = None,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    summary = company_report_summary(
        company_id=company_id,
        branch_id=branch_id,
        date_from=date_from,
        date_to=date_to,
        user=user,
        db=db,
    )
    output = io.StringIO(newline="")
    writer = csv.writer(output)
    writer.writerow(["المؤشر", "القيمة", "الوحدة"])
    rows = [
        ("عدد فواتير البيع", summary["sales_count"], "فاتورة"),
        ("إجمالي المبيعات", summary["sales_total_minor"], "وحدة نقدية صغرى"),
        ("المبالغ المحصلة", summary["sales_paid_minor"], "وحدة نقدية صغرى"),
        ("المبالغ المستحقة", summary["sales_due_minor"], "وحدة نقدية صغرى"),
        ("عدد المصروفات", summary["expenses_count"], "مصروف"),
        ("إجمالي المصروفات", summary["expenses_total_minor"], "وحدة نقدية صغرى"),
        ("أوامر الشراء", summary["purchase_orders_count"], "أمر"),
        ("صافي وحدات المخزون", summary["stock_units_net"], "وحدة"),
        ("طلبات الصيانة النشطة", summary["active_repairs_count"], "طلب"),
    ]
    writer.writerows(rows)
    content = "\ufeff" + output.getvalue()
    return StreamingResponse(
        iter([content]),
        media_type="text/csv; charset=utf-8",
        headers={"Content-Disposition": 'attachment; filename="report-summary.csv"'},
    )


@router.get("/companies/{company_id}/sales")
def list_sales(
    company_id: uuid.UUID,
    limit: int = Query(default=100, ge=1, le=250),
    offset: int = Query(default=0, ge=0),
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    require_company_membership(company_id, user, db)
    invoices = db.scalars(
        select(SalesInvoice).where(SalesInvoice.company_id == company_id)
        .order_by(SalesInvoice.created_at.desc(), SalesInvoice.id.desc())
        .offset(offset).limit(limit)
    ).all()
    return [{
        "id": str(row.id), "invoice_number": row.invoice_number,
        "customer_name": row.customer_name, "subtotal_minor": row.subtotal_minor,
        "discount_minor": row.discount_minor, "total_minor": row.total_minor,
        "paid_minor": row.paid_minor, "status": row.status, "created_at": row.created_at.isoformat()
    } for row in invoices]


@router.post("/companies/{company_id}/sales", status_code=status.HTTP_201_CREATED)
def create_sale(
    company_id: uuid.UUID,
    payload: SaleCreate,
    idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    require_company_membership(company_id, user, db, {"owner", "admin", "manager", "sales_manager", "cashier"})
    request_hash = _idempotency_hash(payload) if idempotency_key else None
    endpoint = f"POST:/companies/{company_id}/sales"
    if idempotency_key is not None:
        idempotency_key = idempotency_key.strip()
        if not idempotency_key or len(idempotency_key) > 128:
            raise HTTPException(status_code=422, detail="Idempotency-Key must contain 1 to 128 characters")
        lock_idempotency_scope(db, company_id, user.id, endpoint, idempotency_key)
        prior = db.scalar(select(IdempotencyRecord).where(
            IdempotencyRecord.company_id == company_id,
            IdempotencyRecord.user_id == user.id,
            IdempotencyRecord.endpoint == endpoint,
            IdempotencyRecord.key == idempotency_key,
        ))
        if prior is not None:
            if prior.request_hash != request_hash:
                raise HTTPException(status_code=409, detail="Idempotency key was already used with a different request")
            if prior.response_json is None:
                raise HTTPException(status_code=409, detail="An identical request is still being processed")
            return prior.response_json
    _, warehouse = _company_branch_warehouse(db, company_id, payload.branch_id, payload.warehouse_id)

    quantities = defaultdict(int)
    products = {}
    subtotal = 0
    for line in payload.lines:
        quantities[line.product_id] += line.quantity
        subtotal += line.quantity * line.unit_price_minor

    # Lock product rows in a stable order so concurrent sales and stock
    # adjustments cannot both validate the same available quantity.
    for product_id in sorted(quantities, key=str):
        product = db.scalar(select(Product).where(
            Product.id == product_id,
            Product.company_id == company_id,
            Product.is_active.is_(True),
        ).with_for_update())
        if product is None:
            raise HTTPException(status_code=404, detail="A product was not found in this company")
        products[product_id] = product

    if payload.discount_minor > subtotal:
        raise HTTPException(status_code=422, detail="Discount cannot exceed the subtotal")
    total = subtotal - payload.discount_minor
    if payload.initial_payment_minor > total:
        raise HTTPException(status_code=422, detail="Initial payment cannot exceed invoice total")

    for product_id, quantity in quantities.items():
        current = db.scalar(select(func.coalesce(func.sum(StockMovement.quantity_delta), 0)).where(
            StockMovement.company_id == company_id,
            StockMovement.warehouse_id == warehouse.id,
            StockMovement.product_id == product_id,
        )) or 0
        if int(current) < quantity:
            raise HTTPException(status_code=409, detail=f"Insufficient stock for SKU {products[product_id].sku}")

    invoice = SalesInvoice(
        id=payload.id or uuid.uuid4(),
        company_id=company_id, branch_id=payload.branch_id, warehouse_id=warehouse.id,
        invoice_number=payload.invoice_number.strip(), customer_name=payload.customer_name,
        subtotal_minor=subtotal, discount_minor=payload.discount_minor, total_minor=total,
        paid_minor=payload.initial_payment_minor,
        status="paid" if payload.initial_payment_minor == total else ("partial" if payload.initial_payment_minor else "unpaid"),
        created_by=user.id,
    )
    db.add(invoice)
    idempotency_record = None
    if idempotency_key is not None:
        idempotency_record = IdempotencyRecord(
            company_id=company_id,
            user_id=user.id,
            endpoint=endpoint,
            key=idempotency_key,
            request_hash=request_hash,
        )
        db.add(idempotency_record)
    try:
        db.flush()
        for line in payload.lines:
            db.add(SalesInvoiceLine(
                id=line.id or uuid.uuid4(),
                invoice_id=invoice.id, product_id=line.product_id, quantity=line.quantity,
                unit_price_minor=line.unit_price_minor, line_total_minor=line.quantity * line.unit_price_minor,
                unit_cost_minor=products[line.product_id].cost_price_minor,
            ))
        for product_id, quantity in quantities.items():
            db.add(StockMovement(
                company_id=company_id, branch_id=payload.branch_id, warehouse_id=warehouse.id,
                product_id=product_id, quantity_delta=-quantity, movement_type="sale",
                reference_id=invoice.invoice_number, created_by=user.id,
            ))
        accounts = ensure_default_chart(db, company_id)
        if total > 0:
            post_system_journal(
                db, company_id=company_id, user_id=user.id,
                entry_number=f"SYS-SALE-{invoice.id.hex}",
                description=f"Sales invoice {invoice.invoice_number}",
                reference=invoice.invoice_number,
                lines=[
                    (accounts["SYS-AR"], total, 0),
                    (accounts["SYS-SALES"], 0, total),
                ],
            )
        cost_total = sum(
            products[product_id].cost_price_minor * quantity
            for product_id, quantity in quantities.items()
        )
        if cost_total > 0:
            post_system_journal(
                db, company_id=company_id, user_id=user.id,
                entry_number=f"SYS-COGS-{invoice.id.hex}",
                description=f"Cost of goods sold for {invoice.invoice_number}",
                reference=invoice.invoice_number,
                lines=[
                    (accounts["SYS-COGS"], cost_total, 0),
                    (accounts["SYS-INVENTORY"], 0, cost_total),
                ],
            )
        if payload.initial_payment_minor:
            db.add(InvoicePayment(
                company_id=company_id, invoice_id=invoice.id,
                amount_minor=payload.initial_payment_minor, method=payload.payment_method,
                received_by=user.id,
            ))
            cash_account = accounts["SYS-CASH"] if payload.payment_method == "cash" else accounts["SYS-BANK"]
            post_system_journal(
                db, company_id=company_id, user_id=user.id,
                entry_number=f"SYS-RECEIPT-{invoice.id.hex}",
                description=f"Initial payment for {invoice.invoice_number}",
                reference=invoice.invoice_number,
                lines=[
                    (cash_account, payload.initial_payment_minor, 0),
                    (accounts["SYS-AR"], 0, payload.initial_payment_minor),
                ],
            )
        response = {
            "id": str(invoice.id), "invoice_number": invoice.invoice_number,
            "subtotal_minor": subtotal, "discount_minor": payload.discount_minor,
            "total_minor": total, "paid_minor": invoice.paid_minor, "status": invoice.status,
        }
        if idempotency_record is not None:
            idempotency_record.response_json = response
        db.commit()
    except IntegrityError:
        db.rollback()
        if idempotency_key is not None:
            prior = db.scalar(select(IdempotencyRecord).where(
                IdempotencyRecord.company_id == company_id,
                IdempotencyRecord.user_id == user.id,
                IdempotencyRecord.endpoint == endpoint,
                IdempotencyRecord.key == idempotency_key,
            ))
            if prior is not None and prior.request_hash == request_hash and prior.response_json is not None:
                return prior.response_json
            if prior is not None:
                raise HTTPException(status_code=409, detail="Idempotency key was already used with a different request") from None
        raise HTTPException(status_code=409, detail="Invoice number already exists or a related record changed") from None
    return response


@router.post("/companies/{company_id}/sales/{invoice_id}/payments", status_code=status.HTTP_201_CREATED)
def add_invoice_payment(
    company_id: uuid.UUID,
    invoice_id: uuid.UUID,
    payload: PaymentInput,
    idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    require_company_membership(company_id, user, db, {"owner", "admin", "manager", "sales_manager", "cashier", "accountant"})
    endpoint = f"POST:/companies/{company_id}/sales/{invoice_id}/payments"
    request_hash = _idempotency_hash(payload) if idempotency_key else None
    if idempotency_key is not None:
        idempotency_key = idempotency_key.strip()
        if not idempotency_key or len(idempotency_key) > 128:
            raise HTTPException(status_code=422, detail="Idempotency-Key must contain 1 to 128 characters")
        lock_idempotency_scope(db, company_id, user.id, endpoint, idempotency_key)
        prior = db.scalar(select(IdempotencyRecord).where(
            IdempotencyRecord.company_id == company_id,
            IdempotencyRecord.user_id == user.id,
            IdempotencyRecord.endpoint == endpoint,
            IdempotencyRecord.key == idempotency_key,
        ))
        if prior is not None:
            if prior.request_hash != request_hash:
                raise HTTPException(status_code=409, detail="Idempotency key was already used with a different request")
            if prior.response_json is None:
                raise HTTPException(status_code=409, detail="An identical request is still being processed")
            return prior.response_json

    invoice = db.scalar(select(SalesInvoice).where(
        SalesInvoice.id == invoice_id, SalesInvoice.company_id == company_id
    ).with_for_update())
    if invoice is None:
        raise HTTPException(status_code=404, detail="Invoice not found")
    outstanding = invoice.total_minor - invoice.paid_minor
    if payload.amount_minor > outstanding:
        raise HTTPException(status_code=409, detail="Payment exceeds the outstanding invoice balance")
    payment = InvoicePayment(
        company_id=company_id, invoice_id=invoice.id, amount_minor=payload.amount_minor,
        method=payload.method, reference=payload.reference, received_by=user.id,
    )
    invoice.paid_minor += payload.amount_minor
    invoice.status = "paid" if invoice.paid_minor == invoice.total_minor else "partial"
    db.add(payment)
    record = None
    if idempotency_key is not None:
        record = IdempotencyRecord(
            company_id=company_id, user_id=user.id, endpoint=endpoint,
            key=idempotency_key, request_hash=request_hash,
        )
        db.add(record)
    accounts = ensure_default_chart(db, company_id)
    cash_account = accounts["SYS-CASH"] if payload.method == "cash" else accounts["SYS-BANK"]
    post_system_journal(
        db, company_id=company_id, user_id=user.id,
        entry_number=f"SYS-PAY-{uuid.uuid4().hex}",
        description=f"Payment received for {invoice.invoice_number}",
        reference=payload.reference or invoice.invoice_number,
        lines=[
            (cash_account, payload.amount_minor, 0),
            (accounts["SYS-AR"], 0, payload.amount_minor),
        ],
    )
    response = {
        "invoice_id": str(invoice.id), "paid_minor": invoice.paid_minor,
        "outstanding_minor": invoice.total_minor - invoice.paid_minor, "status": invoice.status,
    }
    if record is not None:
        record.response_json = response
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        if idempotency_key is not None:
            prior = db.scalar(select(IdempotencyRecord).where(
                IdempotencyRecord.company_id == company_id,
                IdempotencyRecord.user_id == user.id,
                IdempotencyRecord.endpoint == endpoint,
                IdempotencyRecord.key == idempotency_key,
            ))
            if prior is not None and prior.request_hash == request_hash and prior.response_json is not None:
                return prior.response_json
            if prior is not None:
                raise HTTPException(status_code=409, detail="Idempotency key was already used with a different request") from None
        raise HTTPException(status_code=409, detail="Payment conflicts with an existing operation") from None
    return response


@router.get("/companies/{company_id}/sales/{invoice_id}")
def sales_invoice_detail(
    company_id: uuid.UUID,
    invoice_id: uuid.UUID,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    require_company_membership(company_id, user, db)
    invoice = db.scalar(select(SalesInvoice).where(
        SalesInvoice.id == invoice_id, SalesInvoice.company_id == company_id
    ))
    if invoice is None:
        raise HTTPException(status_code=404, detail="Invoice not found")
    lines = db.execute(
        select(SalesInvoiceLine, Product)
        .join(Product, Product.id == SalesInvoiceLine.product_id)
        .where(SalesInvoiceLine.invoice_id == invoice_id)
        .order_by(SalesInvoiceLine.id)
    ).all()
    result_lines = []
    for invoice_line, product in lines:
        returned_quantity = db.scalar(
            select(func.coalesce(func.sum(SalesReturnLine.quantity), 0))
            .join(SalesReturn, SalesReturn.id == SalesReturnLine.return_id)
            .where(SalesReturn.invoice_id == invoice_id,
                   SalesReturnLine.invoice_line_id == invoice_line.id)
        ) or 0
        result_lines.append({
            "id": str(invoice_line.id),
            "product_id": str(invoice_line.product_id),
            "product_name": product.name,
            "sku": product.sku,
            "quantity": invoice_line.quantity,
            "returned_quantity": int(returned_quantity),
            "returnable_quantity": invoice_line.quantity - int(returned_quantity),
            "unit_price_minor": invoice_line.unit_price_minor,
            "line_total_minor": invoice_line.line_total_minor,
        })
    return {
        "id": str(invoice.id),
        "invoice_number": invoice.invoice_number,
        "customer_name": invoice.customer_name,
        "subtotal_minor": invoice.subtotal_minor,
        "discount_minor": invoice.discount_minor,
        "total_minor": invoice.total_minor,
        "paid_minor": invoice.paid_minor,
        "status": invoice.status,
        "lines": result_lines,
    }


@router.get("/companies/{company_id}/sales/{invoice_id}/returns")
def list_sales_returns(
    company_id: uuid.UUID,
    invoice_id: uuid.UUID,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    require_company_membership(company_id, user, db)
    invoice = db.scalar(select(SalesInvoice).where(
        SalesInvoice.id == invoice_id, SalesInvoice.company_id == company_id
    ))
    if invoice is None:
        raise HTTPException(status_code=404, detail="Invoice not found")
    rows = db.scalars(
        select(SalesReturn).where(
            SalesReturn.company_id == company_id,
            SalesReturn.invoice_id == invoice_id,
        ).order_by(SalesReturn.created_at.desc())
    ).all()
    return [{
        "id": str(row.id),
        "return_number": row.return_number,
        "reason": row.reason,
        "total_minor": row.total_minor,
        "refunded_minor": row.refunded_minor,
        "refund_method": row.refund_method,
        "created_at": row.created_at.isoformat(),
    } for row in rows]


@router.post("/companies/{company_id}/sales/{invoice_id}/returns", status_code=status.HTTP_201_CREATED)
def create_sales_return(
    company_id: uuid.UUID,
    invoice_id: uuid.UUID,
    payload: SalesReturnCreate,
    idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    require_company_membership(company_id, user, db, {"owner", "admin", "manager", "sales_manager", "cashier", "accountant"})
    endpoint = f"POST:/companies/{company_id}/sales/{invoice_id}/returns"
    request_hash = _idempotency_hash(payload) if idempotency_key else None
    if idempotency_key is not None:
        idempotency_key = idempotency_key.strip()
        if not idempotency_key or len(idempotency_key) > 128:
            raise HTTPException(status_code=422, detail="Idempotency-Key must contain 1 to 128 characters")
        lock_idempotency_scope(db, company_id, user.id, endpoint, idempotency_key)
        prior = db.scalar(select(IdempotencyRecord).where(
            IdempotencyRecord.company_id == company_id,
            IdempotencyRecord.user_id == user.id,
            IdempotencyRecord.endpoint == endpoint,
            IdempotencyRecord.key == idempotency_key,
        ))
        if prior is not None:
            if prior.request_hash != request_hash:
                raise HTTPException(status_code=409, detail="Idempotency key was already used with a different request")
            if prior.response_json is None:
                raise HTTPException(status_code=409, detail="An identical request is still being processed")
            return prior.response_json

    invoice = db.scalar(select(SalesInvoice).where(
        SalesInvoice.id == invoice_id,
        SalesInvoice.company_id == company_id,
    ).with_for_update())
    if invoice is None:
        raise HTTPException(status_code=404, detail="Invoice not found")

    quantities = defaultdict(int)
    for line in payload.lines:
        quantities[line.invoice_line_id] += line.quantity
    invoice_lines = {}
    for line_id in sorted(quantities, key=str):
        invoice_line = db.scalar(select(SalesInvoiceLine).where(
            SalesInvoiceLine.id == line_id,
            SalesInvoiceLine.invoice_id == invoice_id,
        ).with_for_update())
        if invoice_line is None:
            raise HTTPException(status_code=404, detail="An invoice line was not found")
        already_returned = db.scalar(
            select(func.coalesce(func.sum(SalesReturnLine.quantity), 0))
            .join(SalesReturn, SalesReturn.id == SalesReturnLine.return_id)
            .where(
                SalesReturn.invoice_id == invoice_id,
                SalesReturnLine.invoice_line_id == line_id,
            )
        ) or 0
        if int(already_returned) + quantities[line_id] > invoice_line.quantity:
            raise HTTPException(status_code=409, detail="Return quantity exceeds the unreturned sold quantity")
        invoice_lines[line_id] = invoice_line

    gross_return_total = sum(
        quantities[line_id] * invoice_lines[line_id].unit_price_minor
        for line_id in quantities
    )
    already_returned_gross = db.scalar(
        select(func.coalesce(func.sum(SalesReturnLine.line_total_minor), 0))
        .join(SalesReturn, SalesReturn.id == SalesReturnLine.return_id)
        .where(SalesReturn.invoice_id == invoice_id)
    ) or 0
    if invoice.subtotal_minor > 0:
        discount_before = (invoice.discount_minor * int(already_returned_gross)) // invoice.subtotal_minor
        discount_after = (
            invoice.discount_minor * (int(already_returned_gross) + gross_return_total)
        ) // invoice.subtotal_minor
        allocated_discount = discount_after - discount_before
    else:
        allocated_discount = 0
    return_total = gross_return_total - allocated_discount
    cost_total = sum(
        quantities[line_id] * invoice_lines[line_id].unit_cost_minor
        for line_id in quantities
    )
    if return_total <= 0:
        raise HTTPException(status_code=422, detail="A zero-value return cannot be refunded")
    if return_total > invoice.total_minor:
        raise HTTPException(status_code=409, detail="Return exceeds the remaining invoice value")

    refunded = min(return_total, invoice.paid_minor)
    returned = SalesReturn(
        company_id=company_id,
        invoice_id=invoice_id,
        return_number=payload.return_number.strip(),
        reason=payload.reason.strip(),
        total_minor=return_total,
        refunded_minor=refunded,
        refund_method=payload.refund_method,
        created_by=user.id,
    )
    db.add(returned)
    db.flush()

    for line_id, quantity in quantities.items():
        invoice_line = invoice_lines[line_id]
        product = db.scalar(select(Product).where(
            Product.id == invoice_line.product_id,
            Product.company_id == company_id,
        ).with_for_update())
        if product is None:
            raise HTTPException(status_code=404, detail="Returned product was not found")
        db.add(SalesReturnLine(
            return_id=returned.id,
            invoice_line_id=line_id,
            product_id=invoice_line.product_id,
            quantity=quantity,
            unit_price_minor=invoice_line.unit_price_minor,
            unit_cost_minor=invoice_line.unit_cost_minor,
            line_total_minor=quantity * invoice_line.unit_price_minor,
        ))
        db.add(StockMovement(
            company_id=company_id,
            branch_id=invoice.branch_id,
            warehouse_id=invoice.warehouse_id,
            product_id=invoice_line.product_id,
            quantity_delta=quantity,
            movement_type="sale_return",
            reference_id=returned.return_number,
            created_by=user.id,
        ))

    invoice.total_minor -= return_total
    invoice.paid_minor -= refunded
    invoice.status = "paid" if invoice.total_minor == 0 or invoice.paid_minor == invoice.total_minor else (
        "partial" if invoice.paid_minor > 0 else "unpaid"
    )

    accounts = ensure_default_chart(db, company_id)
    refund_cash_account = accounts["SYS-CASH"] if payload.refund_method == "cash" else accounts["SYS-BANK"]
    journal_lines = [(accounts["SYS-SALES-RETURNS"], return_total, 0)]
    if refunded:
        journal_lines.append((refund_cash_account, 0, refunded))
    receivable_reduction = return_total - refunded
    if receivable_reduction:
        journal_lines.append((accounts["SYS-AR"], 0, receivable_reduction))
    post_system_journal(
        db, company_id=company_id, user_id=user.id,
        entry_number=f"SYS-RETURN-{returned.id.hex}",
        description=f"Sales return {returned.return_number}",
        reference=returned.return_number,
        lines=journal_lines,
    )
    if cost_total:
        post_system_journal(
            db, company_id=company_id, user_id=user.id,
            entry_number=f"SYS-RETURN-COGS-{returned.id.hex}",
            description=f"Inventory cost reversal for {returned.return_number}",
            reference=returned.return_number,
            lines=[
                (accounts["SYS-INVENTORY"], cost_total, 0),
                (accounts["SYS-COGS"], 0, cost_total),
            ],
        )

    response = {
        "id": str(returned.id),
        "return_number": returned.return_number,
        "invoice_id": str(invoice.id),
        "total_minor": return_total,
        "refunded_minor": refunded,
        "receivable_reduction_minor": receivable_reduction,
        "invoice_total_minor": invoice.total_minor,
        "invoice_paid_minor": invoice.paid_minor,
        "invoice_status": invoice.status,
    }
    if idempotency_key is not None:
        db.add(IdempotencyRecord(
            company_id=company_id, user_id=user.id, endpoint=endpoint,
            key=idempotency_key, request_hash=request_hash, response_json=response,
        ))
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        if idempotency_key is not None:
            prior = db.scalar(select(IdempotencyRecord).where(
                IdempotencyRecord.company_id == company_id,
                IdempotencyRecord.user_id == user.id,
                IdempotencyRecord.endpoint == endpoint,
                IdempotencyRecord.key == idempotency_key,
            ))
            if prior is not None and prior.request_hash == request_hash and prior.response_json is not None:
                return prior.response_json
            if prior is not None:
                raise HTTPException(status_code=409, detail="Idempotency key was already used with a different request") from None
        raise HTTPException(status_code=409, detail="Return conflicts with an existing operation") from None
    return response


@router.get("/companies/{company_id}/purchases")
def list_purchases(
    company_id: uuid.UUID,
    limit: int = Query(default=100, ge=1, le=250),
    offset: int = Query(default=0, ge=0),
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    require_company_membership(company_id, user, db)
    rows = db.scalars(
        select(PurchaseOrder).where(PurchaseOrder.company_id == company_id)
        .order_by(PurchaseOrder.created_at.desc(), PurchaseOrder.id.desc())
        .offset(offset).limit(limit)
    ).all()
    return [{"id": str(row.id), "order_number": row.order_number, "supplier_name": row.supplier_name,
             "status": row.status, "created_at": row.created_at.isoformat()} for row in rows]


@router.get("/companies/{company_id}/purchases/{order_id}")
def get_purchase(company_id: uuid.UUID, order_id: uuid.UUID,
                 user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    require_company_membership(company_id, user, db)
    order = db.scalar(select(PurchaseOrder).where(
        PurchaseOrder.id == order_id, PurchaseOrder.company_id == company_id
    ))
    if order is None:
        raise HTTPException(status_code=404, detail="Purchase order not found")
    lines = db.scalars(
        select(PurchaseOrderLine).where(PurchaseOrderLine.order_id == order.id)
        .order_by(PurchaseOrderLine.id)
    ).all()
    return {
        "id": str(order.id),
        "order_number": order.order_number,
        "supplier_name": order.supplier_name,
        "status": order.status,
        "branch_id": str(order.branch_id),
        "warehouse_id": str(order.warehouse_id),
        "lines": [{
            "id": str(line.id),
            "product_id": str(line.product_id),
            "quantity_ordered": line.ordered_quantity,
            "quantity_received": line.received_quantity,
            "unit_cost_minor": line.unit_cost_minor,
        } for line in lines],
    }


@router.post("/companies/{company_id}/purchases", status_code=status.HTTP_201_CREATED)
def create_purchase(
    company_id: uuid.UUID,
    payload: PurchaseCreate,
    idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    require_company_membership(company_id, user, db, {"owner", "admin", "manager", "stock_clerk"})
    endpoint = f"POST:/companies/{company_id}/purchases"
    request_hash = _idempotency_hash(payload) if idempotency_key else None
    if idempotency_key is not None:
        idempotency_key = idempotency_key.strip()
        if not idempotency_key or len(idempotency_key) > 128:
            raise HTTPException(status_code=422, detail="Idempotency-Key must contain 1 to 128 characters")
        lock_idempotency_scope(db, company_id, user.id, endpoint, idempotency_key)
        prior = db.scalar(select(IdempotencyRecord).where(
            IdempotencyRecord.company_id == company_id,
            IdempotencyRecord.user_id == user.id,
            IdempotencyRecord.endpoint == endpoint,
            IdempotencyRecord.key == idempotency_key,
        ))
        if prior is not None:
            if prior.request_hash != request_hash:
                raise HTTPException(status_code=409, detail="Idempotency key was already used with a different request")
            if prior.response_json is None:
                raise HTTPException(status_code=409, detail="An identical request is still being processed")
            return prior.response_json
    _, warehouse = _company_branch_warehouse(db, company_id, payload.branch_id, payload.warehouse_id)
    for line in payload.lines:
        product = db.scalar(select(Product).where(Product.id == line.product_id, Product.company_id == company_id, Product.is_active.is_(True)))
        if product is None:
            raise HTTPException(status_code=404, detail="A product was not found in this company")
    order = PurchaseOrder(
        id=payload.id or uuid.uuid4(),
        company_id=company_id, branch_id=payload.branch_id, warehouse_id=warehouse.id,
        order_number=payload.order_number.strip(), supplier_name=payload.supplier_name.strip(), created_by=user.id,
    )
    db.add(order)
    try:
        db.flush()
        for line in payload.lines:
            db.add(PurchaseOrderLine(
                id=line.id or uuid.uuid4(),
                order_id=order.id, product_id=line.product_id, ordered_quantity=line.quantity,
                received_quantity=0, unit_cost_minor=line.unit_cost_minor,
            ))
        response = {"id": str(order.id), "order_number": order.order_number, "status": order.status}
        if idempotency_key is not None:
            db.add(IdempotencyRecord(
                company_id=company_id, user_id=user.id, endpoint=endpoint,
                key=idempotency_key, request_hash=request_hash, response_json=response,
            ))
        db.commit()
    except IntegrityError:
        db.rollback()
        if idempotency_key is not None:
            prior = db.scalar(select(IdempotencyRecord).where(
                IdempotencyRecord.company_id == company_id,
                IdempotencyRecord.user_id == user.id,
                IdempotencyRecord.endpoint == endpoint,
                IdempotencyRecord.key == idempotency_key,
            ))
            if prior is not None and prior.request_hash == request_hash and prior.response_json is not None:
                return prior.response_json
        raise HTTPException(status_code=409, detail="Purchase order conflicts with an existing operation") from None
    return response


@router.post("/companies/{company_id}/purchases/{order_id}/receipts")
def receive_purchase(
    company_id: uuid.UUID,
    order_id: uuid.UUID,
    payload: PurchaseReceive,
    idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    require_company_membership(company_id, user, db, {"owner", "admin", "manager", "stock_clerk"})
    endpoint = f"POST:/companies/{company_id}/purchases/{order_id}/receipts"
    request_hash = _idempotency_hash(payload) if idempotency_key else None
    if idempotency_key is not None:
        idempotency_key = idempotency_key.strip()
        if not idempotency_key or len(idempotency_key) > 128:
            raise HTTPException(status_code=422, detail="Idempotency-Key must contain 1 to 128 characters")
        lock_idempotency_scope(db, company_id, user.id, endpoint, idempotency_key)

    # Lock the order before checking the key so concurrent retries serialize.
    order = db.scalar(select(PurchaseOrder).where(
        PurchaseOrder.id == order_id, PurchaseOrder.company_id == company_id
    ).with_for_update())
    if idempotency_key is not None:
        prior = db.scalar(select(IdempotencyRecord).where(
            IdempotencyRecord.company_id == company_id,
            IdempotencyRecord.user_id == user.id,
            IdempotencyRecord.endpoint == endpoint,
            IdempotencyRecord.key == idempotency_key,
        ))
        if prior is not None:
            if prior.request_hash != request_hash:
                raise HTTPException(status_code=409, detail="Idempotency key was already used with a different request")
            if prior.response_json is None:
                raise HTTPException(status_code=409, detail="An identical request is still being processed")
            return prior.response_json
    if order is None or order.status in {"received", "cancelled"}:
        raise HTTPException(status_code=404, detail="Open purchase order not found")
    requested_ids = [line.order_line_id for line in payload.lines]
    if len(set(requested_ids)) != len(requested_ids):
        raise HTTPException(status_code=422, detail="Each purchase line may appear only once per receipt")
    lines = []
    for item in payload.lines:
        line = db.scalar(select(PurchaseOrderLine).where(
            PurchaseOrderLine.id == item.order_line_id, PurchaseOrderLine.order_id == order.id
        ).with_for_update())
        if line is None:
            raise HTTPException(status_code=404, detail="Purchase order line not found")
        if item.quantity > line.ordered_quantity - line.received_quantity:
            raise HTTPException(status_code=409, detail="Receipt exceeds the outstanding ordered quantity")
        lines.append((line, item.quantity))

    receipt_cost = 0
    for line, quantity in lines:
        line.received_quantity += quantity
        receipt_cost += quantity * line.unit_cost_minor
        db.add(StockMovement(
            company_id=company_id, branch_id=order.branch_id, warehouse_id=order.warehouse_id,
            product_id=line.product_id, quantity_delta=quantity, movement_type="purchase_receipt",
            reference_id=payload.reference or order.order_number, created_by=user.id,
        ))
    if receipt_cost > 0:
        accounts = ensure_default_chart(db, company_id)
        post_system_journal(
            db, company_id=company_id, user_id=user.id,
            entry_number=f"SYS-PURCHASE-{uuid.uuid4().hex}",
            description=f"Inventory received for {order.order_number}",
            reference=payload.reference or order.order_number,
            lines=[
                (accounts["SYS-INVENTORY"], receipt_cost, 0),
                (accounts["SYS-AP"], 0, receipt_cost),
            ],
        )
    all_lines = db.scalars(select(PurchaseOrderLine).where(PurchaseOrderLine.order_id == order.id)).all()
    order.status = "received" if all(line.received_quantity == line.ordered_quantity for line in all_lines) else "partially_received"
    response = {"order_id": str(order.id), "status": order.status,
                "received_now": sum(quantity for _, quantity in lines)}
    if idempotency_key is not None:
        db.add(IdempotencyRecord(
            company_id=company_id, user_id=user.id, endpoint=endpoint,
            key=idempotency_key, request_hash=request_hash, response_json=response,
        ))
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        if idempotency_key is not None:
            prior = db.scalar(select(IdempotencyRecord).where(
                IdempotencyRecord.company_id == company_id,
                IdempotencyRecord.user_id == user.id,
                IdempotencyRecord.endpoint == endpoint,
                IdempotencyRecord.key == idempotency_key,
            ))
            if prior is not None and prior.request_hash == request_hash and prior.response_json is not None:
                return prior.response_json
        raise HTTPException(status_code=409, detail="Purchase receipt conflicts with an existing operation") from None
    return response


@router.get("/companies/{company_id}/expenses")
def list_expenses(
    company_id: uuid.UUID,
    limit: int = Query(default=100, ge=1, le=250),
    offset: int = Query(default=0, ge=0),
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    require_company_membership(company_id, user, db)
    rows = db.scalars(
        select(OperatingExpense)
        .where(OperatingExpense.company_id == company_id)
        .order_by(OperatingExpense.created_at.desc(), OperatingExpense.id.desc())
        .offset(offset)
        .limit(limit)
    ).all()
    return [{"id": str(row.id), "category": row.category, "description": row.description,
             "amount_minor": row.amount_minor, "payment_method": row.payment_method,
             "branch_id": str(row.branch_id) if row.branch_id else None,
             "created_at": row.created_at.isoformat()} for row in rows]


@router.post("/companies/{company_id}/expenses", status_code=status.HTTP_201_CREATED)
def create_expense(
    company_id: uuid.UUID,
    payload: ExpenseCreate,
    idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    require_company_membership(company_id, user, db, {"owner", "admin", "manager", "accountant"})
    endpoint = f"POST:/companies/{company_id}/expenses"
    request_hash = _idempotency_hash(payload) if idempotency_key else None
    if idempotency_key is not None:
        idempotency_key = idempotency_key.strip()
        if not idempotency_key or len(idempotency_key) > 128:
            raise HTTPException(status_code=422, detail="Idempotency-Key must contain 1 to 128 characters")
        lock_idempotency_scope(db, company_id, user.id, endpoint, idempotency_key)
        prior = db.scalar(select(IdempotencyRecord).where(
            IdempotencyRecord.company_id == company_id,
            IdempotencyRecord.user_id == user.id,
            IdempotencyRecord.endpoint == endpoint,
            IdempotencyRecord.key == idempotency_key,
        ))
        if prior is not None:
            if prior.request_hash != request_hash:
                raise HTTPException(status_code=409, detail="Idempotency key was already used with a different request")
            if prior.response_json is None:
                raise HTTPException(status_code=409, detail="An identical request is still being processed")
            return prior.response_json
    if payload.branch_id is not None:
        branch = db.scalar(select(Branch).where(
            Branch.id == payload.branch_id, Branch.company_id == company_id
        ))
        if branch is None:
            raise HTTPException(status_code=404, detail="Branch not found")
    expense = OperatingExpense(
        id=payload.id or uuid.uuid4(),
        company_id=company_id, branch_id=payload.branch_id, category=payload.category.strip(),
        description=payload.description.strip(), amount_minor=payload.amount_minor,
        payment_method=payload.payment_method, created_by=user.id,
    )
    db.add(expense)
    db.flush()
    accounts = ensure_default_chart(db, company_id)
    cash_account = accounts["SYS-CASH"] if payload.payment_method == "cash" else accounts["SYS-BANK"]
    post_system_journal(
        db, company_id=company_id, user_id=user.id,
        entry_number=f"SYS-EXPENSE-{expense.id.hex}",
        description=expense.description,
        reference=str(expense.id),
        lines=[
            (accounts["SYS-EXPENSES"], expense.amount_minor, 0),
            (cash_account, 0, expense.amount_minor),
        ],
    )
    response = {"id": str(expense.id), "amount_minor": expense.amount_minor, "category": expense.category}
    if idempotency_key is not None:
        db.add(IdempotencyRecord(
            company_id=company_id, user_id=user.id, endpoint=endpoint,
            key=idempotency_key, request_hash=request_hash, response_json=response,
        ))
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        if idempotency_key is not None:
            prior = db.scalar(select(IdempotencyRecord).where(
                IdempotencyRecord.company_id == company_id,
                IdempotencyRecord.user_id == user.id,
                IdempotencyRecord.endpoint == endpoint,
                IdempotencyRecord.key == idempotency_key,
            ))
            if prior is not None and prior.request_hash == request_hash and prior.response_json is not None:
                return prior.response_json
            if prior is not None:
                raise HTTPException(status_code=409, detail="Idempotency key was already used with a different request") from None
        raise HTTPException(status_code=409, detail="Expense conflicts with an existing operation") from None
    return response
