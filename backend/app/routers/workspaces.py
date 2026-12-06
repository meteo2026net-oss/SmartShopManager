import uuid
from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy import select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from ..database import get_db
from ..dependencies import get_current_user, require_company_membership
from ..models import Branch, Company, User
from ..schemas import BranchCreate, BranchRead, CompanyRead

router = APIRouter(tags=["companies and branches"])


@router.get("/companies", response_model=list[CompanyRead])
def list_companies(user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    rows = db.scalars(
        select(Company).join(Company.memberships).where(
            Company.memberships.any(user_id=user.id, is_active=True),
            Company.is_active.is_(True),
        ).order_by(Company.name)
    ).all()
    return list(rows)


@router.get("/companies/{company_id}/branches", response_model=list[BranchRead])
def list_branches(company_id: uuid.UUID, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    require_company_membership(company_id, user, db)
    return list(db.scalars(select(Branch).where(Branch.company_id == company_id, Branch.is_active.is_(True)).order_by(Branch.name)).all())


@router.post("/companies/{company_id}/branches", response_model=BranchRead, status_code=status.HTTP_201_CREATED)
def create_branch(company_id: uuid.UUID, payload: BranchCreate, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    membership = require_company_membership(company_id, user, db, {"owner", "admin"})
    del membership
    branch = Branch(company_id=company_id, name=payload.name.strip(), code=payload.code.upper(), address=payload.address)
    db.add(branch)
    try:
        db.commit()
        db.refresh(branch)
    except IntegrityError:
        db.rollback()
        raise HTTPException(status_code=409, detail="Branch code already exists in this company") from None
    return branch
