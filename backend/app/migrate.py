from pathlib import Path

from sqlalchemy import text

from .database import engine


MIGRATION_VERSION = "0001_initial"
MIGRATION_FILE = Path(__file__).resolve().parents[1] / "migrations" / f"{MIGRATION_VERSION}.sql"


def migrate() -> None:
    if engine.dialect.name != "postgresql":
        raise RuntimeError("The deployment migration runner requires PostgreSQL")
    statements = [part.strip() for part in MIGRATION_FILE.read_text(encoding="utf-8").split(";") if part.strip()]
    with engine.begin() as connection:
        connection.execute(text(
            "CREATE TABLE IF NOT EXISTS schema_migrations ("
            "version VARCHAR(80) PRIMARY KEY, applied_at TIMESTAMPTZ NOT NULL DEFAULT NOW())"
        ))
        already_applied = connection.execute(
            text("SELECT 1 FROM schema_migrations WHERE version = :version"),
            {"version": MIGRATION_VERSION},
        ).first()
        if already_applied:
            return
        for statement in statements:
            connection.exec_driver_sql(statement)
        connection.execute(
            text("INSERT INTO schema_migrations(version) VALUES (:version)"),
            {"version": MIGRATION_VERSION},
        )


if __name__ == "__main__":
    migrate()
