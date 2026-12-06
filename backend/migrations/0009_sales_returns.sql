-- Preserve the cost basis at the time of sale so returned goods can reverse COGS accurately.
ALTER TABLE sales_invoice_lines
  ADD COLUMN unit_cost_minor BIGINT NOT NULL DEFAULT 0 CHECK(unit_cost_minor >= 0);

-- Backfill historical invoices with the currently recorded product cost; new sales store a snapshot.
UPDATE sales_invoice_lines AS invoice_line
SET unit_cost_minor = product.cost_price_minor
FROM products AS product
WHERE product.id = invoice_line.product_id;

CREATE TABLE sales_returns (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id UUID NOT NULL REFERENCES companies(id) ON DELETE CASCADE,
  invoice_id UUID NOT NULL REFERENCES sales_invoices(id) ON DELETE RESTRICT,
  return_number VARCHAR(80) NOT NULL,
  reason VARCHAR(500) NOT NULL,
  total_minor BIGINT NOT NULL CHECK(total_minor > 0),
  refunded_minor BIGINT NOT NULL CHECK(refunded_minor >= 0 AND refunded_minor <= total_minor),
  refund_method VARCHAR(24) NOT NULL CHECK(refund_method IN ('cash','card','bank_transfer','other')),
  created_by UUID NOT NULL REFERENCES users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CONSTRAINT uq_sales_return_company_number UNIQUE(company_id, return_number)
);
CREATE INDEX ix_sales_returns_invoice_created ON sales_returns(invoice_id, created_at DESC);

CREATE TABLE sales_return_lines (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  return_id UUID NOT NULL REFERENCES sales_returns(id) ON DELETE RESTRICT,
  invoice_line_id UUID NOT NULL REFERENCES sales_invoice_lines(id) ON DELETE RESTRICT,
  product_id UUID NOT NULL REFERENCES products(id) ON DELETE RESTRICT,
  quantity BIGINT NOT NULL CHECK(quantity > 0),
  unit_price_minor BIGINT NOT NULL CHECK(unit_price_minor >= 0),
  unit_cost_minor BIGINT NOT NULL CHECK(unit_cost_minor >= 0),
  line_total_minor BIGINT NOT NULL CHECK(line_total_minor >= 0)
);
CREATE INDEX ix_sales_return_lines_return ON sales_return_lines(return_id);
CREATE INDEX ix_sales_return_lines_invoice_line ON sales_return_lines(invoice_line_id);
