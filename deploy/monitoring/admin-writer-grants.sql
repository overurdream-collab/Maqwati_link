-- Apply after 022 on the monitoring database; create admin_monitor_writer separately.
-- This role is not the admin application role or the Telegram worker.
GRANT USAGE ON SCHEMA public TO admin_monitor_writer;
GRANT INSERT (id,fingerprint,window_start,service,kind,route,release,severity,max_duration_ms),
      SELECT (id,fingerprint,window_start,occurrences,max_duration_ms),
      UPDATE (occurrences,last_seen,max_duration_ms)
  ON operational_incidents TO admin_monitor_writer;
GRANT INSERT (incident_id) ON operational_alert_deliveries TO admin_monitor_writer;
