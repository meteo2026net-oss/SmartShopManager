"""Link sales posting to warehouse stock issues atomically."""
from alembic import op
import sqlalchemy as sa

revision = "0005_sale_warehouse"
down_revision = "0004_inventory_ledger"
branch_labels = None
depends_on = None


def upgrade():
    op.add_column("sales", sa.Column("warehouse_id", sa.String(36), nullable=True))
    op.create_index("ix_sales_warehouse_id", "sales", ["warehouse_id"])
    op.create_foreign_key(
        "fk_sales_company_warehouse",
        "sales",
        "warehouses",
        ["company_id", "warehouse_id"],
        ["company_id", "id"],
    )


def downgrade():
    op.drop_constraint("fk_sales_company_warehouse", "sales", type_="foreignkey")
    op.drop_index("ix_sales_warehouse_id", table_name="sales")
    op.drop_column("sales", "warehouse_id")
