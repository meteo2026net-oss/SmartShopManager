from pathlib import Path

from sqlalchemy import text

from .database import engine


MIGRATIONS_DIR = Path(__file__).resolve().parents[1] / "migrations"
# Shared across all API containers for this application. The transaction-scoped
# lock serializes startup migrations without holding a session-level lock.
MIGRATION_LOCK_KEY = 731_945_203_114_009_821


def migrate() -> None:
    if engine.dialect.name != "postgresql":
        raise RuntimeError("The deployment migration runner requires PostgreSQL")
    migration_files = sorted(MIGRATIONS_DIR.glob("[0-9][0-9][0-9][0-9]_*.sql"))
    with engine.begin() as connection:
        # Multiple replicas may start together during a deployment. Acquire a
        # PostgreSQL transaction advisory lock before reading the migration
        # ledger so only one process can apply a given migration at a time.
        connection.execute(
            text("SELECT pg_advisory_xact_lock(:lock_key)"),
            {"lock_key": MIGRATION_LOCK_KEY},
        )
        connection.execute(text(
            "CREATE TABLE IF NOT EXISTS schema_migrations ("
            "version VARCHAR(80) PRIMARY KEY, applied_at TIMESTAMPTZ NOT NULL DEFAULT NOW())"
        ))
        for migration_file in migration_files:
            version = migration_file.stem
            already_applied = connection.execute(
                text("SELECT 1 FROM schema_migrations WHERE version = :version"),
                {"version": version},
            ).first()
            if already_applied:
                continue
            statements = [
                part.strip()
                for part in migration_file.read_text(encoding="utf-8").split(";")
                if part.strip()
            ]
            for statement in statements:
                connection.exec_driver_sql(statement)
            connection.execute(
                text("INSERT INTO schema_migrations(version) VALUES (:version)"),
                {"version": version},
            )


if __name__ == "__main__":
    migrate()
