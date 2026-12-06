"""Create tenant-isolated cash accounts and payment ledger."""
from alembic import op
import sqlalchemy as sa

revision = "0006_cash_ledger"
down_revision = "0005_sale_warehouse"
branch_labels = None
depends_on = None


def upgrade():
    # Required for composite tenant-scoped foreign keys from payments and purchases.
    op.create_unique_constraint("uq_contact_company_id", "contacts", ["company_id", "id"])
    op.create_table(
        "cash_accounts",
        sa.Column("id", sa.String(36), primary_key=True),
        sa.Column("company_id", sa.String(36), sa.ForeignKey("companies.id", ondelete="CASCADE"), nullable=False),
        sa.Column("code", sa.String(32), nullable=False),
        sa.Column("name", sa.String(160), nullable=False),
        sa.Column("currency_code", sa.String(3), nullable=False, server_default="USD"),
        sa.Column("is_active", sa.Boolean(), nullable=False, server_default=sa.true()),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.UniqueConstraint("company_id", "code", name="uq_cash_account_company_code"),
        sa.UniqueConstraint("company_id", "id", name="uq_cash_account_company_id"),
    )
    op.create_index("ix_cash_accounts_company_id", "cash_accounts", ["company_id"])
    op.create_table(
        "cash_transactions",
        sa.Column("id", sa.String(36), primary_key=True),
        sa.Column("company_id", sa.String(36), nullable=False),
        sa.Column("cash_account_id", sa.String(36), nullable=False),
        sa.Column("sale_id", sa.String(36)),
        sa.Column("contact_id", sa.String(36)),
        sa.Column("direction", sa.String(8), nullable=False),
        sa.Column("amount_minor", sa.Integer(), nullable=False),
        sa.Column("payment_method", sa.String(16), nullable=False),
        sa.Column("reference", sa.String(100)),
        sa.Column("idempotency_key", sa.String(100)),
        sa.Column("notes", sa.String(1000)),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.ForeignKeyConstraint(["company_id", "cash_account_id"], ["cash_accounts.company_id", "cash_accounts.id"]),
        sa.ForeignKeyConstraint(["company_id", "sale_id"], ["sales.company_id", "sales.id"]),
        sa.ForeignKeyConstraint(["company_id", "contact_id"], ["contacts.company_id", "contacts.id"]),
        sa.UniqueConstraint("company_id", "idempotency_key", name="uq_cash_transaction_idempotency"),
        sa.CheckConstraint("direction IN ('in', 'out')", name="ck_cash_transaction_direction"),
        sa.CheckConstraint("amount_minor > 0", name="ck_cash_transaction_amount"),
        sa.CheckConstraint("payment_method IN ('cash', 'card', 'bank', 'other')", name="ck_cash_transaction_method"),
    )
    for column in ("company_id", "cash_account_id", "sale_id", "contact_id"):
        op.create_index(f"ix_cash_transactions_{column}", "cash_transactions", [column])
    for table in ("cash_accounts", "cash_transactions"):
        op.execute(f'ALTER TABLE "{table}" ENABLE ROW LEVEL SECURITY')
        op.execute(f'ALTER TABLE "{table}" FORCE ROW LEVEL SECURITY')
        op.execute(
            f'''CREATE POLICY "{table}_company_isolation" ON "{table}"
            USING (company_id = current_setting('app.current_company_id', true))
            WITH CHECK (company_id = current_setting('app.current_company_id', true))'''
        )


def downgrade():
    op.drop_table("cash_transactions")
    op.drop_table("cash_accounts")
    op.drop_constraint("uq_contact_company_id", "contacts", type_="unique")
