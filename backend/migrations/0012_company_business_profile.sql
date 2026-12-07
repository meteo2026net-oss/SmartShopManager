ALTER TABLE companies ADD COLUMN organization_type VARCHAR(32) NOT NULL DEFAULT 'company';
ALTER TABLE companies ADD COLUMN business_activity VARCHAR(80) NOT NULL DEFAULT 'general';
