import uuid
from pydantic import BaseModel, EmailStr, Field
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


class MemberCreate(BaseModel):
    email: EmailStr
    role: str = Field(pattern="^(admin|manager|sales_manager|cashier|stock_clerk|technician|accountant|viewer)$")


class MemberRoleUpdate(BaseModel):
    role: str = Field(pattern="^(admin|manager|sales_manager|cashier|stock_clerk|technician|accountant|viewer)$")


class MemberActiveUpdate(BaseModel):
    is_active: bool


@router.get("/companies/{company_id}/members")
def list_company_members(company_id: uuid.UUID, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    require_company_membership(company_id, user, db, {"owner", "admin", "manager"})
    rows = db.execute(
        select(Membership, User)
        .join(User, User.id == Membership.user_id)
        .where(Membership.company_id == company_id)
        .order_by(User.display_name)
    ).all()
    return [{
        "membership_id": str(membership.id),
        "user_id": str(member.id),
        "email": member.email,
        "display_name": member.display_name,
        "role": membership.role,
        "is_active": membership.is_active,
    } for membership, member in rows]


@router.post("/companies/{company_id}/members", status_code=status.HTTP_201_CREATED)
def add_company_member(company_id: uuid.UUID, payload: MemberCreate,
                       user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    caller = require_company_membership(company_id, user, db, {"owner", "admin"})
    if payload.role == "admin" and caller.role != "owner":
        raise HTTPException(status_code=403, detail="Only the company owner can appoint an administrator")
    member = db.scalar(select(User).where(User.email == str(payload.email).lower(), User.is_active.is_(True)))
    if member is None:
        raise HTTPException(status_code=404, detail="Create the user's account before adding them to this company")
    existing = db.scalar(select(Membership).where(
        Membership.company_id == company_id, Membership.user_id == member.id
    ))
    if existing is not None:
        if existing.is_active:
            raise HTTPException(status_code=409, detail="User is already an active company member")
        existing.is_active = True
        existing.role = payload.role
        membership = existing
    else:
        membership = Membership(company_id=company_id, user_id=member.id, role=payload.role)
        db.add(membership)
    db.commit()
    db.refresh(membership)
    return {"membership_id": str(membership.id), "user_id": str(member.id),
            "email": member.email, "role": membership.role, "is_active": membership.is_active}


@router.patch("/companies/{company_id}/members/{membership_id}/role")
def update_company_member_role(company_id: uuid.UUID, membership_id: uuid.UUID, payload: MemberRoleUpdate,
                               user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    caller = require_company_membership(company_id, user, db, {"owner", "admin"})
    if payload.role == "admin" and caller.role != "owner":
        raise HTTPException(status_code=403, detail="Only the company owner can appoint an administrator")
    membership = db.scalar(select(Membership).where(
        Membership.id == membership_id, Membership.company_id == company_id
    ).with_for_update())
    if membership is None or not membership.is_active:
        raise HTTPException(status_code=404, detail="Active company membership not found")
    if membership.role == "owner":
        raise HTTPException(status_code=409, detail="The owner role cannot be changed through this endpoint")
    membership.role = payload.role
    db.commit()
    return {"membership_id": str(membership.id), "role": membership.role}


@router.patch("/companies/{company_id}/members/{membership_id}/active")
def update_company_member_active(
    company_id: uuid.UUID,
    membership_id: uuid.UUID,
    payload: MemberActiveUpdate,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    caller = require_company_membership(company_id, user, db, {"owner", "admin"})
    membership = db.scalar(
        select(Membership)
        .where(Membership.id == membership_id, Membership.company_id == company_id)
        .with_for_update()
    )
    if membership is None:
        raise HTTPException(status_code=404, detail="Company membership not found")
    if membership.role == "owner":
        raise HTTPException(status_code=409, detail="The company owner cannot be deactivated")
    if membership.user_id == user.id:
        raise HTTPException(status_code=409, detail="You cannot deactivate your own company membership")
    if membership.role == "admin" and caller.role != "owner":
        raise HTTPException(status_code=403, detail="Only the owner can change an administrator's access")
    membership.is_active = payload.is_active
    db.commit()
    db.refresh(membership)
    return {
        "membership_id": str(membership.id),
        "user_id": str(membership.user_id),
        "is_active": membership.is_active,
    }
