import hashlib
import json
import uuid
from fastapi import APIRouter, Depends, Header, HTTPException, status
from sqlalchemy import select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from ..database import get_db
from ..idempotency import lock_idempotency_scope
from ..dependencies import get_current_user, require_company_membership
from ..models import Product, User
from ..commerce_models import IdempotencyRecord
from ..schemas import ProductActiveUpdate, ProductCreate, ProductRead

router = APIRouter(tags=["catalog"])


@router.get("/companies/{company_id}/products", response_model=list[ProductRead])
def list_products(company_id: uuid.UUID, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    require_company_membership(company_id, user, db)
    return list(db.scalars(select(Product).where(Product.company_id == company_id, Product.is_active.is_(True)).order_by(Product.name)).all())


@router.post("/companies/{company_id}/products", response_model=ProductRead, status_code=status.HTTP_201_CREATED)
def create_product(
    company_id: uuid.UUID,
    payload: ProductCreate,
    idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    require_company_membership(company_id, user, db, {"owner", "admin", "manager"})
    endpoint = f"POST:/companies/{company_id}/products"
    request_hash = hashlib.sha256(json.dumps(
        payload.model_dump(mode="json"), sort_keys=True, separators=(",", ":")
    ).encode("utf-8")).hexdigest() if idempotency_key else None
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
    product = Product(
        id=payload.id or uuid.uuid4(),
        company_id=company_id, sku=payload.sku.strip().upper(), name=payload.name.strip(),
        barcode=payload.barcode, unit_price_minor=payload.unit_price_minor,
        cost_price_minor=payload.cost_price_minor,
    )
    db.add(product)
    if idempotency_key is not None:
        db.add(IdempotencyRecord(
            company_id=company_id, user_id=user.id, endpoint=endpoint,
            key=idempotency_key, request_hash=request_hash,
        ))
    try:
        db.flush()
        response = {
            "id": str(product.id), "company_id": str(product.company_id),
            "sku": product.sku, "name": product.name, "barcode": product.barcode,
            "unit_price_minor": product.unit_price_minor,
            "cost_price_minor": product.cost_price_minor, "is_active": product.is_active,
        }
        if idempotency_key is not None:
            record = db.scalar(select(IdempotencyRecord).where(
                IdempotencyRecord.company_id == company_id,
                IdempotencyRecord.user_id == user.id,
                IdempotencyRecord.endpoint == endpoint,
                IdempotencyRecord.key == idempotency_key,
            ))
            record.response_json = response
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
        raise HTTPException(status_code=409, detail="SKU already exists in this company") from None
    return response



@router.patch("/companies/{company_id}/products/{product_id}", response_model=ProductRead)
def update_product_active(
    company_id: uuid.UUID,
    product_id: uuid.UUID,
    payload: ProductActiveUpdate,
    idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    require_company_membership(company_id, user, db, {"owner", "admin", "manager"})
    endpoint = f"PATCH:/companies/{company_id}/products/{product_id}/active"
    request_hash = hashlib.sha256(json.dumps(
        payload.model_dump(mode="json"), sort_keys=True, separators=(",", ":")
    ).encode("utf-8")).hexdigest() if idempotency_key else None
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

    product = db.scalar(select(Product).where(
        Product.id == product_id,
        Product.company_id == company_id,
    ).with_for_update())
    if product is None:
        raise HTTPException(status_code=404, detail="Product not found")
    product.is_active = payload.is_active
    response = {
        "id": str(product.id), "company_id": str(product.company_id),
        "sku": product.sku, "name": product.name, "barcode": product.barcode,
        "unit_price_minor": product.unit_price_minor,
        "cost_price_minor": product.cost_price_minor, "is_active": product.is_active,
    }
    if idempotency_key is not None:
        db.add(IdempotencyRecord(
            company_id=company_id, user_id=user.id, endpoint=endpoint,
            key=idempotency_key, request_hash=request_hash, response_json=response,
        ))
    db.commit()
    return response
