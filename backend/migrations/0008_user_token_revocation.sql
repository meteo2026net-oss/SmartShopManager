CREATE TABLE user_token_versions (
  user_id UUID PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  token_version INTEGER NOT NULL DEFAULT 0 CHECK (token_version >= 0),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
