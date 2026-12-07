import hashlib
import json
import uuid
from fastapi import APIRouter, Depends, Header, HTTPException, Query, status
from pydantic import BaseModel, Field, field_validator
from sqlalchemy import func, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from ..database import get_db
from ..idempotency import lock_idempotency_scope
from ..dependencies import get_current_user, require_company_membership
from ..models import Branch, Product, StockMovement, User, Warehouse
from ..commerce_models import IdempotencyRecord


router = APIRouter(tags=["inventory"])


def _request_hash(payload: BaseModel) -> str:
    canonical = json.dumps(payload.model_dump(mode="json"), sort_keys=True, separators=(",", ":"))
    return hashlib.sha256(canonical.encode("utf-8")).hexdigest()


def _existing_idempotency(db: Session, company_id: uuid.UUID, user_id: uuid.UUID,
                          endpoint: str, key: str, request_hash: str):
    record = db.scalar(select(IdempotencyRecord).where(
        IdempotencyRecord.company_id == company_id,
        IdempotencyRecord.user_id == user_id,
        IdempotencyRecord.endpoint == endpoint,
        IdempotencyRecord.key == key,
    ))
    if record is None:
        return None
    if record.request_hash != request_hash:
        raise HTTPException(status_code=409, detail="Idempotency key was already used with a different request")
    if record.response_json is None:
        raise HTTPException(status_code=409, detail="An identical request is still being processed")
    return record.response_json


class WarehouseCreate(BaseModel):
    branch_id: uuid.UUID
    name: str = Field(min_length=2, max_length=160)
    code: str = Field(min_length=2, max_length=32, pattern=r"^[A-Za-z0-9_-]+$")


class StockReceipt(BaseModel):
    branch_id: uuid.UUID
    warehouse_id: uuid.UUID
    product_id: uuid.UUID
    quantity: int = Field(gt=0, le=1_000_000)
    reference: str | None = Field(default=None, max_length=100)



class StockAdjustment(BaseModel):
    branch_id: uuid.UUID
    warehouse_id: uuid.UUID
    product_id: uuid.UUID
    quantity_delta: int = Field(ge=-1_000_000, le=1_000_000)
    reason: str = Field(min_length=3, max_length=240)

    @field_validator("quantity_delta")
    @classmethod
    def quantity_delta_must_be_nonzero(cls, value: int) -> int:
        if value == 0:
            raise ValueError("quantity_delta must not be zero")
        return value


class StockTransfer(BaseModel):
    branch_id: uuid.UUID
    source_warehouse_id: uuid.UUID
    destination_warehouse_id: uuid.UUID
    product_id: uuid.UUID
    quantity: int = Field(gt=0, le=1_000_000)
    reference: str | None = Field(default=None, max_length=100)


class StockBalance(BaseModel):
    product_id: uuid.UUID
    warehouse_id: uuid.UUID
    quantity: int


@router.get("/companies/{company_id}/warehouses")
def list_warehouses(company_id: uuid.UUID, branch_id: uuid.UUID | None = None,
                    user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    require_company_membership(company_id, user, db)
    statement = select(Warehouse).where(Warehouse.company_id == company_id)
    if branch_id is not None:
        statement = statement.where(Warehouse.branch_id == branch_id)
    return [
        {"id": str(row.id), "branch_id": str(row.branch_id), "name": row.name, "code": row.code}
        for row in db.scalars(statement.order_by(Warehouse.name)).all()
    ]



@router.post("/companies/{company_id}/warehouses", status_code=status.HTTP_201_CREATED)
def create_warehouse(company_id: uuid.UUID, payload: WarehouseCreate,
                     user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    require_company_membership(company_id, user, db, {"owner", "admin", "manager"})
    branch = db.scalar(select(Branch).where(
        Branch.id == payload.branch_id,
        Branch.company_id == company_id,
        Branch.is_active.is_(True),
    ))
    if branch is None:
        raise HTTPException(status_code=404, detail="Branch not found")
    warehouse = Warehouse(
        company_id=company_id,
        branch_id=branch.id,
        name=payload.name.strip(),
        code=payload.code.strip().upper(),
    )
    db.add(warehouse)
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        raise HTTPException(status_code=409, detail="Warehouse code already exists in this branch") from None
    db.refresh(warehouse)
    return {"id": str(warehouse.id), "branch_id": str(warehouse.branch_id),
            "name": warehouse.name, "code": warehouse.code}



@router.get("/companies/{company_id}/stock/movements")
def stock_movement_history(
    company_id: uuid.UUID,
    warehouse_id: uuid.UUID | None = None,
    product_id: uuid.UUID | None = None,
    limit: int = Query(default=100, ge=1, le=250),
    offset: int = Query(default=0, ge=0),
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    require_company_membership(company_id, user, db)
    statement = (
        select(StockMovement, Product.name, Product.sku, Warehouse.name)
        .join(Product, (Product.id == StockMovement.product_id) & (Product.company_id == StockMovement.company_id))
        .join(Warehouse, (Warehouse.id == StockMovement.warehouse_id) & (Warehouse.company_id == StockMovement.company_id))
        .where(StockMovement.company_id == company_id)
    )
    if warehouse_id is not None:
        statement = statement.where(StockMovement.warehouse_id == warehouse_id)
    if product_id is not None:
        statement = statement.where(StockMovement.product_id == product_id)
    rows = db.execute(
        statement.order_by(StockMovement.created_at.desc(), StockMovement.id.desc()).offset(offset).limit(limit)
    ).all()
    return [{
        "id": str(movement.id),
        "branch_id": str(movement.branch_id),
        "warehouse_id": str(movement.warehouse_id),
        "warehouse_name": warehouse_name,
        "product_id": str(movement.product_id),
        "product_name": product_name,
        "sku": sku,
        "quantity_delta": movement.quantity_delta,
        "movement_type": movement.movement_type,
        "reference": movement.reference_id,
        "created_at": movement.created_at.isoformat(),
    } for movement, product_name, sku, warehouse_name in rows]


@router.get("/companies/{company_id}/stock", response_model=list[StockBalance])
def stock_balances(company_id: uuid.UUID, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    require_company_membership(company_id, user, db)
    statement = (
        select(
            StockMovement.product_id,
            StockMovement.warehouse_id,
            func.sum(StockMovement.quantity_delta).label("quantity"),
        )
        .where(StockMovement.company_id == company_id)
        .group_by(StockMovement.product_id, StockMovement.warehouse_id)
        .order_by(StockMovement.warehouse_id, StockMovement.product_id)
    )
    return [
        StockBalance(product_id=row.product_id, warehouse_id=row.warehouse_id, quantity=int(row.quantity or 0))
        for row in db.execute(statement)
    ]



@router.post("/companies/{company_id}/stock/adjustments", status_code=status.HTTP_201_CREATED)
def adjust_stock(
    company_id: uuid.UUID,
    payload: StockAdjustment,
    idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    require_company_membership(company_id, user, db, {"owner", "admin", "manager", "stock_clerk"})
    endpoint = f"POST:/companies/{company_id}/stock/adjustments"
    request_hash = _request_hash(payload) if idempotency_key else None
    if idempotency_key is not None:
        idempotency_key = idempotency_key.strip()
        if not idempotency_key or len(idempotency_key) > 128:
            raise HTTPException(status_code=422, detail="Idempotency-Key must contain 1 to 128 characters")
        lock_idempotency_scope(db, company_id, user.id, endpoint, idempotency_key)
        replay = _existing_idempotency(db, company_id, user.id, endpoint, idempotency_key, request_hash)
        if replay is not None:
            return replay
    branch = db.scalar(select(Branch).where(
        Branch.id == payload.branch_id, Branch.company_id == company_id, Branch.is_active.is_(True)
    ))
    warehouse = db.scalar(select(Warehouse).where(
        Warehouse.id == payload.warehouse_id, Warehouse.company_id == company_id,
        Warehouse.branch_id == payload.branch_id,
    ))
    product = db.scalar(select(Product).where(
        Product.id == payload.product_id, Product.company_id == company_id, Product.is_active.is_(True)
    ).with_for_update())
    if branch is None or warehouse is None or product is None:
        raise HTTPException(status_code=404, detail="Branch, warehouse or product not found in this company")
    current = db.scalar(select(func.coalesce(func.sum(StockMovement.quantity_delta), 0)).where(
        StockMovement.company_id == company_id,
        StockMovement.warehouse_id == warehouse.id,
        StockMovement.product_id == product.id,
    )) or 0
    if int(current) + payload.quantity_delta < 0:
        raise HTTPException(status_code=409, detail="Adjustment would make stock negative")
    movement = StockMovement(
        company_id=company_id, branch_id=branch.id, warehouse_id=warehouse.id,
        product_id=product.id, quantity_delta=payload.quantity_delta,
        movement_type="adjustment", reference_id=payload.reason.strip(), created_by=user.id,
    )
    db.add(movement)
    response = {"movement_id": str(movement.id), "quantity_delta": payload.quantity_delta,
                "balance": int(current) + payload.quantity_delta}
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
            replay = _existing_idempotency(db, company_id, user.id, endpoint, idempotency_key, request_hash)
            if replay is not None:
                return replay
        raise HTTPException(status_code=409, detail="Stock adjustment conflicts with an existing operation") from None
    return response


@router.post("/companies/{company_id}/stock/transfers", status_code=status.HTTP_201_CREATED)
def transfer_stock(
    company_id: uuid.UUID,
    payload: StockTransfer,
    idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    require_company_membership(company_id, user, db, {"owner", "admin", "manager", "stock_clerk"})
    endpoint = f"POST:/companies/{company_id}/stock/transfers"
    request_hash = _request_hash(payload) if idempotency_key else None
    if idempotency_key is not None:
        idempotency_key = idempotency_key.strip()
        if not idempotency_key or len(idempotency_key) > 128:
            raise HTTPException(status_code=422, detail="Idempotency-Key must contain 1 to 128 characters")
        lock_idempotency_scope(db, company_id, user.id, endpoint, idempotency_key)
        replay = _existing_idempotency(db, company_id, user.id, endpoint, idempotency_key, request_hash)
        if replay is not None:
            return replay
    if payload.source_warehouse_id == payload.destination_warehouse_id:
        raise HTTPException(status_code=422, detail="Source and destination warehouses must differ")
    branch = db.scalar(select(Branch).where(
        Branch.id == payload.branch_id, Branch.company_id == company_id, Branch.is_active.is_(True)
    ))
    source = db.scalar(select(Warehouse).where(
        Warehouse.id == payload.source_warehouse_id, Warehouse.company_id == company_id,
        Warehouse.branch_id == payload.branch_id,
    ))
    destination = db.scalar(select(Warehouse).where(
        Warehouse.id == payload.destination_warehouse_id, Warehouse.company_id == company_id,
        Warehouse.branch_id == payload.branch_id,
    ))
    product = db.scalar(select(Product).where(
        Product.id == payload.product_id, Product.company_id == company_id, Product.is_active.is_(True)
    ).with_for_update())
    if branch is None or source is None or destination is None or product is None:
        raise HTTPException(status_code=404, detail="Branch, warehouses or product not found in this company")
    current = db.scalar(select(func.coalesce(func.sum(StockMovement.quantity_delta), 0)).where(
        StockMovement.company_id == company_id,
        StockMovement.warehouse_id == source.id,
        StockMovement.product_id == product.id,
    )) or 0
    if int(current) < payload.quantity:
        raise HTTPException(status_code=409, detail="Insufficient stock in source warehouse")
    reference = payload.reference or f"transfer:{uuid.uuid4()}"
    db.add_all([
        StockMovement(
            company_id=company_id, branch_id=branch.id, warehouse_id=source.id,
            product_id=product.id, quantity_delta=-payload.quantity,
            movement_type="transfer_out", reference_id=reference, created_by=user.id,
        ),
        StockMovement(
            company_id=company_id, branch_id=branch.id, warehouse_id=destination.id,
            product_id=product.id, quantity_delta=payload.quantity,
            movement_type="transfer_in", reference_id=reference, created_by=user.id,
        ),
    ])
    response = {"reference": reference, "quantity": payload.quantity,
                "source_balance": int(current) - payload.quantity}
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
            replay = _existing_idempotency(db, company_id, user.id, endpoint, idempotency_key, request_hash)
            if replay is not None:
                return replay
        raise HTTPException(status_code=409, detail="Stock transfer conflicts with an existing operation") from None
    return response


@router.post("/companies/{company_id}/stock/receipts", status_code=status.HTTP_201_CREATED)
def receive_stock(
    company_id: uuid.UUID,
    payload: StockReceipt,
    idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    require_company_membership(company_id, user, db, {"owner", "admin", "manager", "stock_clerk"})
    endpoint = f"POST:/companies/{company_id}/stock/receipts"
    request_hash = _request_hash(payload) if idempotency_key else None
    if idempotency_key is not None:
        idempotency_key = idempotency_key.strip()
        if not idempotency_key or len(idempotency_key) > 128:
            raise HTTPException(status_code=422, detail="Idempotency-Key must contain 1 to 128 characters")
        lock_idempotency_scope(db, company_id, user.id, endpoint, idempotency_key)
        replay = _existing_idempotency(db, company_id, user.id, endpoint, idempotency_key, request_hash)
        if replay is not None:
            return replay

    branch = db.scalar(select(Branch).where(
        Branch.id == payload.branch_id,
        Branch.company_id == company_id,
        Branch.is_active.is_(True),
    ))
    warehouse = db.scalar(select(Warehouse).where(
        Warehouse.id == payload.warehouse_id,
        Warehouse.company_id == company_id,
        Warehouse.branch_id == payload.branch_id,
    ))
    product = db.scalar(select(Product).where(
        Product.id == payload.product_id,
        Product.company_id == company_id,
        Product.is_active.is_(True),
    ).with_for_update())
    if branch is None or warehouse is None or product is None:
        raise HTTPException(status_code=404, detail="Branch, warehouse or product not found")

    movement = StockMovement(
        company_id=company_id,
        branch_id=branch.id,
        warehouse_id=warehouse.id,
        product_id=product.id,
        quantity_delta=payload.quantity,
        movement_type="receipt",
        reference_id=payload.reference,
        created_by=user.id,
    )
    db.add(movement)
    db.flush()
    response = {"movement_id": str(movement.id), "quantity_added": payload.quantity}
    if idempotency_key is not None:
        db.add(IdempotencyRecord(
            company_id=company_id,
            user_id=user.id,
            endpoint=endpoint,
            key=idempotency_key,
            request_hash=request_hash,
            response_json=response,
        ))
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        if idempotency_key is not None:
            replay = _existing_idempotency(db, company_id, user.id, endpoint, idempotency_key, request_hash)
            if replay is not None:
                return replay
        raise HTTPException(status_code=409, detail="Stock receipt conflicts with an existing operation") from None
    return response
