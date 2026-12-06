"""Create purchase orders and idempotent receiving records."""
from alembic import op
import sqlalchemy as sa

revision = "0007_purchasing"
down_revision = "0006_cash_ledger"
branch_labels = None
depends_on = None


def upgrade():
    op.create_table(
        "purchase_orders",
        sa.Column("id", sa.String(36), primary_key=True),
        sa.Column("company_id", sa.String(36), nullable=False),
        sa.Column("order_number", sa.String(64), nullable=False),
        sa.Column("supplier_id", sa.String(36), nullable=False),
        sa.Column("warehouse_id", sa.String(36), nullable=False),
        sa.Column("status", sa.String(16), nullable=False, server_default="ordered"),
        sa.Column("subtotal_minor", sa.Integer(), nullable=False),
        sa.Column("notes", sa.String(2000)),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("received_at", sa.DateTime(timezone=True)),
        sa.ForeignKeyConstraint(["company_id", "supplier_id"], ["contacts.company_id", "contacts.id"]),
        sa.ForeignKeyConstraint(["company_id", "warehouse_id"], ["warehouses.company_id", "warehouses.id"]),
        sa.UniqueConstraint("company_id", "order_number", name="uq_purchase_company_order"),
        sa.UniqueConstraint("company_id", "id", name="uq_purchase_company_id"),
        sa.CheckConstraint("status IN ('ordered', 'partial', 'received', 'cancelled')", name="ck_purchase_order_status"),
        sa.CheckConstraint("subtotal_minor >= 0", name="ck_purchase_order_subtotal"),
    )
    op.create_index("ix_purchase_orders_company_id", "purchase_orders", ["company_id"])
    op.create_table(
        "purchase_lines",
        sa.Column("id", sa.String(36), primary_key=True),
        sa.Column("company_id", sa.String(36), nullable=False),
        sa.Column("purchase_order_id", sa.String(36), nullable=False),
        sa.Column("product_id", sa.String(36), nullable=False),
        sa.Column("description", sa.String(180), nullable=False),
        sa.Column("quantity_ordered_milli", sa.Integer(), nullable=False),
        sa.Column("quantity_received_milli", sa.Integer(), nullable=False, server_default="0"),
        sa.Column("unit_cost_minor", sa.Integer(), nullable=False),
        sa.Column("line_total_minor", sa.Integer(), nullable=False),
        sa.ForeignKeyConstraint(["company_id", "purchase_order_id"], ["purchase_orders.company_id", "purchase_orders.id"], ondelete="CASCADE"),
        sa.ForeignKeyConstraint(["company_id", "product_id"], ["products.company_id", "products.id"]),
        sa.CheckConstraint("quantity_ordered_milli > 0 AND quantity_received_milli >= 0 AND quantity_received_milli <= quantity_ordered_milli", name="ck_purchase_line_quantities"),
        sa.CheckConstraint("unit_cost_minor >= 0 AND line_total_minor >= 0", name="ck_purchase_line_amounts"),
    )
    op.create_index("ix_purchase_lines_company_id", "purchase_lines", ["company_id"])
    op.create_index("ix_purchase_lines_purchase_order_id", "purchase_lines", ["purchase_order_id"])
    op.create_table(
        "purchase_receipts",
        sa.Column("id", sa.String(36), primary_key=True),
        sa.Column("company_id", sa.String(36), nullable=False),
        sa.Column("purchase_order_id", sa.String(36), nullable=False),
        sa.Column("idempotency_key", sa.String(100), nullable=False),
        sa.Column("payload_hash", sa.String(64), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.ForeignKeyConstraint(["company_id", "purchase_order_id"], ["purchase_orders.company_id", "purchase_orders.id"]),
        sa.UniqueConstraint("company_id", "idempotency_key", name="uq_purchase_receipt_idempotency"),
    )
    op.create_index("ix_purchase_receipts_company_id", "purchase_receipts", ["company_id"])
    op.create_index("ix_purchase_receipts_purchase_order_id", "purchase_receipts", ["purchase_order_id"])
    for table in ("purchase_orders", "purchase_lines", "purchase_receipts"):
        op.execute(f'ALTER TABLE "{table}" ENABLE ROW LEVEL SECURITY')
        op.execute(f'ALTER TABLE "{table}" FORCE ROW LEVEL SECURITY')
        op.execute(
            f'''CREATE POLICY "{table}_company_isolation" ON "{table}"
            USING (company_id = current_setting('app.current_company_id', true))
            WITH CHECK (company_id = current_setting('app.current_company_id', true))'''
        )


def downgrade():
    op.drop_table("purchase_receipts")
    op.drop_table("purchase_lines")
    op.drop_table("purchase_orders")
