import uuid
from fastapi import APIRouter, Depends, HTTPException, Query, status
from pydantic import BaseModel, Field
from sqlalchemy import select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from ..database import get_db
from ..dependencies import get_current_user, require_company_membership
from ..models import Branch, RepairOrder, User
from ..schemas import RepairCreate, RepairRead

router = APIRouter(tags=["repairs"])


@router.get("/companies/{company_id}/repairs", response_model=list[RepairRead])
def list_repairs(
    company_id: uuid.UUID,
    limit: int = Query(default=100, ge=1, le=250),
    offset: int = Query(default=0, ge=0),
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    require_company_membership(company_id, user, db)
    statement = (
        select(RepairOrder)
        .where(RepairOrder.company_id == company_id)
        .order_by(RepairOrder.created_at.desc(), RepairOrder.id.desc())
        .offset(offset)
        .limit(limit)
    )
    return list(db.scalars(statement).all())


@router.post("/companies/{company_id}/repairs", response_model=RepairRead, status_code=status.HTTP_201_CREATED)
def create_repair(company_id: uuid.UUID, payload: RepairCreate, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    require_company_membership(company_id, user, db, {"owner", "admin", "manager", "technician"})
    branch = db.scalar(select(Branch).where(Branch.id == payload.intake_branch_id, Branch.company_id == company_id, Branch.is_active.is_(True)))
    if branch is None:
        raise HTTPException(status_code=404, detail="Branch not found")
    repair = RepairOrder(
        company_id=company_id, intake_branch_id=branch.id, ticket_number=payload.ticket_number.strip(),
        customer_name=payload.customer_name.strip(), customer_phone=payload.customer_phone,
        device_description=payload.device_description.strip(), reported_issue=payload.reported_issue.strip(),
        estimated_cost_minor=payload.estimated_cost_minor,
    )
    db.add(repair)
    try:
        db.commit()
        db.refresh(repair)
    except IntegrityError:
        db.rollback()
        raise HTTPException(status_code=409, detail="Repair ticket number already exists in this company") from None
    return repair



class RepairStatusUpdate(BaseModel):
    status: str = Field(pattern="^(diagnosing|awaiting_approval|approved|in_progress|ready|delivered|cancelled)$")


_REPAIR_TRANSITIONS = {
    "received": {"diagnosing", "cancelled"},
    "diagnosing": {"awaiting_approval", "approved", "cancelled"},
    "awaiting_approval": {"approved", "cancelled"},
    "approved": {"in_progress", "cancelled"},
    "in_progress": {"ready", "cancelled"},
    "ready": {"in_progress", "delivered"},
    "delivered": set(),
    "cancelled": set(),
}


@router.post("/companies/{company_id}/repairs/{repair_id}/status")
def update_repair_status(
    company_id: uuid.UUID,
    repair_id: uuid.UUID,
    payload: RepairStatusUpdate,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    require_company_membership(company_id, user, db, {"owner", "admin", "manager", "technician"})
    repair = db.scalar(select(RepairOrder).where(
        RepairOrder.id == repair_id, RepairOrder.company_id == company_id
    ).with_for_update())
    if repair is None:
        raise HTTPException(status_code=404, detail="Repair order not found")
    if payload.status not in _REPAIR_TRANSITIONS.get(repair.status, set()):
        raise HTTPException(status_code=409, detail=f"Invalid repair transition: {repair.status} -> {payload.status}")
    repair.status = payload.status
    db.commit()
    return {"id": str(repair.id), "ticket_number": repair.ticket_number, "status": repair.status}
