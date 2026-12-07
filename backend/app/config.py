from functools import lru_cache
from urllib.parse import urlsplit

from pydantic import model_validator
from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    app_name: str = "SmartShopManager API"
    app_env: str = "development"
    api_v1_prefix: str = "/api/v1"
    database_url: str = "sqlite:///./smartshop_dev.db"
    jwt_secret_key: str = "development-only-change-this-secret-before-deploying"
    jwt_algorithm: str = "HS256"
    access_token_minutes: int = 30
    cors_origins: str = ""

    model_config = SettingsConfigDict(env_file=".env", extra="ignore")

    @model_validator(mode="after")
    def validate_production_secrets(self):
        if self.app_env.lower() == "production":
            if (
                len(self.jwt_secret_key) < 48
                or self.jwt_secret_key.startswith("development-only")
                or "REPLACE_WITH" in self.jwt_secret_key
                or "CHANGE_ME" in self.jwt_secret_key
                or len(set(self.jwt_secret_key)) < 8
            ):
                raise ValueError("Production requires a unique random JWT secret of at least 48 characters")
            if not self.database_url.startswith("postgresql+psycopg://"):
                raise ValueError("Production DATABASE_URL must use PostgreSQL with psycopg")
            for origin in self.allowed_origins:
                parsed = urlsplit(origin)
                if (
                    origin == "*"
                    or "*" in parsed.netloc
                    or parsed.scheme != "https"
                    or not parsed.netloc
                    or parsed.path not in ("", "/")
                    or parsed.query
                    or parsed.fragment
                    or parsed.username
                    or parsed.password
                ):
                    raise ValueError(
                        "Production CORS origins must be explicit HTTPS origins without paths or credentials"
                    )
        return self

    @property
    def allowed_origins(self) -> list[str]:
        return [origin.strip() for origin in self.cors_origins.split(",") if origin.strip()]


@lru_cache
def get_settings() -> Settings:
    return Settings()
