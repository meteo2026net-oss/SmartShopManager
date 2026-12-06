"""Create tenant-isolated warehouses and append-only stock ledger."""
from alembic import op
import sqlalchemy as sa

revision = "0004_inventory_ledger"
down_revision = "0003_sales"
branch_labels = None
depends_on = None


def upgrade():
    op.create_table(
        "warehouses",
        sa.Column("id", sa.String(36), primary_key=True),
        sa.Column("company_id", sa.String(36), sa.ForeignKey("companies.id", ondelete="CASCADE"), nullable=False),
        sa.Column("branch_id", sa.String(36)),
        sa.Column("code", sa.String(32), nullable=False),
        sa.Column("name", sa.String(160), nullable=False),
        sa.Column("is_active", sa.Boolean(), nullable=False, server_default=sa.true()),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.UniqueConstraint("company_id", "code", name="uq_warehouse_company_code"),
        sa.UniqueConstraint("company_id", "id", name="uq_warehouse_company_id"),
    )
    op.create_index("ix_warehouses_company_id", "warehouses", ["company_id"])
    op.create_table(
        "stock_movements",
        sa.Column("id", sa.String(36), primary_key=True),
        sa.Column("company_id", sa.String(36), nullable=False),
        sa.Column("warehouse_id", sa.String(36), nullable=False),
        sa.Column("product_id", sa.String(36), nullable=False),
        sa.Column("quantity_delta_milli", sa.Integer(), nullable=False),
        sa.Column("movement_type", sa.String(24), nullable=False),
        sa.Column("reference", sa.String(100)),
        sa.Column("idempotency_key", sa.String(100)),
        sa.Column("notes", sa.String(1000)),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.ForeignKeyConstraint(["company_id", "warehouse_id"], ["warehouses.company_id", "warehouses.id"]),
        sa.ForeignKeyConstraint(["company_id", "product_id"], ["products.company_id", "products.id"]),
        sa.UniqueConstraint("company_id", "idempotency_key", name="uq_stock_movement_idempotency"),
        sa.CheckConstraint("quantity_delta_milli <> 0", name="ck_stock_movement_nonzero"),
        sa.CheckConstraint("movement_type IN ('receipt', 'issue', 'adjustment', 'return')", name="ck_stock_movement_type"),
    )
    op.create_index("ix_stock_movements_company_id", "stock_movements", ["company_id"])
    op.create_index("ix_stock_movements_warehouse_id", "stock_movements", ["warehouse_id"])
    op.create_index("ix_stock_movements_product_id", "stock_movements", ["product_id"])
    for table in ("warehouses", "stock_movements"):
        op.execute(f'ALTER TABLE "{table}" ENABLE ROW LEVEL SECURITY')
        op.execute(f'ALTER TABLE "{table}" FORCE ROW LEVEL SECURITY')
        op.execute(
            f'''CREATE POLICY "{table}_company_isolation" ON "{table}"
            USING (company_id = current_setting('app.current_company_id', true))
            WITH CHECK (company_id = current_setting('app.current_company_id', true))'''
        )


def downgrade():
    op.drop_table("stock_movements")
    op.drop_table("warehouses")
