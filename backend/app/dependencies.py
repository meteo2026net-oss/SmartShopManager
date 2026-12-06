import jwt
from fastapi import Depends, Header, HTTPException, status
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from sqlalchemy import text
from sqlalchemy.orm import Session

from app.database import get_db
from app.models import Membership, User
from app.security import decode_access_token

bearer = HTTPBearer(auto_error=False)


def get_current_user(credentials: HTTPAuthorizationCredentials | None = Depends(bearer), db: Session = Depends(get_db)) -> User:
    if credentials is None:
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Authentication required")
    try:
        user_id = decode_access_token(credentials.credentials)
    except jwt.InvalidTokenError:
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Invalid or expired token") from None
    user = db.get(User, user_id)
    if user is None or not user.is_active:
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Inactive or unknown user")
    return user


def require_company_membership(company_id: str = Header(alias="X-Company-ID"), user: User = Depends(get_current_user), db: Session = Depends(get_db)) -> tuple[User, str, str]:
    membership = db.query(Membership).filter_by(company_id=company_id, user_id=user.id).first()
    if membership is None:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="No access to this company")
    # Transaction-local context is consumed by PostgreSQL RLS policies.
    if db.get_bind().dialect.name == "postgresql":
        db.execute(text("SELECT set_config('app.current_company_id', :company_id, true)"), {"company_id": company_id})
    return user, company_id, membership.role
