export const isolatedMigrations = {
  finance: [
    '001_fin08.sql',
    '002_fin13_unified_ledger.sql',
    '003_fin15_amendments.sql',
    '004_fin16_credit_limits.sql',
    '005_fin17_payment_allocations.sql',
    '006_fin19_approved_movement_integrity.sql',
    '007_fin20_relationship_binding.sql',
    '011_bookings.sql',
    '012_storefront.sql',
    '014_admin_commercial.sql',
    '015_subscription_requests.sql',
    '017_staff_workspaces.sql',
    '018_engagement.sql',
  ],
  // OTP HTTP tests use the identity test URL; co-location is test-only.
  identity: [
    '008_p0_identity_accounts.sql',
    '009_p0_identity_sessions.sql',
    '010_p0_identity_session_devices.sql',
    '013_admin_identity.sql',
    '016_identity_commercial_profile.sql',
    '009_fin25_gateway_isolated.sql',
    '010_fin25_otp_isolated.sql',
  ],
  gateway: ['009_fin25_gateway_isolated.sql', '010_fin25_otp_isolated.sql'],
};
