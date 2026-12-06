import uuid
from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy import select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from ..database import get_db
from ..dependencies import get_current_user, require_company_membership
from ..models import Product, User
from ..schemas import ProductCreate, ProductRead

router = APIRouter(tags=["catalog"])


@router.get("/companies/{company_id}/products", response_model=list[ProductRead])
def list_products(company_id: uuid.UUID, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    require_company_membership(company_id, user, db)
    return list(db.scalars(select(Product).where(Product.company_id == company_id, Product.is_active.is_(True)).order_by(Product.name)).all())


@router.post("/companies/{company_id}/products", response_model=ProductRead, status_code=status.HTTP_201_CREATED)
def create_product(company_id: uuid.UUID, payload: ProductCreate, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    require_company_membership(company_id, user, db, {"owner", "admin", "manager"})
    product = Product(
        company_id=company_id, sku=payload.sku.strip().upper(), name=payload.name.strip(),
        barcode=payload.barcode, unit_price_minor=payload.unit_price_minor,
        cost_price_minor=payload.cost_price_minor,
    )
    db.add(product)
    try:
        db.commit()
        db.refresh(product)
    except IntegrityError:
        db.rollback()
        raise HTTPException(status_code=409, detail="SKU already exists in this company") from None
    return product
