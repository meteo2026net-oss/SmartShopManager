import uuid
from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy import select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from ..database import get_db
from ..dependencies import get_current_user, require_company_membership
from ..models import Branch, Company, Membership, User
from ..schemas import BranchCreate, BranchRead, CompanyRead

router = APIRouter(tags=["companies and branches"])


@router.get("/companies", response_model=list[CompanyRead])
def list_companies(user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    statement = (
        select(Company)
        .join(Membership, Membership.company_id == Company.id)
        .where(
            Membership.user_id == user.id,
            Membership.is_active.is_(True),
            Company.is_active.is_(True),
        )
        .order_by(Company.name)
    )
    return list(db.scalars(statement).all())


@router.get("/companies/{company_id}/branches", response_model=list[BranchRead])
def list_branches(company_id: uuid.UUID, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    require_company_membership(company_id, user, db)
    statement = select(Branch).where(
        Branch.company_id == company_id,
        Branch.is_active.is_(True),
    ).order_by(Branch.name)
    return list(db.scalars(statement).all())


@router.post("/companies/{company_id}/branches", response_model=BranchRead, status_code=status.HTTP_201_CREATED)
def create_branch(company_id: uuid.UUID, payload: BranchCreate, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    require_company_membership(company_id, user, db, {"owner", "admin"})
    branch = Branch(company_id=company_id, name=payload.name.strip(), code=payload.code.upper(), address=payload.address)
    db.add(branch)
    try:
        db.commit()
        db.refresh(branch)
    except IntegrityError:
        db.rollback()
        raise HTTPException(status_code=409, detail="Branch code already exists in this company") from None
    return branch
