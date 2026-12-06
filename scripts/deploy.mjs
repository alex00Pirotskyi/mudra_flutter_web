import { spawnSync } from 'node:child_process';
import { existsSync, mkdtempSync, writeFileSync, rmSync } from 'node:fs';
import { dirname, join, relative } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = dirname(dirname(fileURLToPath(import.meta.url)));
const relay = join(root, 'relay');
const required = ['MUDRA_OAUTH_CLIENT_ID', 'MUDRA_OAUTH_CLIENT_SECRET', 'MUDRA_ALLOWED_GITHUB_IDS'];
const missing = required.filter(key => !process.env[key]?.trim());
if (missing.length) {
  console.error('Missing configuration: ' + missing.join(', ') + '. See relay/.deploy.env.example.');
  process.exit(1);
}
const allowlist = process.env.MUDRA_ALLOWED_GITHUB_IDS.trim();
if (!/^\d+(\s*,\s*\d+)*$/.test(allowlist)) {
  console.error('MUDRA_ALLOWED_GITHUB_IDS must be a comma-separated list of numeric GitHub user IDs.');
  process.exit(1);
}
if (!existsSync(join(root, 'web', 'build', 'web', 'index.html'))) {
  console.error('Flutter Web assets missing. Run make web first.');
  process.exit(1);
}
if (!existsSync(join(relay, 'node_modules', 'wrangler', 'package.json'))) {
  console.error('Wrangler missing. Run make relay-deps first.');
  process.exit(1);
}
const values = {
  GITHUB_CLIENT_ID: process.env.MUDRA_OAUTH_CLIENT_ID.trim(),
  GITHUB_CLIENT_SECRET: process.env.MUDRA_OAUTH_CLIENT_SECRET.trim(),
  GITHUB_ALLOWED_IDS: allowlist,
};
const childEnv = { ...process.env };
for (const key of required) delete childEnv[key];

const temp = mkdtempSync(join(relay, '.deploy-tmp-'));
try {
  const path = join(temp, 'secrets.json');
  writeFileSync(path, JSON.stringify(values), { mode: 0o600, flag: 'wx' });
  // All arguments are fixed or a generated relative path. No credentials appear in argv.
  const result = spawnSync('npm', ['run', 'deploy', '--', '--secrets-file', relative(relay, path)], {
    cwd: relay, env: childEnv, stdio: 'inherit', shell: process.platform === 'win32',
  });
  if (result.error) throw result.error;
  process.exitCode = result.status ?? 1;
} finally {
  rmSync(temp, { recursive: true, force: true });
}
