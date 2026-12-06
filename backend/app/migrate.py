from pathlib import Path

from sqlalchemy import text

from .database import engine


MIGRATIONS_DIR = Path(__file__).resolve().parents[1] / "migrations"


def migrate() -> None:
    if engine.dialect.name != "postgresql":
        raise RuntimeError("The deployment migration runner requires PostgreSQL")
    migration_files = sorted(MIGRATIONS_DIR.glob("[0-9][0-9][0-9][0-9]_*.sql"))
    with engine.begin() as connection:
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
