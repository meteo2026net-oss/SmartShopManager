"""PostgreSQL-backed serialization for idempotent API writes."""

import hashlib

from sqlalchemy import text
from sqlalchemy.orm import Session


def lock_idempotency_scope(
    db: Session,
    company_id: object,
    user_id: object,
    endpoint: str,
    key: str,
) -> None:
    """Serialize requests sharing the same idempotency scope until commit.

    The lock is transaction-scoped and keyed by a stable SHA-256-derived
    64-bit value. SQLite unit tests intentionally skip the PostgreSQL lock;
    production configuration requires PostgreSQL.
    """
    if db.get_bind().dialect.name != "postgresql":
        return
    scope = "\0".join((str(company_id), str(user_id), endpoint, key))
    lock_id = int.from_bytes(
        hashlib.sha256(scope.encode("utf-8")).digest()[:8],
        byteorder="big",
        signed=True,
    )
    db.execute(
        text("SELECT pg_advisory_xact_lock(:lock_id)"),
        {"lock_id": lock_id},
    )
