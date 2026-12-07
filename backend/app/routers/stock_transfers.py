import hashlib
import json
import uuid
from datetime import datetime, timezone

from fastapi import APIRouter, Depends, Header, HTTPException, status
from pydantic import BaseModel, Field
from sqlalchemy import func, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from ..commerce_models import IdempotencyRecord
from ..database import get_db
from ..idempotency import lock_idempotency_scope
from ..dependencies import get_current_user, require_company_membership
from ..models import (
    Branch, Product, StockMovement, StockTransferEventRecord,
    StockTransferLineRecord, StockTransferRecord, User, Warehouse,
)

router = APIRouter(tags=["stock-transfers"])


class TransferLineInput(BaseModel):
    product_id: uuid.UUID
    quantity: int = Field(gt=0, le=1_000_000)


class TransferCreateInput(BaseModel):
    id: uuid.UUID
    source_branch_id: uuid.UUID
    destination_branch_id: uuid.UUID
    source_warehouse_id: uuid.UUID
    destination_warehouse_id: uuid.UUID
    lines: list[TransferLineInput] = Field(min_length=1, max_length=500)
    notes: str | None = Field(default=None, max_length=2000)


class TransferStatusInput(BaseModel):
    status: str
    note: str | None = Field(default=None, max_length=1000)


class TransferReceiveInput(BaseModel):
    lines: list[TransferLineInput] = Field(min_length=1, max_length=500)
    note: str | None = Field(default=None, max_length=1000)


def _hash(payload: BaseModel) -> str:
    body = json.dumps(payload.model_dump(mode="json"), sort_keys=True, separators=(",", ":"))
    return hashlib.sha256(body.encode("utf-8")).hexdigest()


def _replay(db: Session, company_id: uuid.UUID, user_id: uuid.UUID,
            endpoint: str, key: str, digest: str):
    record = db.scalar(select(IdempotencyRecord).where(
        IdempotencyRecord.company_id == company_id,
        IdempotencyRecord.user_id == user_id,
        IdempotencyRecord.endpoint == endpoint,
        IdempotencyRecord.key == key,
    ))
    if record is None:
        return None
    if record.request_hash != digest:
        raise HTTPException(status_code=409, detail="Idempotency key was used with a different request")
    if record.response_json is None:
        raise HTTPException(status_code=409, detail="The identical request is still being processed")
    return record.response_json


def _validate_key(key: str | None) -> str:
    if key is None or not key.strip() or len(key.strip()) > 128:
        raise HTTPException(status_code=422, detail="A valid Idempotency-Key header is required")
    return key.strip()


def _save_key(db: Session, company_id: uuid.UUID, user: User,
              endpoint: str, key: str, payload: BaseModel, response: dict):
    db.add(IdempotencyRecord(
        company_id=company_id, user_id=user.id, endpoint=endpoint, key=key,
        request_hash=_hash(payload), response_json=response,
    ))


def _event(db: Session, transfer_id: uuid.UUID, user_id: uuid.UUID,
           previous: str | None, next_status: str, note: str | None):
    db.add(StockTransferEventRecord(
        transfer_id=transfer_id, previous_status=previous, next_status=next_status,
        note=note, created_by=user_id,
    ))


def _transfer_payload(db: Session, transfer: StockTransferRecord):
    lines = db.scalars(select(StockTransferLineRecord).where(
        StockTransferLineRecord.transfer_id == transfer.id
    ).order_by(StockTransferLineRecord.product_id)).all()
    events = db.scalars(select(StockTransferEventRecord).where(
        StockTransferEventRecord.transfer_id == transfer.id
    ).order_by(StockTransferEventRecord.created_at, StockTransferEventRecord.id)).all()
    return {
        "id": str(transfer.id),
        "source_branch_id": str(transfer.source_branch_id),
        "destination_branch_id": str(transfer.destination_branch_id),
        "source_warehouse_id": str(transfer.source_warehouse_id),
        "destination_warehouse_id": str(transfer.destination_warehouse_id),
        "status": transfer.status,
        "notes": transfer.notes,
        "created_at": transfer.created_at.isoformat(),
        "lines": [{
            "id": str(line.id), "product_id": str(line.product_id),
            "quantity_sent": line.quantity_sent, "quantity_received": line.quantity_received,
        } for line in lines],
        "events": [{
            "id": str(event.id), "previous_status": event.previous_status,
            "next_status": event.next_status, "note": event.note,
            "created_by": str(event.created_by), "created_at": event.created_at.isoformat(),
        } for event in events],
    }


@router.post("/companies/{company_id}/stock/transfers/lifecycle", status_code=status.HTTP_201_CREATED)
def create_stock_transfer(
    company_id: uuid.UUID,
    payload: TransferCreateInput,
    idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    require_company_membership(company_id, user, db, {"owner", "admin", "manager", "stock_clerk"})
    key = _validate_key(idempotency_key)
    endpoint = f"POST:/companies/{company_id}/stock/transfers/lifecycle"
    lock_idempotency_scope(db, company_id, user.id, endpoint, key)
    digest = _hash(payload)
    replay = _replay(db, company_id, user.id, endpoint, key, digest)
    if replay is not None:
        return replay
    if payload.source_branch_id == payload.destination_branch_id:
        raise HTTPException(status_code=422, detail="A lifecycle transfer must cross branches")
    source_branch = db.scalar(select(Branch).where(
        Branch.id == payload.source_branch_id, Branch.company_id == company_id, Branch.is_active.is_(True)
    ))
    destination_branch = db.scalar(select(Branch).where(
        Branch.id == payload.destination_branch_id, Branch.company_id == company_id, Branch.is_active.is_(True)
    ))
    source = db.scalar(select(Warehouse).where(
        Warehouse.id == payload.source_warehouse_id, Warehouse.company_id == company_id,
        Warehouse.branch_id == payload.source_branch_id,
    ))
    destination = db.scalar(select(Warehouse).where(
        Warehouse.id == payload.destination_warehouse_id, Warehouse.company_id == company_id,
        Warehouse.branch_id == payload.destination_branch_id,
    ))
    if source_branch is None or destination_branch is None or source is None or destination is None:
        raise HTTPException(status_code=404, detail="Both active branches and their warehouses must belong to this company")
    quantities: dict[uuid.UUID, int] = {}
    for line in payload.lines:
        quantities[line.product_id] = quantities.get(line.product_id, 0) + line.quantity
    products = db.scalars(select(Product).where(
        Product.company_id == company_id, Product.is_active.is_(True), Product.id.in_(list(quantities))
    ).with_for_update()).all()
    if len(products) != len(quantities):
        raise HTTPException(status_code=404, detail="One or more transfer products were not found in this company")
    transfer = StockTransferRecord(
        id=payload.id, company_id=company_id,
        source_branch_id=payload.source_branch_id,
        destination_branch_id=payload.destination_branch_id,
        source_warehouse_id=payload.source_warehouse_id,
        destination_warehouse_id=payload.destination_warehouse_id,
        status="pending_approval", notes=payload.notes, created_by=user.id,
    )
    db.add(transfer)
    for product_id, quantity in quantities.items():
        db.add(StockTransferLineRecord(
            id=uuid.uuid4(), transfer_id=payload.id,
            product_id=product_id, quantity_sent=quantity, quantity_received=0,
        ))
    _event(db, payload.id, user.id, None, "pending_approval", "Transfer submitted for approval")
    response = {"id": str(payload.id), "status": "pending_approval"}
    _save_key(db, company_id, user, endpoint, key, payload, response)
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        replay = _replay(db, company_id, user.id, endpoint, key, digest)
        if replay is not None:
            return replay
        raise HTTPException(status_code=409, detail="Transfer identifier or product lines already exist") from None
    return response


@router.get("/companies/{company_id}/stock/transfers/lifecycle")
def list_stock_transfers(
    company_id: uuid.UUID,
    transfer_status: str | None = None,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    require_company_membership(company_id, user, db)
    statement = select(StockTransferRecord).where(StockTransferRecord.company_id == company_id)
    if transfer_status:
        statement = statement.where(StockTransferRecord.status == transfer_status)
    transfers = db.scalars(statement.order_by(StockTransferRecord.created_at.desc()).limit(250)).all()
    return [_transfer_payload(db, transfer) for transfer in transfers]


@router.get("/companies/{company_id}/stock/transfers/lifecycle/{transfer_id}")
def get_stock_transfer(
    company_id: uuid.UUID, transfer_id: uuid.UUID,
    user: User = Depends(get_current_user), db: Session = Depends(get_db),
):
    require_company_membership(company_id, user, db)
    transfer = db.scalar(select(StockTransferRecord).where(
        StockTransferRecord.id == transfer_id, StockTransferRecord.company_id == company_id
    ))
    if transfer is None:
        raise HTTPException(status_code=404, detail="Transfer not found")
    return _transfer_payload(db, transfer)


@router.post("/companies/{company_id}/stock/transfers/lifecycle/{transfer_id}/status")
def change_stock_transfer_status(
    company_id: uuid.UUID, transfer_id: uuid.UUID, payload: TransferStatusInput,
    idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
    user: User = Depends(get_current_user), db: Session = Depends(get_db),
):
    allowed_roles = {"owner", "admin", "manager"} if payload.status in {"approved", "cancelled"} else {"owner", "admin", "manager", "stock_clerk"}
    require_company_membership(company_id, user, db, allowed_roles)
    key = _validate_key(idempotency_key)
    endpoint = f"POST:/companies/{company_id}/stock/transfers/lifecycle/{transfer_id}/status"
    lock_idempotency_scope(db, company_id, user.id, endpoint, key)
    digest = _hash(payload)
    replay = _replay(db, company_id, user.id, endpoint, key, digest)
    if replay is not None:
        return replay
    transfer = db.scalar(select(StockTransferRecord).where(
        StockTransferRecord.id == transfer_id, StockTransferRecord.company_id == company_id
    ).with_for_update())
    if transfer is None:
        raise HTTPException(status_code=404, detail="Transfer not found")
    current, target = transfer.status, payload.status
    allowed = (
        current == "pending_approval" and target in {"draft", "approved", "cancelled"}
    ) or (
        current == "draft" and target in {"pending_approval", "cancelled"}
    ) or (
        current == "approved" and target in {"dispatched", "cancelled"}
    )
    if not allowed:
        raise HTTPException(status_code=409, detail=f"Invalid transfer transition: {current} -> {target}")
    now = datetime.now(timezone.utc)
    if target == "dispatched":
        lines = db.scalars(select(StockTransferLineRecord).where(
            StockTransferLineRecord.transfer_id == transfer.id
        ).order_by(StockTransferLineRecord.product_id)).all()
        for line in lines:
            product = db.scalar(select(Product).where(
                Product.id == line.product_id, Product.company_id == company_id
            ).with_for_update())
            balance = db.scalar(select(func.coalesce(func.sum(StockMovement.quantity_delta), 0)).where(
                StockMovement.company_id == company_id,
                StockMovement.warehouse_id == transfer.source_warehouse_id,
                StockMovement.product_id == line.product_id,
            )) or 0
            if int(balance) < line.quantity_sent:
                raise HTTPException(status_code=409, detail="Insufficient stock to dispatch every transfer line")
            db.add(StockMovement(
                company_id=company_id, branch_id=transfer.source_branch_id,
                warehouse_id=transfer.source_warehouse_id, product_id=product.id,
                quantity_delta=-line.quantity_sent, movement_type="transfer_out",
                reference_id=str(transfer.id), created_by=user.id,
            ))
        transfer.dispatched_at = now
    if target == "approved":
        transfer.approved_at = now
    transfer.status = target
    _event(db, transfer.id, user.id, current, target, payload.note)
    response = {"id": str(transfer.id), "status": target}
    _save_key(db, company_id, user, endpoint, key, payload, response)
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        replay = _replay(db, company_id, user.id, endpoint, key, digest)
        if replay is not None:
            return replay
        raise HTTPException(status_code=409, detail="Transfer status update conflicted with another operation") from None
    return response


@router.post("/companies/{company_id}/stock/transfers/lifecycle/{transfer_id}/receive")
def receive_stock_transfer(
    company_id: uuid.UUID, transfer_id: uuid.UUID, payload: TransferReceiveInput,
    idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
    user: User = Depends(get_current_user), db: Session = Depends(get_db),
):
    require_company_membership(company_id, user, db, {"owner", "admin", "manager", "stock_clerk"})
    key = _validate_key(idempotency_key)
    endpoint = f"POST:/companies/{company_id}/stock/transfers/lifecycle/{transfer_id}/receive"
    lock_idempotency_scope(db, company_id, user.id, endpoint, key)
    digest = _hash(payload)
    replay = _replay(db, company_id, user.id, endpoint, key, digest)
    if replay is not None:
        return replay
    transfer = db.scalar(select(StockTransferRecord).where(
        StockTransferRecord.id == transfer_id, StockTransferRecord.company_id == company_id
    ).with_for_update())
    if transfer is None:
        raise HTTPException(status_code=404, detail="Transfer not found")
    if transfer.status not in {"dispatched", "partially_received"}:
        raise HTTPException(status_code=409, detail="Only dispatched transfers can be received")
    requested: dict[uuid.UUID, int] = {}
    for line in payload.lines:
        requested[line.product_id] = requested.get(line.product_id, 0) + line.quantity
    lines = db.scalars(select(StockTransferLineRecord).where(
        StockTransferLineRecord.transfer_id == transfer.id
    ).with_for_update()).all()
    by_product = {line.product_id: line for line in lines}
    if any(product_id not in by_product for product_id in requested):
        raise HTTPException(status_code=422, detail="Received product is not part of this transfer")
    for product_id, quantity in requested.items():
        line = by_product[product_id]
        if line.quantity_received + quantity > line.quantity_sent:
            raise HTTPException(status_code=409, detail="Received quantity exceeds dispatched quantity")
    for product_id, quantity in requested.items():
        line = by_product[product_id]
        line.quantity_received += quantity
        db.add(StockMovement(
            company_id=company_id, branch_id=transfer.destination_branch_id,
            warehouse_id=transfer.destination_warehouse_id, product_id=product_id,
            quantity_delta=quantity, movement_type="transfer_in",
            reference_id=str(transfer.id), created_by=user.id,
        ))
    all_received = all(line.quantity_received == line.quantity_sent for line in lines)
    any_received = any(line.quantity_received > 0 for line in lines)
    previous = transfer.status
    transfer.status = "received" if all_received else ("partially_received" if any_received else previous)
    if transfer.status == "received":
        transfer.completed_at = datetime.now(timezone.utc)
    if transfer.status != previous:
        _event(db, transfer.id, user.id, previous, transfer.status, payload.note)
    response = {"id": str(transfer.id), "status": transfer.status}
    _save_key(db, company_id, user, endpoint, key, payload, response)
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        replay = _replay(db, company_id, user.id, endpoint, key, digest)
        if replay is not None:
            return replay
        raise HTTPException(status_code=409, detail="Transfer receipt conflicted with another operation") from None
    return response
