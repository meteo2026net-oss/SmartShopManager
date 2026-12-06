"""Initial identity and tenant-scoped catalog schema."""
from alembic import op
import sqlalchemy as sa

revision = "0001_initial"
down_revision = None
branch_labels = None
depends_on = None


def upgrade():
    op.create_table("users", sa.Column("id", sa.String(36), primary_key=True), sa.Column("email", sa.String(320), nullable=False, unique=True), sa.Column("full_name", sa.String(160), nullable=False), sa.Column("password_hash", sa.String(255), nullable=False), sa.Column("is_active", sa.Boolean(), nullable=False, server_default=sa.true()), sa.Column("created_at", sa.DateTime(timezone=True), nullable=False))
    op.create_index("ix_users_email", "users", ["email"], unique=True)
    op.create_table("companies", sa.Column("id", sa.String(36), primary_key=True), sa.Column("name", sa.String(180), nullable=False), sa.Column("base_currency", sa.String(3), nullable=False, server_default="USD"), sa.Column("created_at", sa.DateTime(timezone=True), nullable=False))
    op.create_table("memberships", sa.Column("id", sa.String(36), primary_key=True), sa.Column("company_id", sa.String(36), sa.ForeignKey("companies.id", ondelete="CASCADE"), nullable=False), sa.Column("user_id", sa.String(36), sa.ForeignKey("users.id", ondelete="CASCADE"), nullable=False), sa.Column("role", sa.String(32), nullable=False, server_default="owner"), sa.Column("created_at", sa.DateTime(timezone=True), nullable=False), sa.UniqueConstraint("company_id", "user_id", name="uq_membership_company_user"))
    op.create_index("ix_memberships_company_id", "memberships", ["company_id"])
    op.create_index("ix_memberships_user_id", "memberships", ["user_id"])
    op.create_table("branches", sa.Column("id", sa.String(36), primary_key=True), sa.Column("company_id", sa.String(36), sa.ForeignKey("companies.id", ondelete="CASCADE"), nullable=False), sa.Column("name", sa.String(160), nullable=False), sa.Column("code", sa.String(32), nullable=False), sa.Column("created_at", sa.DateTime(timezone=True), nullable=False), sa.UniqueConstraint("company_id", "code", name="uq_branch_company_code"))
    op.create_index("ix_branches_company_id", "branches", ["company_id"])
    op.create_table("products", sa.Column("id", sa.String(36), primary_key=True), sa.Column("company_id", sa.String(36), sa.ForeignKey("companies.id", ondelete="CASCADE"), nullable=False), sa.Column("sku", sa.String(80), nullable=False), sa.Column("name", sa.String(180), nullable=False), sa.Column("barcode", sa.String(100)), sa.Column("unit_price_minor", sa.Integer(), nullable=False, server_default="0"), sa.Column("cost_price_minor", sa.Integer(), nullable=False, server_default="0"), sa.Column("is_active", sa.Boolean(), nullable=False, server_default=sa.true()), sa.Column("created_at", sa.DateTime(timezone=True), nullable=False), sa.UniqueConstraint("company_id", "sku", name="uq_product_company_sku"), sa.UniqueConstraint("company_id", "id", name="uq_product_company_id"))
    op.create_index("ix_products_company_id", "products", ["company_id"])

    # Tenant isolation is enforced inside PostgreSQL, not only by UI filters.
    for table in ("branches", "products"):
        op.execute(f'ALTER TABLE "{table}" ENABLE ROW LEVEL SECURITY')
        op.execute(f'ALTER TABLE "{table}" FORCE ROW LEVEL SECURITY')
        op.execute(
            f'''CREATE POLICY "{table}_company_isolation" ON "{table}"
            USING (company_id = current_setting('app.current_company_id', true))
            WITH CHECK (company_id = current_setting('app.current_company_id', true))'''
        )


def downgrade():
    op.drop_table("products")
    op.drop_table("branches")
    op.drop_table("memberships")
    op.drop_table("companies")
    op.drop_index("ix_users_email", table_name="users")
    op.drop_table("users")
