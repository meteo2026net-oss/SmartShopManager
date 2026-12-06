CREATE TABLE ledger_accounts (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id UUID NOT NULL REFERENCES companies(id) ON DELETE CASCADE,
  code VARCHAR(24) NOT NULL,
  name VARCHAR(160) NOT NULL,
  account_type VARCHAR(16) NOT NULL CHECK(account_type IN ('asset','liability','equity','revenue','expense')),
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CONSTRAINT uq_ledger_account_company_code UNIQUE(company_id, code)
);
CREATE INDEX ix_ledger_accounts_company ON ledger_accounts(company_id, code);

CREATE TABLE journal_entries (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id UUID NOT NULL REFERENCES companies(id) ON DELETE CASCADE,
  entry_number VARCHAR(80) NOT NULL,
  description VARCHAR(500) NOT NULL,
  reference VARCHAR(120),
  status VARCHAR(16) NOT NULL DEFAULT 'posted' CHECK(status = 'posted'),
  total_debit_minor BIGINT NOT NULL CHECK(total_debit_minor > 0),
  total_credit_minor BIGINT NOT NULL CHECK(total_credit_minor > 0),
  posted_by UUID NOT NULL REFERENCES users(id),
  posted_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CONSTRAINT uq_journal_company_entry_number UNIQUE(company_id, entry_number),
  CONSTRAINT ck_journal_entry_balanced CHECK(total_debit_minor = total_credit_minor)
);
CREATE INDEX ix_journal_entries_company_posted ON journal_entries(company_id, posted_at DESC);

CREATE TABLE journal_entry_lines (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  entry_id UUID NOT NULL REFERENCES journal_entries(id) ON DELETE RESTRICT,
  company_id UUID NOT NULL REFERENCES companies(id) ON DELETE CASCADE,
  account_id UUID NOT NULL REFERENCES ledger_accounts(id) ON DELETE RESTRICT,
  description VARCHAR(240),
  debit_minor BIGINT NOT NULL DEFAULT 0 CHECK(debit_minor >= 0),
  credit_minor BIGINT NOT NULL DEFAULT 0 CHECK(credit_minor >= 0),
  CONSTRAINT ck_journal_line_one_side CHECK(
    (debit_minor > 0 AND credit_minor = 0) OR
    (credit_minor > 0 AND debit_minor = 0)
  )
);
CREATE INDEX ix_journal_lines_entry ON journal_entry_lines(entry_id);
CREATE INDEX ix_journal_lines_company_account ON journal_entry_lines(company_id, account_id);
