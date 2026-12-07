from fastapi import APIRouter, Depends, HTTPException, status
from pydantic import BaseModel, Field
from sqlalchemy import select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from ..accounting_service import ensure_default_chart
from ..database import get_db
from ..dependencies import get_current_user
from ..models import Branch, Company, Membership, User, Warehouse
from ..schemas import LoginRequest, RegisterRequest, TokenResponse
from ..security import create_access_token, hash_password, verify_password
from ..session_models import UserTokenVersion

router = APIRouter(prefix="/auth", tags=["authentication"])


class PasswordChangeRequest(BaseModel):
    current_password: str = Field(min_length=1, max_length=128)
    new_password: str = Field(min_length=12, max_length=128)


@router.post("/register", response_model=TokenResponse, status_code=status.HTTP_201_CREATED)
def register(payload: RegisterRequest, db: Session = Depends(get_db)) -> TokenResponse:
    email = payload.email.lower()
    if db.scalar(select(User.id).where(User.email == email)) is not None:
        raise HTTPException(status_code=409, detail="Email is already registered")
    user = User(email=email, display_name=payload.display_name.strip(), password_hash=hash_password(payload.password))
    company = Company(
        name=payload.company_name.strip(),
        base_currency=payload.base_currency.upper(),
        organization_type=payload.organization_type,
        business_activity=payload.business_activity.strip(),
    )
    db.add_all([user, company])
    try:
        db.flush()
        ensure_default_chart(db, company.id)
        db.add(Membership(user_id=user.id, company_id=company.id, role="owner"))
        branch = Branch(company_id=company.id, name="Main branch", code="MAIN")
        db.add(branch)
        db.flush()
        db.add(Warehouse(company_id=company.id, branch_id=branch.id, name="Main warehouse", code="MAIN-WH"))
        db.commit()
    except IntegrityError:
        db.rollback()
        raise HTTPException(status_code=409, detail="Account setup conflicts with an existing record") from None
    token, expires_in = create_access_token(user.id)
    return TokenResponse(access_token=token, expires_in=expires_in)


@router.post("/token", response_model=TokenResponse)
def login(payload: LoginRequest, db: Session = Depends(get_db)) -> TokenResponse:
    user = db.scalar(select(User).where(User.email == payload.email.lower()))
    if user is None or not user.is_active or not verify_password(payload.password, user.password_hash):
        raise HTTPException(status_code=401, detail="Email or password is incorrect")
    version_state = db.get(UserTokenVersion, user.id)
    token_version = version_state.token_version if version_state is not None else 0
    token, expires_in = create_access_token(user.id, token_version)
    return TokenResponse(access_token=token, expires_in=expires_in)


@router.post("/revoke-sessions", status_code=status.HTTP_204_NO_CONTENT)
def revoke_sessions(
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> None:
    version_state = db.get(UserTokenVersion, user.id)
    if version_state is None:
        version_state = UserTokenVersion(user_id=user.id, token_version=1)
        db.add(version_state)
    else:
        version_state.token_version += 1
    db.commit()


@router.post("/password/change", response_model=TokenResponse)
def change_password(
    payload: PasswordChangeRequest,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> TokenResponse:
    if not verify_password(payload.current_password, user.password_hash):
        raise HTTPException(status_code=400, detail="Current password is incorrect")
    user.password_hash = hash_password(payload.new_password)
    version_state = db.get(UserTokenVersion, user.id)
    if version_state is None:
        version_state = UserTokenVersion(user_id=user.id, token_version=1)
        db.add(version_state)
    else:
        version_state.token_version += 1
    db.commit()
    token, expires_in = create_access_token(user.id, version_state.token_version)
    return TokenResponse(access_token=token, expires_in=expires_in)
