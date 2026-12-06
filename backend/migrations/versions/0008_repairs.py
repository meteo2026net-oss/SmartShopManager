"""Create tenant-isolated repair work orders and parts."""
from alembic import op
import sqlalchemy as sa

revision = "0008_repairs"
down_revision = "0007_purchasing"
branch_labels = None
depends_on = None


def upgrade():
    op.create_table(
        "repair_orders",
        sa.Column("id", sa.String(36), primary_key=True),
        sa.Column("company_id", sa.String(36), nullable=False),
        sa.Column("ticket_number", sa.String(64), nullable=False),
        sa.Column("customer_id", sa.String(36)),
        sa.Column("branch_id", sa.String(36)),
        sa.Column("warehouse_id", sa.String(36), nullable=False),
        sa.Column("device_type", sa.String(80), nullable=False),
        sa.Column("brand", sa.String(100)),
        sa.Column("model", sa.String(120)),
        sa.Column("serial_number", sa.String(120)),
        sa.Column("imei", sa.String(32)),
        sa.Column("issue_description", sa.String(2000), nullable=False),
        sa.Column("diagnosis", sa.String(2000)),
        sa.Column("status", sa.String(20), nullable=False, server_default="received"),
        sa.Column("estimated_cost_minor", sa.Integer(), nullable=False, server_default="0"),
        sa.Column("final_cost_minor", sa.Integer()),
        sa.Column("notes", sa.String(2000)),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("completed_at", sa.DateTime(timezone=True)),
        sa.Column("delivered_at", sa.DateTime(timezone=True)),
        sa.ForeignKeyConstraint(["company_id", "customer_id"], ["contacts.company_id", "contacts.id"]),
        sa.ForeignKeyConstraint(["company_id", "warehouse_id"], ["warehouses.company_id", "warehouses.id"]),
        sa.UniqueConstraint("company_id", "ticket_number", name="uq_repair_company_ticket"),
        sa.UniqueConstraint("company_id", "id", name="uq_repair_company_id"),
        sa.UniqueConstraint("company_id", "imei", name="uq_repair_company_imei"),
        sa.CheckConstraint("status IN ('received', 'diagnosing', 'waiting_parts', 'in_progress', 'completed', 'delivered', 'cancelled')", name="ck_repair_status"),
        sa.CheckConstraint("estimated_cost_minor >= 0 AND (final_cost_minor IS NULL OR final_cost_minor >= 0)", name="ck_repair_costs"),
    )
    op.create_index("ix_repair_orders_company_id", "repair_orders", ["company_id"])
    op.create_table(
        "repair_parts",
        sa.Column("id", sa.String(36), primary_key=True),
        sa.Column("company_id", sa.String(36), nullable=False),
        sa.Column("repair_order_id", sa.String(36), nullable=False),
        sa.Column("product_id", sa.String(36), nullable=False),
        sa.Column("description", sa.String(180), nullable=False),
        sa.Column("quantity_milli", sa.Integer(), nullable=False),
        sa.Column("unit_price_minor", sa.Integer(), nullable=False),
        sa.Column("line_total_minor", sa.Integer(), nullable=False),
        sa.ForeignKeyConstraint(["company_id", "repair_order_id"], ["repair_orders.company_id", "repair_orders.id"], ondelete="CASCADE"),
        sa.ForeignKeyConstraint(["company_id", "product_id"], ["products.company_id", "products.id"]),
        sa.CheckConstraint("quantity_milli > 0 AND unit_price_minor >= 0 AND line_total_minor >= 0", name="ck_repair_part_amounts"),
    )
    op.create_index("ix_repair_parts_company_id", "repair_parts", ["company_id"])
    op.create_index("ix_repair_parts_repair_order_id", "repair_parts", ["repair_order_id"])
    for table in ("repair_orders", "repair_parts"):
        op.execute(f'ALTER TABLE "{table}" ENABLE ROW LEVEL SECURITY')
        op.execute(f'ALTER TABLE "{table}" FORCE ROW LEVEL SECURITY')
        op.execute(
            f'''CREATE POLICY "{table}_company_isolation" ON "{table}"
            USING (company_id = current_setting('app.current_company_id', true))
            WITH CHECK (company_id = current_setting('app.current_company_id', true))'''
        )


def downgrade():
    op.drop_table("repair_parts")
    op.drop_table("repair_orders")
