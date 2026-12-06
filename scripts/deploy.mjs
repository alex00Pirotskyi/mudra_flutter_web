import { spawnSync } from 'node:child_process';
import { existsSync, mkdtempSync, writeFileSync, rmSync } from 'node:fs';
import { dirname, join, relative } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = dirname(dirname(fileURLToPath(import.meta.url)));
const relay = join(root, 'relay');
const required = ['MUDRA_FIREBASE_CONFIG'];
const missing = required.filter(key => !process.env[key]?.trim());
if (missing.length) {
  console.error('Missing configuration: ' + missing.join(', ') + '. See relay/.deploy.env.example.');
  process.exit(1);
}
let config;
try{
  const {firebaseConfig}=await import('../relay/src/firebase-auth.mjs');
  config=firebaseConfig(process.env.MUDRA_FIREBASE_CONFIG);
}catch{
  console.error('MUDRA_FIREBASE_CONFIG must be the Firebase web app config as JSON, not a service account.');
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
  FIREBASE_WEB_CONFIG: JSON.stringify(config),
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
