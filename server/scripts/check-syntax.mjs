import { readdirSync } from 'node:fs';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

// Include every service, not just the finance entry point.
const root = new URL('../src/', import.meta.url);
for (const file of readdirSync(root).filter(name => name.endsWith('.mjs')).sort()) {
  const result = spawnSync(process.execPath, ['--check', fileURLToPath(new URL(file, root))], {
    stdio: 'inherit',
  });
  if (result.status !== 0) process.exit(result.status ?? 1);
}
