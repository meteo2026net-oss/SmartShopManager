from datetime import datetime, timedelta, timezone
from uuid import UUID

import jwt
from pwdlib import PasswordHash

from .config import get_settings

_password_hash = PasswordHash.recommended()


def hash_password(password: str) -> str:
    return _password_hash.hash(password)


def verify_password(password: str, encoded: str) -> bool:
    try:
        return _password_hash.verify(password, encoded)
    except Exception:
        return False


def create_access_token(user_id: UUID, token_version: int = 0) -> tuple[str, int]:
    settings = get_settings()
    expires_in = settings.access_token_minutes * 60
    now = datetime.now(timezone.utc)
    expires = now + timedelta(seconds=expires_in)
    token = jwt.encode(
        {
            "sub": str(user_id),
            "ver": token_version,
            "iat": now,
            "exp": expires,
        },
        settings.jwt_secret_key,
        algorithm=settings.jwt_algorithm,
    )
    return token, expires_in


def decode_access_token_with_version(token: str) -> tuple[UUID, int]:
    settings = get_settings()
    payload = jwt.decode(token, settings.jwt_secret_key, algorithms=[settings.jwt_algorithm])
    subject = payload.get("sub")
    if not subject:
        raise ValueError("Token subject is missing")
    version = payload.get("ver", 0)
    if not isinstance(version, int) or version < 0:
        raise ValueError("Token version is invalid")
    return UUID(subject), version


def decode_access_token(token: str) -> UUID:
    """Backward-compatible subject-only decoder for existing callers."""
    user_id, _ = decode_access_token_with_version(token)
    return user_id
