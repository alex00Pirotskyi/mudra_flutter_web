import { spawnSync } from 'node:child_process';
import { existsSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
const root=dirname(dirname(fileURLToPath(import.meta.url))),relay=join(root,'relay');
if(!existsSync(join(root,'web','build','web','index.html'))){console.error('Flutter Web assets missing. Run make web first.');process.exit(1);}
if(!existsSync(join(relay,'node_modules','wrangler','package.json'))){console.error('Wrangler missing. Run make relay-deps first.');process.exit(1);}
const git=spawnSync('git',['rev-parse','HEAD'],{cwd:root,encoding:'utf8'});
const revision=(git.stdout||'').trim();
if(git.status!==0||!/^[a-f0-9]{40}$/.test(revision)){console.error('Cannot identify the deployed source revision.');process.exit(1);}
const tracked=spawnSync('git',['status','--porcelain','--untracked-files=no'],{cwd:root,encoding:'utf8'});
if(tracked.status!==0||tracked.stdout.trim()){console.error('Commit tracked source changes before deploying a versioned installer.');process.exit(1);}
console.log('Mudra Web / bridge revision: '+revision);
const result=spawnSync('npm',['run','deploy','--','--var','BRIDGE_REVISION:'+revision],{cwd:relay,stdio:'inherit',env:process.env,shell:process.platform==='win32'});
if(result.error)throw result.error;
process.exitCode=result.status??1;
