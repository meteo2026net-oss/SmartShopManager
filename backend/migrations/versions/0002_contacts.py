"""Add tenant-scoped customer and supplier contacts."""
from alembic import op
import sqlalchemy as sa

revision = "0002_contacts"
down_revision = "0001_initial"
branch_labels = None
depends_on = None


def upgrade():
    op.create_table(
        "contacts",
        sa.Column("id", sa.String(36), primary_key=True),
        sa.Column("company_id", sa.String(36), sa.ForeignKey("companies.id", ondelete="CASCADE"), nullable=False),
        sa.Column("contact_type", sa.String(16), nullable=False),
        sa.Column("name", sa.String(180), nullable=False),
        sa.Column("phone", sa.String(40)),
        sa.Column("email", sa.String(320)),
        sa.Column("address", sa.String(500)),
        sa.Column("tax_number", sa.String(80)),
        sa.Column("notes", sa.String(2000)),
        sa.Column("is_active", sa.Boolean(), nullable=False, server_default=sa.true()),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.CheckConstraint("contact_type IN ('customer', 'supplier', 'both')", name="ck_contacts_contact_type"),
    )
    op.create_index("ix_contacts_company_id", "contacts", ["company_id"])
    op.execute('ALTER TABLE "contacts" ENABLE ROW LEVEL SECURITY')
    op.execute('ALTER TABLE "contacts" FORCE ROW LEVEL SECURITY')
    op.execute("""
        CREATE POLICY "contacts_company_isolation" ON "contacts"
        USING (company_id = current_setting('app.current_company_id', true))
        WITH CHECK (company_id = current_setting('app.current_company_id', true))
    """)


def downgrade():
    op.drop_table("contacts")
