CREATE TABLE stock_transfers (
  id UUID PRIMARY KEY,
  company_id UUID NOT NULL REFERENCES companies(id) ON DELETE CASCADE,
  source_branch_id UUID NOT NULL REFERENCES branches(id) ON DELETE RESTRICT,
  destination_branch_id UUID NOT NULL REFERENCES branches(id) ON DELETE RESTRICT,
  source_warehouse_id UUID NOT NULL REFERENCES warehouses(id) ON DELETE RESTRICT,
  destination_warehouse_id UUID NOT NULL REFERENCES warehouses(id) ON DELETE RESTRICT,
  status VARCHAR(32) NOT NULL DEFAULT 'pending_approval'
    CHECK (status IN ('pending_approval','approved','dispatched','partially_received','received','cancelled')),
  notes TEXT,
  created_by UUID NOT NULL REFERENCES users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  approved_at TIMESTAMPTZ,
  dispatched_at TIMESTAMPTZ,
  completed_at TIMESTAMPTZ,
  CONSTRAINT ck_stock_transfer_distinct_branches CHECK (source_branch_id <> destination_branch_id),
  CONSTRAINT ck_stock_transfer_distinct_warehouses CHECK (source_warehouse_id <> destination_warehouse_id)
);
CREATE INDEX ix_stock_transfers_company_created
  ON stock_transfers(company_id, created_at DESC);
CREATE INDEX ix_stock_transfers_company_status
  ON stock_transfers(company_id, status, created_at DESC);

CREATE TABLE stock_transfer_lines (
  id UUID PRIMARY KEY,
  transfer_id UUID NOT NULL REFERENCES stock_transfers(id) ON DELETE CASCADE,
  product_id UUID NOT NULL REFERENCES products(id) ON DELETE RESTRICT,
  quantity_sent BIGINT NOT NULL CHECK (quantity_sent > 0),
  quantity_received BIGINT NOT NULL DEFAULT 0
    CHECK (quantity_received >= 0 AND quantity_received <= quantity_sent),
  CONSTRAINT uq_stock_transfer_product UNIQUE (transfer_id, product_id)
);
CREATE INDEX ix_stock_transfer_lines_transfer ON stock_transfer_lines(transfer_id);

CREATE TABLE stock_transfer_events (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  transfer_id UUID NOT NULL REFERENCES stock_transfers(id) ON DELETE CASCADE,
  previous_status VARCHAR(32),
  next_status VARCHAR(32) NOT NULL,
  note TEXT,
  created_by UUID NOT NULL REFERENCES users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX ix_stock_transfer_events_transfer_created
  ON stock_transfer_events(transfer_id, created_at);
