import { createServer } from 'node:http';
import { Pool } from 'pg';
import { createAdminAuth } from './admin/auth.mjs';
import { AdminService } from './admin/service.mjs';
import { createAdminHandler } from './admin/http.mjs';
import { OperationalMonitor } from './monitoring/operational_monitor.mjs';

for (const key of [
  'ADMIN_FINANCE_DATABASE_URL',
  'ADMIN_IDENTITY_DATABASE_URL',
  'ADMIN_ORIGIN',
]) {
  if (!process.env[key])
    throw new Error('Missing administrative configuration: ' + key);
}
const finance = new Pool({
  connectionTimeoutMillis: 5000,
  statement_timeout: 10000,
  connectionString: process.env.ADMIN_FINANCE_DATABASE_URL,
  ...(process.env.ADMIN_PG_SSL === 'require'
    ? { ssl: { rejectUnauthorized: true } }
    : {}),
});
const identity = new Pool({
  connectionTimeoutMillis: 5000,
  statement_timeout: 10000,
  connectionString: process.env.ADMIN_IDENTITY_DATABASE_URL,
  ...(process.env.ADMIN_PG_SSL === 'require'
    ? { ssl: { rejectUnauthorized: true } }
    : {}),
});
const securityPool = process.env.ADMIN_MONITOR_DATABASE_URL ? new Pool({
  connectionString: process.env.ADMIN_MONITOR_DATABASE_URL,
  max: 2,
  connectionTimeoutMillis: 3000,
  statement_timeout: 3000,
  ...(process.env.ADMIN_PG_SSL === 'require'
    ? { ssl: { rejectUnauthorized: true } }
    : {}),
}) : undefined;
securityPool?.on('error', () => console.error('[admin] security_storage_connection_failed'));
if (!securityPool) console.warn('[admin] security_monitoring_not_configured');
const securityMonitor = securityPool
  ? new OperationalMonitor(securityPool)
  : undefined;
const service = new AdminService({ finance, identity });
const auth = createAdminAuth({
  username: process.env.ADMIN_USERNAME,
  passwordHash: process.env.ADMIN_PASSWORD_HASH,
  accounts: process.env.ADMIN_ACCOUNTS_JSON
    ? JSON.parse(process.env.ADMIN_ACCOUNTS_JSON)
    : undefined,
});
const port = Number(process.env.ADMIN_PORT ?? 3010);
if (!Number.isInteger(port) || port < 1 || port > 65535)
  throw new Error('Invalid ADMIN_PORT');
const server = createServer(
  createAdminHandler({
    service,
    auth,
    securityMonitor,
    origin: process.env.ADMIN_ORIGIN,
    environmentLabel: process.env.ADMIN_ENV_LABEL,
  }),
);
server.requestTimeout = 15000;
server.headersTimeout = 10000;
server.maxHeadersCount = 40;
server.listen(port, process.env.ADMIN_BIND_HOST ?? '127.0.0.1', () =>
  console.log(`Maqwati administrative service listening on ${port}`),
);
for (const signal of ['SIGINT', 'SIGTERM'])
  process.on(signal, () => {
    server.close(async () => {
      await Promise.all([finance.end(), identity.end(), securityPool?.end()]);
      process.exit(0);
    });
  });
