import { spawnSync } from 'node:child_process';
import { existsSync, mkdtempSync, writeFileSync, rmSync } from 'node:fs';
import { dirname, join, relative } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = dirname(dirname(fileURLToPath(import.meta.url)));
const relay = join(root, 'relay');
const required = ['MUDRA_ACCESS_TEAM_DOMAIN', 'MUDRA_ACCESS_AUD'];
const missing = required.filter(key => !process.env[key]?.trim());
if (missing.length) {
  console.error('Missing configuration: ' + missing.join(', ') + '. See relay/.deploy.env.example.');
  process.exit(1);
}
const team = process.env.MUDRA_ACCESS_TEAM_DOMAIN.trim().replace(/\/$/, '');
const aud = process.env.MUDRA_ACCESS_AUD.trim();
if (!/^https:\/\/[a-z0-9](?:[a-z0-9-]*[a-z0-9])?\.cloudflareaccess\.com$/i.test(team) || !/^[a-f0-9]{64}$/i.test(aud)) {
  console.error('Expected https://YOUR-TEAM.cloudflareaccess.com and a 64-character Access AUD tag.');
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
  ACCESS_TEAM_DOMAIN: team,
  ACCESS_AUD: aud,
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
