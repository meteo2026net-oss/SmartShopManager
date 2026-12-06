ALTER TABLE cash_transactions
  ADD COLUMN reconciled_at TIMESTAMPTZ NULL,
  ADD COLUMN reconciled_by UUID NULL REFERENCES users(id),
  ADD COLUMN reconciliation_entry_id UUID NULL REFERENCES journal_entries(id) ON DELETE RESTRICT;

CREATE UNIQUE INDEX uq_cash_transaction_reconciliation_entry
  ON cash_transactions(reconciliation_entry_id)
  WHERE reconciliation_entry_id IS NOT NULL;

CREATE INDEX ix_cash_transactions_company_reconciled
  ON cash_transactions(company_id, reconciled_at, created_at DESC);
