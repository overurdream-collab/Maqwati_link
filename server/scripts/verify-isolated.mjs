import { randomUUID } from 'node:crypto';
import { spawnSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { Pool } from 'pg';

// Creates and removes only its own randomly named container. No production URL
// is accepted. DOCKER_HOST may select the local daemon on Windows/Linux/Cloud.
const container = 'maqwati-check-' + randomUUID().slice(0, 8);
const password = randomUUID();
const cwd = new URL('../', import.meta.url);
function run(command, args, options = {}) {
  const result = spawnSync(command, args, { cwd, encoding: 'utf8', maxBuffer: 32 * 1024 * 1024, ...options });
  if (result.error) throw result.error;
  if (result.status !== 0) throw new Error(`${command} failed: ${result.stderr || result.stdout || result.status}`);
  return result.stdout;
}
const docker = (...args) => run('docker', args);
const files = {
  finance: ['001_fin08.sql', '002_fin13_unified_ledger.sql', '003_fin15_amendments.sql',
    '004_fin16_credit_limits.sql', '005_fin17_payment_allocations.sql',
    '006_fin19_approved_movement_integrity.sql', '007_fin20_relationship_binding.sql',
    '011_bookings.sql', '012_storefront.sql'],
  // OTP HTTP tests use the identity test URL; co-location is test-only.
  identity: ['008_p0_identity_accounts.sql', '009_p0_identity_sessions.sql',
    '010_p0_identity_session_devices.sql', '009_fin25_gateway_isolated.sql', '010_fin25_otp_isolated.sql'],
  gateway: ['009_fin25_gateway_isolated.sql', '010_fin25_otp_isolated.sql'],
};
let started = false;
try {
  docker('run', '-d', '--name', container, '-e', `POSTGRES_PASSWORD=${password}`,
    '-p', '127.0.0.1::5432', 'postgres:16-alpine');
  started = true;
  let ready = false;
  for (let attempt = 0; attempt < 60; attempt++) {
    if (spawnSync('docker', ['exec', container, 'pg_isready', '-U', 'postgres'], { stdio: 'ignore' }).status === 0) {
      ready = true; break;
    }
    await new Promise(resolve => setTimeout(resolve, 500));
  }
  if (!ready) throw new Error('Isolated PostgreSQL did not become ready');
  const port = docker('port', container, '5432/tcp').trim().split(':').at(-1);
  if (!/^\d+$/.test(port)) throw new Error('Invalid Docker port');
  const uri = name => `postgres://postgres:${password}@127.0.0.1:${port}/${name}`;
  for (const [database, migrations] of Object.entries(files)) {
    docker('exec', container, 'createdb', '-U', 'postgres', database);
    const pool = new Pool({ connectionString: uri(database) });
    try {
      for (const filename of migrations) await pool.query(readFileSync(new URL('../sql/' + filename, import.meta.url), 'utf8'));
    } finally { await pool.end(); }
  }
  run(process.execPath, ['scripts/check-syntax.mjs'], { stdio: 'inherit' });
  run(process.execPath, ['--test'], { stdio: 'inherit', env: {
    ...process.env, FIN08_TEST_DATABASE_URL: uri('finance'), IDENTITY_CI_DATABASE_URL: uri('identity'),
  } });
  const regression = readFileSync(new URL('../sql/tests/fin19_direct_sql_regression.sql', import.meta.url), 'utf8');
  run('docker', ['exec', '-i', container, 'psql', '-X', '-v', 'ON_ERROR_STOP=1', '-U', 'postgres', '-d', 'finance'], { input: regression });
  run(process.execPath, ['fin25_postgres_integration.mjs'], {
    stdio: 'inherit', env: { ...process.env, DATABASE_URL: uri('gateway') },
  });
  // Exercise a real backup/restore in this disposable environment.
  const backup = docker('exec', container, 'pg_dump', '-U', 'postgres', '--no-owner', 'finance');
  docker('exec', container, 'createdb', '-U', 'postgres', 'restored');
  run('docker', ['exec', '-i', container, 'psql', '-X', '-v', 'ON_ERROR_STOP=1', '-U', 'postgres', '-d', 'restored'], { input: backup });
  const summary = `SELECT merchant_id,customer_id,currency,type,count(*),sum(amount)::text
    FROM financial_movements GROUP BY 1,2,3,4 ORDER BY 1,2,3,4`;
  const totals = database => docker('exec', container, 'psql', '-XAt', '-U', 'postgres', '-d', database, '-c', summary);
  if (totals('finance') !== totals('restored')) throw new Error('Restored ledger totals differ');
  console.log('PASS: isolated integration, direct-SQL integrity, gateway replay and finance backup/restore');
} finally {
  if (started) docker('rm', '-f', container);
}
