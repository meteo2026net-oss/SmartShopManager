CREATE TABLE cash_accounts (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id UUID NOT NULL REFERENCES companies(id) ON DELETE CASCADE,
  branch_id UUID NOT NULL REFERENCES branches(id) ON DELETE RESTRICT,
  name VARCHAR(160) NOT NULL,
  account_type VARCHAR(16) NOT NULL CHECK(account_type IN ('cash','bank')),
  currency_code CHAR(3) NOT NULL,
  opening_balance_minor BIGINT NOT NULL DEFAULT 0 CHECK(opening_balance_minor >= 0),
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  created_by UUID NOT NULL REFERENCES users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CONSTRAINT uq_cash_account_company_branch_name UNIQUE(company_id, branch_id, name)
);
CREATE INDEX ix_cash_accounts_company_branch ON cash_accounts(company_id, branch_id);

CREATE TABLE cash_transactions (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id UUID NOT NULL REFERENCES companies(id) ON DELETE CASCADE,
  branch_id UUID NOT NULL REFERENCES branches(id) ON DELETE RESTRICT,
  account_id UUID NOT NULL REFERENCES cash_accounts(id) ON DELETE RESTRICT,
  direction VARCHAR(8) NOT NULL CHECK(direction IN ('in','out')),
  category VARCHAR(80) NOT NULL,
  amount_minor BIGINT NOT NULL CHECK(amount_minor > 0),
  currency_code CHAR(3) NOT NULL,
  reference VARCHAR(120),
  notes TEXT,
  created_by UUID NOT NULL REFERENCES users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX ix_cash_transactions_company_created ON cash_transactions(company_id, created_at DESC);
CREATE INDEX ix_cash_transactions_account_created ON cash_transactions(account_id, created_at DESC);
