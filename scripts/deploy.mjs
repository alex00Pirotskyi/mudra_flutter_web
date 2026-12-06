import { spawnSync } from 'node:child_process';
import { existsSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
const root=dirname(dirname(fileURLToPath(import.meta.url))),relay=join(root,'relay');
if(!existsSync(join(root,'web','build','web','index.html'))){console.error('Flutter Web assets missing. Run make web first.');process.exit(1);}
if(!existsSync(join(relay,'node_modules','wrangler','package.json'))){console.error('Wrangler missing. Run make relay-deps first.');process.exit(1);}
const result=spawnSync('npm',['run','deploy'],{cwd:relay,stdio:'inherit',env:process.env,shell:process.platform==='win32'});
if(result.error)throw result.error;
process.exitCode=result.status??1;
