CREATE TABLE accounting_periods (
  id UUID PRIMARY KEY,
  company_id UUID NOT NULL REFERENCES companies(id) ON DELETE CASCADE,
  starts_on DATE NOT NULL,
  ends_on DATE NOT NULL,
  status VARCHAR(16) NOT NULL DEFAULT 'closed',
  reason VARCHAR(500) NOT NULL,
  closed_by UUID NOT NULL REFERENCES users(id),
  closed_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CONSTRAINT ck_accounting_period_date_range CHECK (starts_on <= ends_on),
  CONSTRAINT ck_accounting_period_closed_status CHECK (status = 'closed'),
  CONSTRAINT uq_accounting_period_company_range UNIQUE (company_id, starts_on, ends_on)
);
CREATE INDEX ix_accounting_period_company_dates
  ON accounting_periods(company_id, starts_on, ends_on);
