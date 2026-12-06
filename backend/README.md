# SmartShopManager API

FastAPI + PostgreSQL backend for the Flutter client.

## Local development

1. Copy `.env.example` to `.env`.
2. Replace `JWT_SECRET_KEY` with a long random secret.
3. Start PostgreSQL and the API:

```bash
docker compose up --build
```

The API is available at `http://localhost:8000`; OpenAPI docs are at `/docs` outside production.

## First workspace

`POST /api/v1/auth/register-workspace` creates the initial owner, company and membership in one transaction. Passwords are hashed with Argon2id. It returns a short-lived JWT access token.

`POST /api/v1/auth/login` accepts JSON email/password. Send the token as `Authorization: Bearer <token>`.

Company-scoped endpoints require `X-Company-ID`. Membership is checked on every request; records are always queried with the authenticated company ID. Roles currently recognized for write operations are owner, admin, manager and inventory.

## Current API scope

- Health and readiness checks.
- Workspace registration, login and current-user profile.
- List accessible companies.
- Company-scoped branch and product create/list endpoints.
- PostgreSQL schema migration through Alembic.

## Security and production notes

- Never deploy with the development JWT secret.
- Put the API behind HTTPS and a trusted reverse proxy.
- Restrict CORS to actual client origins.
- Apply rate limiting, email verification, password reset, refresh-token rotation and MFA before public production.
- Configure database backups and restore drills.
- Add PostgreSQL row-level security before using shared database credentials in a multi-tenant production environment.
- Do not expose database credentials or service secrets in Flutter.


## Contacts API

Company-scoped customer and supplier records are available through `/api/v1/contacts`.

- `POST /api/v1/contacts`: create a customer, supplier, or shared contact.
- `GET /api/v1/contacts?contact_type=customer`: list active records; shared (`both`) contacts are included in either filtered view.
- `GET /api/v1/contacts?include_archived=true`: include archived records.
- `POST /api/v1/contacts/{id}/archive`: soft-archive a contact without deleting transaction history.

All routes require a bearer token and `X-Company-ID`. Membership is checked on every request, and PostgreSQL RLS is enabled for the contacts table. The `0002_contacts` Alembic migration follows `0001_initial`.


## Sales invoices API

- `POST /api/v1/sales`: create a draft invoice with 1–200 lines. Quantity is stored in thousandths (`quantity_milli`); monetary values are integer minor currency units.
- `GET /api/v1/sales`: list the latest 200 invoices for the selected company, including their lines.
- `POST /api/v1/sales/{id}/post`: post a draft invoice. Reposting is rejected.
- Products, optional customer, and optional branch are validated against the active company. Invoice numbers are unique per company.
- Posting changes the invoice state only. Inventory deduction and payment collection are intentionally not implied until their ledger and stock-movement workflows are implemented.
- Migration: `0003_sales`. PostgreSQL RLS is enabled for both invoice and line tables.


## Warehouse and inventory ledger API

- `POST /api/v1/warehouses` and `GET /api/v1/warehouses` manage company-scoped warehouses.
- `POST /api/v1/inventory/movements` records a signed stock movement: receipts and returns are positive, issues are negative, and adjustments may be either direction.
- `GET /api/v1/inventory/balances` derives current quantities by warehouse and product from the append-only movement ledger; pass `warehouse_id` to filter.
- Quantities use thousandths of a unit. Movement idempotency keys are unique per company; a repeated identical request returns the original movement, while reusing the key with different values is rejected.
- Negative stock is rejected. Product rows are locked during movement creation on databases that support row-level locks. PostgreSQL RLS is enabled for warehouses and stock movements by migration `0004_inventory_ledger`.
- This initial ledger API is separate from invoice posting. Sales posting does not yet create an issue movement; that integration requires explicit warehouse selection and an atomic invoice/stock transaction.


### Atomic sales posting and inventory deduction

Sales drafts may include `warehouse_id`. Posting requires an active warehouse in the same company, locks the invoice and its product rows, verifies all requested quantities against that warehouse's ledger balance, then writes all issue movements and marks the invoice posted in one database transaction. An insufficient balance rejects the posting without changing the invoice or inventory. Movement references and idempotency keys are generated from the invoice and line identifiers. The API also exposes `GET /api/v1/inventory/movements` for movement history. Existing drafts without a warehouse remain drafts and must be assigned a warehouse before they can be posted.

Migration `0005_sale_warehouse` adds the optional warehouse reference to sales; newly created Flutter invoices select a warehouse before creation.


## Cash accounts and customer payments

- `POST /api/v1/cash-accounts` creates a cash/bank account. Its currency must match the company's base currency.
- `GET /api/v1/cash-accounts` lists active accounts; `GET /api/v1/cash-accounts/balances` derives each balance from the cash transaction ledger.
- `POST /api/v1/cash-transactions` records a positive amount as incoming (`in`) or outgoing (`out`). Payment methods are cash, card, bank, or other. Company-scoped idempotency keys protect retries.
- An incoming transaction linked to a sale must reference a posted invoice with a customer. The sale row is locked and the receipt is rejected if it exceeds the outstanding invoice amount. Invoice receipts inherit the invoice customer. Outgoing transactions lock the cash account and are rejected if they exceed its available balance.
- `GET /api/v1/cash-transactions` returns recent history and can be filtered by account or invoice.
- `GET /api/v1/customer-balances` derives posted invoice totals, received amounts, and remaining customer balances.
- Migration `0006_cash_ledger` adds cash accounts and a tenant-isolated transaction ledger with PostgreSQL RLS.


## Purchase orders and receiving

- `POST /api/v1/purchases` creates a supplier purchase order for a selected warehouse and one or more products. Unit cost defaults to the product's cost price unless explicitly supplied.
- `GET /api/v1/purchases` lists orders with ordered and received quantities.
- `POST /api/v1/purchases/{purchase_id}/receive` accepts partial or full quantities, records an idempotent purchase receipt, updates received quantities, and appends positive stock movements in one transaction.
- Receipt idempotency keys are company-scoped and bound to a canonical request hash; reusing a key with different lines or quantities is rejected.
- Orders move from `ordered` to `partial` and then `received`; over-receiving is rejected. Stock and purchase-line quantities commit together.
- Migration `0007_purchasing` adds purchase orders, lines, and receipt records with PostgreSQL RLS.


Supplier payables are derived by `GET /api/v1/supplier-balances`: received purchase quantities at their recorded unit costs, less outgoing cash transactions linked to each supplier contact. To record a supplier payment, create an outgoing `cash-transactions` entry with that supplier's `contact_id`.


## Repair work orders

- `POST /api/v1/repairs` opens a repair ticket with optional customer, branch, device details, IMEI, issue description, and spare parts.
- `GET /api/v1/repairs` lists company-scoped tickets; an optional `status_filter` narrows the result.
- `POST /api/v1/repairs/{repair_id}/transition` applies an allowed lifecycle transition: received → diagnosing → in progress → completed → delivered, with waiting-parts and cancellation paths.
- Completing a repair locks the ticket and affected products, checks spare-part stock in the selected warehouse, then records all part issues and completion status in one transaction. Insufficient stock leaves the ticket in progress.
- IMEI and ticket numbers are unique within a company. Migration `0008_repairs` adds repair tickets and parts with PostgreSQL RLS.


## Repair work orders

- `POST /api/v1/repairs` opens a repair ticket with optional customer, branch, device details, IMEI, issue description, and spare parts.
- `GET /api/v1/repairs` lists company-scoped tickets; an optional `status_filter` narrows the result.
- `POST /api/v1/repairs/{repair_id}/transition` applies an allowed lifecycle transition: received → diagnosing → in progress → completed → delivered, with waiting-parts and cancellation paths.
- Completing a repair locks the ticket and affected products, checks spare-part stock in the selected warehouse, then records all part issues and completion status in one transaction. Insufficient stock leaves the ticket in progress.
- IMEI and ticket numbers are unique within a company. Migration `0008_repairs` adds repair tickets and parts with PostgreSQL RLS.


## Production container deployment

1. On the server, copy `.env.production.example` to `.env.production`; use distinct, randomly generated database and JWT secrets. Keep the filled file out of Git.
2. Set `DATABASE_URL` to the internal Compose hostname `db` and ensure its password matches `POSTGRES_PASSWORD`. Use URL-safe characters or percent-encode reserved characters.
3. Set `CORS_ORIGINS` to the actual HTTPS frontend origin(s).
4. Start with `docker compose -f docker-compose.production.yml --env-file .env.production up -d --build`.
5. Put a TLS reverse proxy in front of the API and expose only HTTPS publicly. PostgreSQL is private to the Compose network; the API binds to loopback by default.
6. Verify `/health/live` and `/health/ready`, then test workspace registration, company isolation, and database migrations before connecting production users.

The production Compose file deliberately requires secrets and an explicit CORS origin; it does not supply production credentials or create a cloud host. Back up PostgreSQL and test restores before enabling real business data.


## Sales returns and refunds

- `POST /api/v1/sales/{sale_id}/returns` accepts returned sale-line quantities, a destination warehouse, reason, and an idempotency key.
- Returned quantities are capped at the unreturned quantity on the original invoice. A return restores stock with positive ledger movements in the same transaction as the return record.
- Return credit is calculated proportionally after the original invoice discount. A cash refund may be issued in the same transaction by supplying `refund_minor`, `cash_account_id`, and `payment_method`; refund amount cannot exceed return credit or available cash.
- A later partial refund can be recorded through `POST /api/v1/cash-transactions` using `sales_return_id`; it is capped at the remaining return credit.
- Idempotency keys are bound to a canonical request hash. Reusing a key with different quantities, destination, or refund details is rejected.
- Customer balances subtract return credits and cash refunds; cash account balances include refund outflows.
- `GET /api/v1/sales/{sale_id}/returns` lists returns for an invoice. Migration `0009_sales_returns` adds return records and refund linkage with PostgreSQL RLS.


## Offline outbox push support

The API accepts client-generated IDs for branches, products, warehouses, sales, and repair tickets. Repeating a create request with the same ID and identical business data returns the existing record; reusing the ID with different data is rejected. Posting an already-posted invoice and repeating the same repair status are idempotent.

The Flutter outbox push worker sends queued local branch, warehouse, product, stock-receipt, sale, and repair-ticket events to the authenticated remote company. Stock movement and cash receipt retries use idempotency keys. For offline sales with a local paid amount, select a remote cash account in the sync screen; otherwise the event remains pending after the invoice is posted until its receipt can be recorded.

This is one-way push for the supported event types, not bidirectional synchronization. Contacts, purchase orders, and remote-to-local change pulls are not yet synchronized. Repair customer names are retained as ticket notes until contact identity mapping is implemented.
