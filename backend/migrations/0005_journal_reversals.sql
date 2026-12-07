ALTER TABLE journal_entries
  ADD COLUMN reversal_of_id UUID NULL REFERENCES journal_entries(id) ON DELETE RESTRICT;
CREATE UNIQUE INDEX uq_journal_entry_reversal_of ON journal_entries(reversal_of_id)
  WHERE reversal_of_id IS NOT NULL;
