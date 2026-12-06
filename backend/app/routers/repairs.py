import uuid
from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy import select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from ..database import get_db
from ..dependencies import get_current_user, require_company_membership
from ..models import Branch, RepairOrder, User
from ..schemas import RepairCreate, RepairRead

router = APIRouter(tags=["repairs"])


@router.get("/companies/{company_id}/repairs", response_model=list[RepairRead])
def list_repairs(company_id: uuid.UUID, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    require_company_membership(company_id, user, db)
    return list(db.scalars(select(RepairOrder).where(RepairOrder.company_id == company_id).order_by(RepairOrder.created_at.desc())).all())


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
