from fastapi import FastAPI, HTTPException
from sqlalchemy.exc import SQLAlchemyError
from fastapi.middleware.cors import CORSMiddleware

from .config import get_settings
from .routers import accounting, auth, catalog, commerce, finance, repairs, stock, stock_transfers, workspaces

settings = get_settings()
app = FastAPI(
    title=settings.app_name,
    version="0.1.0",
    description="Central multi-company API for SmartShopManager.",
    docs_url="/docs" if settings.app_env != "production" else None,
    redoc_url=None,
)
if settings.allowed_origins:
    app.add_middleware(
        CORSMiddleware,
        allow_origins=settings.allowed_origins,
        allow_credentials=True,
        allow_methods=["GET", "POST", "PATCH", "DELETE"],
        allow_headers=["Authorization", "Content-Type", "Idempotency-Key"],
    )
app.include_router(auth.router, prefix=settings.api_v1_prefix)
app.include_router(workspaces.router, prefix=settings.api_v1_prefix)
app.include_router(catalog.router, prefix=settings.api_v1_prefix)
app.include_router(stock.router, prefix=settings.api_v1_prefix)
app.include_router(stock_transfers.router, prefix=settings.api_v1_prefix)
app.include_router(commerce.router, prefix=settings.api_v1_prefix)
app.include_router(finance.router, prefix=settings.api_v1_prefix)
app.include_router(accounting.router, prefix=settings.api_v1_prefix)
app.include_router(repairs.router, prefix=settings.api_v1_prefix)


@app.get("/health/live", tags=["operations"])
def live_health():
    return {"status": "ok"}


@app.get("/health/ready", tags=["operations"])
def ready_health():
    from sqlalchemy import text
    from .database import engine
    try:
        with engine.connect() as connection:
            connection.execute(text("SELECT 1"))
    except SQLAlchemyError as exc:
        raise HTTPException(
            status_code=503,
            detail="database unavailable",
        ) from exc
    return {"status": "ready", "database": "reachable"}
