"""Create tenant-isolated sales invoices and lines."""
from alembic import op
import sqlalchemy as sa

revision = "0003_sales"
down_revision = "0002_contacts"
branch_labels = None
depends_on = None


def upgrade():
    op.create_table(
        "sales",
        sa.Column("id", sa.String(36), primary_key=True),
        sa.Column("company_id", sa.String(36), sa.ForeignKey("companies.id", ondelete="CASCADE"), nullable=False),
        sa.Column("invoice_number", sa.String(64), nullable=False),
        sa.Column("customer_id", sa.String(36)),
        sa.Column("branch_id", sa.String(36)),
        sa.Column("status", sa.String(16), nullable=False, server_default="draft"),
        sa.Column("subtotal_minor", sa.Integer(), nullable=False),
        sa.Column("discount_minor", sa.Integer(), nullable=False, server_default="0"),
        sa.Column("total_minor", sa.Integer(), nullable=False),
        sa.Column("notes", sa.String(2000)),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("posted_at", sa.DateTime(timezone=True)),
        sa.UniqueConstraint("company_id", "invoice_number", name="uq_sale_company_invoice"),
        sa.UniqueConstraint("company_id", "id", name="uq_sale_company_id"),
        sa.CheckConstraint("status IN ('draft', 'posted', 'void')", name="ck_sales_status"),
        sa.CheckConstraint("subtotal_minor >= 0 AND discount_minor >= 0 AND total_minor >= 0", name="ck_sales_amounts"),
    )
    op.create_index("ix_sales_company_id", "sales", ["company_id"])
    op.create_table(
        "sale_lines",
        sa.Column("id", sa.String(36), primary_key=True),
        sa.Column("company_id", sa.String(36), nullable=False),
        sa.Column("sale_id", sa.String(36), nullable=False),
        sa.Column("product_id", sa.String(36), nullable=False),
        sa.Column("description", sa.String(180), nullable=False),
        sa.Column("quantity_milli", sa.Integer(), nullable=False),
        sa.Column("unit_price_minor", sa.Integer(), nullable=False),
        sa.Column("line_total_minor", sa.Integer(), nullable=False),
        sa.ForeignKeyConstraint(["company_id", "sale_id"], ["sales.company_id", "sales.id"], ondelete="CASCADE"),
        sa.ForeignKeyConstraint(["company_id", "product_id"], ["products.company_id", "products.id"]),
        sa.CheckConstraint("quantity_milli > 0 AND unit_price_minor >= 0 AND line_total_minor >= 0", name="ck_sale_lines_amounts"),
    )
    op.create_index("ix_sale_lines_company_id", "sale_lines", ["company_id"])
    op.create_index("ix_sale_lines_sale_id", "sale_lines", ["sale_id"])
    for table in ("sales", "sale_lines"):
        op.execute(f'ALTER TABLE "{table}" ENABLE ROW LEVEL SECURITY')
        op.execute(f'ALTER TABLE "{table}" FORCE ROW LEVEL SECURITY')
        op.execute(
            f'''CREATE POLICY "{table}_company_isolation" ON "{table}"
            USING (company_id = current_setting('app.current_company_id', true))
            WITH CHECK (company_id = current_setting('app.current_company_id', true))'''
        )


def downgrade():
    op.drop_table("sale_lines")
    op.drop_table("sales")
