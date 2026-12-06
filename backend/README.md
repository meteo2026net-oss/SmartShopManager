# SmartShopManager API

This is the first central API foundation for the Flutter client.

## Included endpoints

- `GET /health/live` — process liveness.
- `GET /health/ready` — database connectivity check.
- `POST /api/v1/auth/register` and `POST /api/v1/auth/token` — account creation and login.
- `GET /api/v1/companies` — companies the signed-in user belongs to.
- `GET/POST /api/v1/companies/{company_id}/branches` — branch listing and owner/admin branch creation.
- `GET/POST /api/v1/companies/{company_id}/members` — list members and add an existing account with a company role.
- `PATCH /api/v1/companies/{company_id}/members/{membership_id}/role` — guarded role changes; only the owner may appoint an administrator.
- `GET/POST /api/v1/companies/{company_id}/products` — company-scoped product catalog.
- `GET /api/v1/companies/{company_id}/stock` and `POST .../stock/receipts` — stock balances and receipts.
- `GET/POST /api/v1/companies/{company_id}/repairs` — repair intake and queue.
- `POST /api/v1/companies/{company_id}/repairs/{repair_id}/status` — guarded repair status transitions.
- `GET/POST /api/v1/companies/{company_id}/sales` — sales invoice listing and creation with stock deduction.
- `POST /api/v1/companies/{company_id}/sales/{invoice_id}/payments` — partial/final invoice payments with overpayment guard.
- `GET/POST /api/v1/companies/{company_id}/purchases` — purchase order listing and creation.
- `POST /api/v1/companies/{company_id}/purchases/{order_id}/receipts` — partial/full receiving with inventory movements.
- `GET/POST /api/v1/companies/{company_id}/expenses` — company-scoped operating expenses.
- `GET/POST /api/v1/companies/{company_id}/cash/accounts` — branch cash/bank accounts and computed balances.
- `GET/POST /api/v1/companies/{company_id}/cash/transactions` — cash receipts/payments with currency and overdraft checks.
- `GET/POST /api/v1/companies/{company_id}/accounting/accounts` — company chart of accounts.
- `GET/POST /api/v1/companies/{company_id}/accounting/journal` — immutable posted double-entry journals; debit and credit totals must match.
- `GET /api/v1/companies/{company_id}/accounting/trial-balance` — account totals and debit/credit balance check.
- `POST /api/v1/companies/{company_id}/accounting/journal/{entry_id}/reverse` — creates one immutable reversing entry; an original entry can be reversed only once.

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

The container applies all unapplied, ordered SQL migrations before starting the API. Migration versions are recorded in `schema_migrations`. PostgreSQL is not published to the host; only the API port is published, bound to loopback for a reverse proxy. The API retains outbound connectivity for future provider integrations.

## Security boundaries

- Passwords are hashed with Argon2.
- Access tokens are short-lived JWTs.
- Every company-scoped route verifies active membership before reading or writing.
- Branch, warehouse and product references are checked against the same company.
- Production mode rejects the development JWT secret and non-PostgreSQL database URLs.
- Never put database passwords, JWT secrets, or provider credentials in Git or the Flutter bundle.

## Current limitations

This is an initial backend foundation, not a production release. Refresh-token rotation, password reset/email verification, rate limiting, audit trails, idempotency keys, refresh-token rotation, password reset/email verification, rate limiting, audit trails, idempotency keys, cash reconciliation, Google Drive OAuth and migration rollback are still pending. The ledger supports manually posted balanced entries and a trial balance; automated postings from sales, purchases, cash movements and expenses, period close and formal reconciliation remain outstanding. Review and run all tests before deployment.
