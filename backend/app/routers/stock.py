import uuid
from fastapi import APIRouter, Depends, HTTPException, status
from pydantic import BaseModel, Field
from sqlalchemy import func, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from ..database import get_db
from ..dependencies import get_current_user, require_company_membership
from ..models import Branch, Product, StockMovement, User, Warehouse

router = APIRouter(tags=["inventory"])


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


@router.post("/companies/{company_id}/stock/receipts", status_code=status.HTTP_201_CREATED)
def receive_stock(company_id: uuid.UUID, payload: StockReceipt, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    require_company_membership(company_id, user, db, {"owner", "admin", "manager", "stock_clerk"})
    branch = db.scalar(select(Branch).where(Branch.id == payload.branch_id, Branch.company_id == company_id, Branch.is_active.is_(True)))
    warehouse = db.scalar(select(Warehouse).where(
        Warehouse.id == payload.warehouse_id,
        Warehouse.company_id == company_id,
        Warehouse.branch_id == payload.branch_id,
    ))
    product = db.scalar(select(Product).where(Product.id == payload.product_id, Product.company_id == company_id, Product.is_active.is_(True)))
    if branch is None or warehouse is None or product is None:
        raise HTTPException(status_code=404, detail="Branch, warehouse or product not found in this company")
    movement = StockMovement(
        company_id=company_id, branch_id=branch.id, warehouse_id=warehouse.id,
        product_id=product.id, quantity_delta=payload.quantity, movement_type="receipt",
        reference_id=payload.reference, created_by=user.id,
    )
    db.add(movement)
    db.commit()
    db.refresh(movement)
    return {"movement_id": movement.id, "quantity_added": payload.quantity}
