from types import SimpleNamespace

from app.idempotency import lock_idempotency_scope


class _PostgresSession:
    def __init__(self):
        self.statement = None
        self.parameters = None

    def get_bind(self):
        return SimpleNamespace(dialect=SimpleNamespace(name="postgresql"))

    def execute(self, statement, parameters):
        self.statement = str(statement)
        self.parameters = parameters


class _SqliteSession:
    def __init__(self):
        self.executed = False

    def get_bind(self):
        return SimpleNamespace(dialect=SimpleNamespace(name="sqlite"))

    def execute(self, *_args, **_kwargs):
        self.executed = True


def test_postgres_idempotency_lock_is_stable_and_scoped():
    first = _PostgresSession()
    second = _PostgresSession()
    different_user = _PostgresSession()

    lock_idempotency_scope(first, "company-1", "user-1", "POST:/sales", "retry-1")
    lock_idempotency_scope(second, "company-1", "user-1", "POST:/sales", "retry-1")
    lock_idempotency_scope(different_user, "company-1", "user-2", "POST:/sales", "retry-1")

    assert "pg_advisory_xact_lock" in first.statement
    assert first.parameters == second.parameters
    assert first.parameters != different_user.parameters


def test_sqlite_unit_tests_skip_postgres_advisory_lock():
    session = _SqliteSession()

    lock_idempotency_scope(session, "company-1", "user-1", "POST:/sales", "retry-1")

    assert session.executed is False
