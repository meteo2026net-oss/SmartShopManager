from contextlib import contextmanager
from types import SimpleNamespace

import app.migrate as migration_runner


class _Result:
    def first(self):
        return None


class _Connection:
    def __init__(self):
        self.events = []

    def execute(self, statement, parameters=None):
        self.events.append(("execute", str(statement), parameters))
        return _Result()

    def exec_driver_sql(self, statement):
        self.events.append(("sql", statement, None))


class _Engine:
    dialect = SimpleNamespace(name="postgresql")

    def __init__(self, connection):
        self.connection = connection

    @contextmanager
    def begin(self):
        yield self.connection


def test_migrations_acquire_transaction_lock_before_reading_ledger(
    monkeypatch, tmp_path
):
    (tmp_path / "0001_test_migration.sql").write_text(
        "CREATE TABLE migration_lock_test (id INTEGER);",
        encoding="utf-8",
    )
    connection = _Connection()
    monkeypatch.setattr(migration_runner, "engine", _Engine(connection))
    monkeypatch.setattr(migration_runner, "MIGRATIONS_DIR", tmp_path)

    migration_runner.migrate()

    assert connection.events[0][0] == "execute"
    assert "pg_advisory_xact_lock" in connection.events[0][1]
    assert connection.events[0][2] == {
        "lock_key": migration_runner.MIGRATION_LOCK_KEY
    }
    assert "CREATE TABLE IF NOT EXISTS schema_migrations" in connection.events[1][1]
    assert ("sql", "CREATE TABLE migration_lock_test (id INTEGER)", None) in connection.events
