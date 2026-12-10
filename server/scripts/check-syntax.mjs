import { readdirSync } from 'node:fs';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

function* sources(directory) {
  for (const entry of readdirSync(directory, { withFileTypes: true })) {
    const path = new URL(entry.name, directory);
    if (entry.isDirectory()) yield* sources(new URL(entry.name + '/', directory));
    else if (entry.name.endsWith('.mjs')) yield fileURLToPath(path);
  }
}
for (const file of [...sources(new URL('../src/', import.meta.url)), fileURLToPath(new URL('../admin/app.js', import.meta.url))]) {
  const result = spawnSync(process.execPath, ['--check', file], { stdio: 'inherit' });
  if (result.status !== 0) process.exit(result.status ?? 1);
}
