-- Run by the database owner after creating monitor_app with a privately set
-- password. This role cannot read or modify customers or financial ledgers.
GRANT CONNECT ON DATABASE maqwati TO monitor_app;
GRANT USAGE ON SCHEMA public TO monitor_app;
GRANT SELECT,INSERT,UPDATE ON operational_incidents,operational_alert_deliveries TO monitor_app;
