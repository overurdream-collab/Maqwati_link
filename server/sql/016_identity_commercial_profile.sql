BEGIN;
-- Identity database ONLY. One-time trusted profile sync after upgrade.
ALTER TABLE identity_accounts ADD COLUMN IF NOT EXISTS commercial_profile_provisioned_at timestamptz;

COMMIT;
