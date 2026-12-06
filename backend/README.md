# SmartShopManager API

This is the first central API foundation for the Flutter client.

## Included endpoints

- `GET /health/live` — process liveness.
- `GET /health/ready` — database connectivity check.
- `POST /api/v1/auth/register` and `POST /api/v1/auth/token` — account creation and login.
- `GET /api/v1/companies` — companies the signed-in user belongs to.
- `GET/POST /api/v1/companies/{company_id}/branches` — branch listing and owner/admin branch creation.
- `GET/POST /api/v1/companies/{company_id}/products` — company-scoped product catalog.
- `GET /api/v1/companies/{company_id}/stock` and `POST .../stock/receipts` — stock balances and receipts.
- `GET/POST /api/v1/companies/{company_id}/repairs` — repair intake and queue.

## Local development

```bash
python -m venv .venv
# activate the environment, then:
pip install -r requirements.txt
uvicorn app.main:app --reload
```

The development default uses SQLite for quick API smoke tests. Production Compose uses PostgreSQL.

## PostgreSQL deployment

Copy `.env.example` to `.env`, generate a unique URL-safe database password and a separate random JWT secret (at least 48 characters), then run from this directory:

```bash
docker compose up --build -d
```

The container applies versioned SQL migrations before starting the API. PostgreSQL is not published to the host; only the API port is published, bound to loopback for a reverse proxy. The API retains outbound connectivity for future provider integrations.

## Security boundaries

- Passwords are hashed with Argon2.
- Access tokens are short-lived JWTs.
- Every company-scoped route verifies active membership before reading or writing.
- Branch, warehouse and product references are checked against the same company.
- Production mode rejects the development JWT secret and non-PostgreSQL database URLs.
- Never put database passwords, JWT secrets, or provider credentials in Git or the Flutter bundle.

## Current limitations

This is an initial backend foundation, not a production release. Refresh-token rotation, password reset/email verification, rate limiting, audit trails, idempotency keys, full accounting/sales/purchase workflows, Google Drive OAuth and migration rollback are still pending. Review and run all tests before deployment.
