CREATE TABLE sales_invoices (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id UUID NOT NULL REFERENCES companies(id) ON DELETE CASCADE,
  branch_id UUID NOT NULL REFERENCES branches(id) ON DELETE RESTRICT,
  warehouse_id UUID NOT NULL REFERENCES warehouses(id) ON DELETE RESTRICT,
  invoice_number VARCHAR(80) NOT NULL,
  customer_name VARCHAR(160),
  subtotal_minor BIGINT NOT NULL CHECK(subtotal_minor >= 0),
  discount_minor BIGINT NOT NULL DEFAULT 0 CHECK(discount_minor >= 0),
  total_minor BIGINT NOT NULL CHECK(total_minor >= 0),
  paid_minor BIGINT NOT NULL DEFAULT 0 CHECK(paid_minor >= 0 AND paid_minor <= total_minor),
  status VARCHAR(24) NOT NULL CHECK(status IN ('unpaid','partial','paid')),
  created_by UUID NOT NULL REFERENCES users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CONSTRAINT uq_sales_invoice_company_number UNIQUE(company_id, invoice_number)
);
CREATE INDEX ix_sales_invoices_company_created ON sales_invoices(company_id, created_at DESC);

CREATE TABLE sales_invoice_lines (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  invoice_id UUID NOT NULL REFERENCES sales_invoices(id) ON DELETE CASCADE,
  product_id UUID NOT NULL REFERENCES products(id) ON DELETE RESTRICT,
  quantity BIGINT NOT NULL CHECK(quantity > 0),
  unit_price_minor BIGINT NOT NULL CHECK(unit_price_minor >= 0),
  line_total_minor BIGINT NOT NULL CHECK(line_total_minor >= 0)
);
CREATE INDEX ix_sales_invoice_lines_invoice ON sales_invoice_lines(invoice_id);

CREATE TABLE invoice_payments (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id UUID NOT NULL REFERENCES companies(id) ON DELETE CASCADE,
  invoice_id UUID NOT NULL REFERENCES sales_invoices(id) ON DELETE CASCADE,
  amount_minor BIGINT NOT NULL CHECK(amount_minor > 0),
  method VARCHAR(24) NOT NULL CHECK(method IN ('cash','card','bank_transfer','other')),
  reference VARCHAR(120),
  received_by UUID NOT NULL REFERENCES users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX ix_invoice_payments_invoice ON invoice_payments(invoice_id, created_at);

CREATE TABLE purchase_orders (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id UUID NOT NULL REFERENCES companies(id) ON DELETE CASCADE,
  branch_id UUID NOT NULL REFERENCES branches(id) ON DELETE RESTRICT,
  warehouse_id UUID NOT NULL REFERENCES warehouses(id) ON DELETE RESTRICT,
  order_number VARCHAR(80) NOT NULL,
  supplier_name VARCHAR(180) NOT NULL,
  status VARCHAR(24) NOT NULL DEFAULT 'ordered' CHECK(status IN ('ordered','partially_received','received','cancelled')),
  created_by UUID NOT NULL REFERENCES users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CONSTRAINT uq_purchase_company_number UNIQUE(company_id, order_number)
);
CREATE INDEX ix_purchase_orders_company_created ON purchase_orders(company_id, created_at DESC);

CREATE TABLE purchase_order_lines (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  order_id UUID NOT NULL REFERENCES purchase_orders(id) ON DELETE CASCADE,
  product_id UUID NOT NULL REFERENCES products(id) ON DELETE RESTRICT,
  ordered_quantity BIGINT NOT NULL CHECK(ordered_quantity > 0),
  received_quantity BIGINT NOT NULL DEFAULT 0 CHECK(received_quantity >= 0 AND received_quantity <= ordered_quantity),
  unit_cost_minor BIGINT NOT NULL CHECK(unit_cost_minor >= 0)
);
CREATE INDEX ix_purchase_order_lines_order ON purchase_order_lines(order_id);

CREATE TABLE operating_expenses (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id UUID NOT NULL REFERENCES companies(id) ON DELETE CASCADE,
  branch_id UUID REFERENCES branches(id) ON DELETE RESTRICT,
  category VARCHAR(60) NOT NULL,
  description TEXT NOT NULL,
  amount_minor BIGINT NOT NULL CHECK(amount_minor > 0),
  payment_method VARCHAR(24) NOT NULL CHECK(payment_method IN ('cash','card','bank_transfer','other')),
  created_by UUID NOT NULL REFERENCES users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX ix_operating_expenses_company_created ON operating_expenses(company_id, created_at DESC);
