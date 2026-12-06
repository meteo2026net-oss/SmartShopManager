CREATE EXTENSION IF NOT EXISTS pgcrypto;

CREATE TABLE users (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  email VARCHAR(320) NOT NULL,
  display_name VARCHAR(160) NOT NULL,
  password_hash VARCHAR(255) NOT NULL,
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE UNIQUE INDEX uq_users_email_lower ON users (LOWER(email));

CREATE TABLE companies (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  name VARCHAR(200) NOT NULL,
  base_currency CHAR(3) NOT NULL DEFAULT 'GBP',
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE TABLE company_memberships (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id UUID NOT NULL REFERENCES companies(id) ON DELETE CASCADE,
  user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  role VARCHAR(32) NOT NULL DEFAULT 'owner',
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  CONSTRAINT uq_membership_company_user UNIQUE(company_id, user_id)
);
CREATE INDEX ix_memberships_user_company ON company_memberships(user_id, company_id);

CREATE TABLE branches (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id UUID NOT NULL REFERENCES companies(id) ON DELETE CASCADE,
  name VARCHAR(160) NOT NULL,
  code VARCHAR(32) NOT NULL,
  address VARCHAR(500),
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  CONSTRAINT uq_branch_company_code UNIQUE(company_id, code)
);
CREATE INDEX ix_branches_company ON branches(company_id);

CREATE TABLE warehouses (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id UUID NOT NULL REFERENCES companies(id) ON DELETE CASCADE,
  branch_id UUID NOT NULL REFERENCES branches(id) ON DELETE RESTRICT,
  name VARCHAR(160) NOT NULL,
  code VARCHAR(32) NOT NULL,
  CONSTRAINT uq_warehouse_branch_code UNIQUE(branch_id, code)
);
CREATE INDEX ix_warehouses_company_branch ON warehouses(company_id, branch_id);

CREATE TABLE products (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id UUID NOT NULL REFERENCES companies(id) ON DELETE CASCADE,
  sku VARCHAR(80) NOT NULL,
  name VARCHAR(200) NOT NULL,
  barcode VARCHAR(120),
  unit_price_minor BIGINT NOT NULL DEFAULT 0 CHECK(unit_price_minor >= 0),
  cost_price_minor BIGINT NOT NULL DEFAULT 0 CHECK(cost_price_minor >= 0),
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  CONSTRAINT uq_product_company_sku UNIQUE(company_id, sku)
);
CREATE INDEX ix_products_company ON products(company_id);
CREATE INDEX ix_products_barcode ON products(barcode) WHERE barcode IS NOT NULL;

CREATE TABLE stock_movements (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id UUID NOT NULL REFERENCES companies(id) ON DELETE CASCADE,
  branch_id UUID NOT NULL REFERENCES branches(id) ON DELETE RESTRICT,
  warehouse_id UUID NOT NULL REFERENCES warehouses(id) ON DELETE RESTRICT,
  product_id UUID NOT NULL REFERENCES products(id) ON DELETE RESTRICT,
  quantity_delta BIGINT NOT NULL CHECK(quantity_delta <> 0),
  movement_type VARCHAR(40) NOT NULL,
  reference_id VARCHAR(100),
  created_by UUID NOT NULL REFERENCES users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX ix_stock_movements_company_warehouse_product
  ON stock_movements(company_id, warehouse_id, product_id, created_at);

CREATE TABLE repair_orders (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id UUID NOT NULL REFERENCES companies(id) ON DELETE CASCADE,
  intake_branch_id UUID NOT NULL REFERENCES branches(id) ON DELETE RESTRICT,
  ticket_number VARCHAR(60) NOT NULL,
  customer_name VARCHAR(160) NOT NULL,
  customer_phone VARCHAR(40),
  device_description VARCHAR(240) NOT NULL,
  reported_issue TEXT NOT NULL,
  status VARCHAR(32) NOT NULL DEFAULT 'received'
    CHECK(status IN ('received', 'diagnosing', 'awaiting_approval', 'approved', 'in_progress', 'ready', 'delivered', 'cancelled')),
  estimated_cost_minor BIGINT CHECK(estimated_cost_minor IS NULL OR estimated_cost_minor >= 0),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CONSTRAINT uq_repair_company_ticket UNIQUE(company_id, ticket_number)
);
CREATE INDEX ix_repairs_company_status_created ON repair_orders(company_id, status, created_at DESC);
