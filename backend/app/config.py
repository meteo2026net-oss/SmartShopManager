from pydantic import model_validator
from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    app_env: str = "development"
    api_v1_prefix: str = "/api/v1"
    database_url: str = "postgresql+psycopg://shop:shop@localhost:5432/smartshop"
    jwt_secret_key: str = "development-only-change-this-secret-before-deploy"
    jwt_access_token_minutes: int = 30
    cors_origins: str = "http://localhost:3000,http://localhost:8080"

    model_config = SettingsConfigDict(env_file=".env", extra="ignore")

    @model_validator(mode="after")
    def validate_production_security(self):
        if self.app_env == "production":
            if len(self.jwt_secret_key) < 48 or self.jwt_secret_key.startswith("development-"):
                raise ValueError("Production requires a strong JWT_SECRET_KEY of at least 48 characters")
            if any(not origin.startswith("https://") for origin in self.allowed_origins):
                raise ValueError("Production CORS origins must use HTTPS")
        return self

    @property
    def allowed_origins(self) -> list[str]:
        return [origin.strip() for origin in self.cors_origins.split(",") if origin.strip()]


settings = Settings()
