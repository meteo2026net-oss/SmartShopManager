import pytest

from app.config import Settings


_VALID_SECRET = "production-test-secret-with-many-distinct-characters-2026-xyz"
_VALID_DATABASE = "postgresql+psycopg://user:password@db.example.test/shop"


def production_settings(**overrides):
    values = {
        "app_env": "production",
        "database_url": _VALID_DATABASE,
        "jwt_secret_key": _VALID_SECRET,
    }
    values.update(overrides)
    return Settings(**values)


def test_production_settings_accept_postgresql_and_explicit_https_origins():
    settings = production_settings(
        cors_origins="https://admin.example.test,https://portal.example.test"
    )

    assert settings.allowed_origins == [
        "https://admin.example.test",
        "https://portal.example.test",
    ]


@pytest.mark.parametrize(
    "secret",
    [
        "short",
        "a" * 64,
        "development-only-" + "x" * 60,
        "REPLACE_WITH_" + "x" * 60,
    ],
)
def test_production_rejects_weak_or_placeholder_jwt_secrets(secret):
    with pytest.raises(ValueError, match="JWT secret"):
        production_settings(jwt_secret_key=secret)


def test_production_rejects_sqlite_database_url():
    with pytest.raises(ValueError, match="PostgreSQL"):
        production_settings(database_url="sqlite:///./app.db")


@pytest.mark.parametrize(
    "origins",
    [
        "*",
        "https://*.example.test",
        "http://admin.example.test",
        "https://admin.example.test/admin",
        "https://user:password@admin.example.test",
        "https://admin.example.test?debug=true",
    ],
)
def test_production_rejects_unsafe_cors_origins(origins):
    with pytest.raises(ValueError, match="CORS"):
        production_settings(cors_origins=origins)


def test_production_can_leave_cors_unconfigured_for_native_clients():
    settings = production_settings(cors_origins="")

    assert settings.allowed_origins == []
