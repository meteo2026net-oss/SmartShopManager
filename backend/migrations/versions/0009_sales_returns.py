"""Add sales returns, stock restoration, and cash refund references."""
from alembic import op
import sqlalchemy as sa

revision = "0009_sales_returns"
down_revision = "0008_repairs"
branch_labels = None
depends_on = None


def upgrade():
    op.create_unique_constraint("uq_sale_line_company_id", "sale_lines", ["company_id", "id"])
    op.create_table(
        "sales_returns",
        sa.Column("id", sa.String(36), primary_key=True),
        sa.Column("company_id", sa.String(36), nullable=False),
        sa.Column("sale_id", sa.String(36), nullable=False),
        sa.Column("return_number", sa.String(64), nullable=False),
        sa.Column("warehouse_id", sa.String(36), nullable=False),
        sa.Column("reason", sa.String(1000), nullable=False),
        sa.Column("total_credit_minor", sa.Integer(), nullable=False),
        sa.Column("idempotency_key", sa.String(100), nullable=False),
        sa.Column("request_hash", sa.String(64), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.ForeignKeyConstraint(["company_id", "sale_id"], ["sales.company_id", "sales.id"]),
        sa.ForeignKeyConstraint(["company_id", "warehouse_id"], ["warehouses.company_id", "warehouses.id"]),
        sa.UniqueConstraint("company_id", "return_number", name="uq_sales_return_company_number"),
        sa.UniqueConstraint("company_id", "id", name="uq_sales_return_company_id"),
        sa.UniqueConstraint("company_id", "idempotency_key", name="uq_sales_return_idempotency"),
        sa.CheckConstraint("total_credit_minor >= 0", name="ck_sales_return_credit"),
    )
    op.create_index("ix_sales_returns_company_id", "sales_returns", ["company_id"])
    op.create_index("ix_sales_returns_sale_id", "sales_returns", ["sale_id"])
    op.create_table(
        "sales_return_lines",
        sa.Column("id", sa.String(36), primary_key=True),
        sa.Column("company_id", sa.String(36), nullable=False),
        sa.Column("sales_return_id", sa.String(36), nullable=False),
        sa.Column("sale_line_id", sa.String(36), nullable=False),
        sa.Column("product_id", sa.String(36), nullable=False),
        sa.Column("quantity_milli", sa.Integer(), nullable=False),
        sa.Column("unit_price_minor", sa.Integer(), nullable=False),
        sa.Column("line_credit_minor", sa.Integer(), nullable=False),
        sa.ForeignKeyConstraint(["company_id", "sales_return_id"], ["sales_returns.company_id", "sales_returns.id"], ondelete="CASCADE"),
        sa.ForeignKeyConstraint(["company_id", "sale_line_id"], ["sale_lines.company_id", "sale_lines.id"]),
        sa.ForeignKeyConstraint(["company_id", "product_id"], ["products.company_id", "products.id"]),
        sa.CheckConstraint("quantity_milli > 0 AND unit_price_minor >= 0 AND line_credit_minor >= 0", name="ck_sales_return_line_values"),
    )
    op.create_index("ix_sales_return_lines_company_id", "sales_return_lines", ["company_id"])
    op.create_index("ix_sales_return_lines_return_id", "sales_return_lines", ["sales_return_id"])
    op.create_index("ix_sales_return_lines_sale_line_id", "sales_return_lines", ["sale_line_id"])
    op.add_column("cash_transactions", sa.Column("sales_return_id", sa.String(36), nullable=True))
    op.create_index("ix_cash_transactions_sales_return_id", "cash_transactions", ["sales_return_id"])
    op.create_foreign_key(
        "fk_cash_transactions_company_sales_return",
        "cash_transactions",
        "sales_returns",
        ["company_id", "sales_return_id"],
        ["company_id", "id"],
    )
    for table in ("sales_returns", "sales_return_lines"):
        op.execute(f'ALTER TABLE "{table}" ENABLE ROW LEVEL SECURITY')
        op.execute(f'ALTER TABLE "{table}" FORCE ROW LEVEL SECURITY')
        op.execute(
            f'''CREATE POLICY "{table}_company_isolation" ON "{table}"
            USING (company_id = current_setting('app.current_company_id', true))
            WITH CHECK (company_id = current_setting('app.current_company_id', true))'''
        )


def downgrade():
    op.drop_constraint("fk_cash_transactions_company_sales_return", "cash_transactions", type_="foreignkey")
    op.drop_index("ix_cash_transactions_sales_return_id", table_name="cash_transactions")
    op.drop_column("cash_transactions", "sales_return_id")
    op.drop_table("sales_return_lines")
    op.drop_table("sales_returns")
    op.drop_constraint("uq_sale_line_company_id", "sale_lines", type_="unique")
