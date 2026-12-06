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
- Stock adjustment and warehouse transfer lifecycle routes, including approval, dispatch, partial/full receipt, cancellation and event history.
- Cash account and transaction routes with idempotency protection; automatic balanced postings exist for selected sales, payment, purchase receipt and expense flows.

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

The container applies all unapplied, ordered SQL migrations before starting the API. Migration versions are recorded in `schema_migrations`. The current ordered migration set is maintained in the repository and verified by the PostgreSQL CI job. PostgreSQL is not published to the host; only the API port is published, bound to loopback for a reverse proxy. The API retains outbound connectivity for future provider integrations.

## Security boundaries

- Passwords are hashed with Argon2.
- Access tokens are short-lived JWTs.
- Every company-scoped route verifies active membership before reading or writing.
- Branch, warehouse and product references are checked against the same company.
- Production mode rejects the development JWT secret and non-PostgreSQL database URLs.
- Never put database passwords, JWT secrets, or provider credentials in Git or the Flutter bundle.

## Current limitations

This is an advanced development build, not a production release. Offline sync is partial: selected create/payment/receipt/adjustment operations use a durable local outbox with stable idempotency keys, while full two-way synchronization, remote change pull, multi-device conflict resolution and several remaining mutation types are not complete. The accounting foundation includes balanced journals, trial balance, reversal entries and automatic postings for selected business events; cash reconciliation, period close and user-directed account classification still need completion. Refresh-token rotation, password reset/email verification, comprehensive rate limiting and operational audit trails remain open. The app has a successful CI-built Android Release APK artifact, but production API deployment, production secrets, device acceptance, final signing and store release are not complete. Google Drive OAuth and tested backup/restore also remain pending.

Review the roadmap and the latest CI run before treating any feature or release gate as complete.
