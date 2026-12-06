CREATE TABLE api_idempotency_records (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id UUID NOT NULL REFERENCES companies(id) ON DELETE CASCADE,
  user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  endpoint VARCHAR(180) NOT NULL,
  key VARCHAR(128) NOT NULL,
  request_hash VARCHAR(64) NOT NULL,
  response_json JSONB,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CONSTRAINT uq_api_idempotency_scope_key UNIQUE(company_id, user_id, endpoint, key)
);
CREATE INDEX ix_api_idempotency_created_at
  ON api_idempotency_records(created_at);
