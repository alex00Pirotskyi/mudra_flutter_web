import { spawnSync } from 'node:child_process';
import { existsSync,readFileSync,mkdirSync,writeFileSync,rmSync,statSync } from 'node:fs';
import { createHash } from 'node:crypto';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { stagePrivateUi } from './private-ui.mjs';
import { privateUiAccounts } from './private-ui-accounts.mjs';
const root=dirname(dirname(fileURLToPath(import.meta.url))),relay=join(root,'relay');
if(!existsSync(join(root,'web','build','web','index.html'))){console.error('Flutter Web assets missing. Run make web first.');process.exit(1);}
if(!existsSync(join(relay,'node_modules','wrangler','package.json'))){console.error('Wrangler missing. Run make relay-deps first.');process.exit(1);}
const git=spawnSync('git',['rev-parse','HEAD'],{cwd:root,encoding:'utf8'});
const revision=(git.stdout||'').trim();
if(git.status!==0||!/^[a-f0-9]{40}$/.test(revision)){console.error('Cannot identify the deployed source revision.');process.exit(1);}
const tracked=spawnSync('git',['status','--porcelain','--untracked-files=no'],{cwd:root,encoding:'utf8'});
if(tracked.status!==0||tracked.stdout.trim()){console.error('Commit tracked source changes before deploying a versioned installer.');process.exit(1);}
console.log('Mudra Web / bridge revision: '+revision);
// Ask for approved existing account(s) before an expensive native build.
const allowedAccounts=process.argv.includes('--private-ui')?await privateUiAccounts(root):'none';
const staged=join(root,'web','build','web','_bridge_installers');
rmSync(staged,{recursive:true,force:true});
let localHash='none';
if(process.platform==='win32'&&process.argv.includes('--local-windows')){
  const signed=spawnSync('powershell.exe',['-NoProfile','-NonInteractive','-File',join(root,'installer','build-local-windows.ps1'),'-Revision',revision],{cwd:root,stdio:'inherit',env:process.env});
  if(signed.error)throw signed.error;
  if(signed.status!==0){console.error('Local Windows installer build/signing failed. No deployment made.');process.exit(signed.status??1);}
  const current=spawnSync('git',['rev-parse','HEAD'],{cwd:root,encoding:'utf8'});
  const clean=spawnSync('git',['status','--porcelain','--untracked-files=no'],{cwd:root,encoding:'utf8'});
  if(current.status!==0||current.stdout.trim()!==revision||clean.status!==0||clean.stdout.trim()){console.error('Source changed during build; refusing mismatched deployment.');process.exit(1);}
  const file=join(root,'dist','MudraBridgeSetup.exe');
  if(!existsSync(file)||statSync(file).size===0||statSync(file).size>25*1024*1024){console.error('Installer is missing or exceeds the 25 MiB Workers asset limit.');process.exit(1);}
  const bytes=readFileSync(file);
  if(bytes[0]!==0x4d||bytes[1]!==0x5a){console.error('Installer is not a Windows executable.');process.exit(1);}
  localHash=createHash('sha256').update(bytes).digest('hex');
  const filename='MudraBridgeSetup-test-signed-'+revision.slice(0,12)+'-'+localHash.slice(0,12)+'.exe';
  const target=join(staged,revision,localHash);
  mkdirSync(target,{recursive:true});
  writeFileSync(join(target,filename),bytes);
  console.log('Staged signed installer: '+filename+' (SHA-256 '+localHash+')');
}
let privateUi={revision:'none'};
const lab=join(root,'web','build','web','lab');
if(process.argv.includes('--private-ui')){
  privateUi=stagePrivateUi(root);
}else{
  rmSync(lab,{recursive:true,force:true});
}
const finalRevision=spawnSync('git',['rev-parse','HEAD'],{cwd:root,encoding:'utf8'});
const finalClean=spawnSync('git',['status','--porcelain','--untracked-files=no'],{cwd:root,encoding:'utf8'});
if(finalRevision.status!==0||finalRevision.stdout.trim()!==revision||finalClean.status!==0||finalClean.stdout.trim()){console.error('Source changed during deployment build.');process.exit(1);}
const result=spawnSync('npm',['run','deploy','--','--var','BRIDGE_REVISION:'+revision,'--var','BRIDGE_LOCAL_WINDOWS_SHA256:'+localHash,'--var','PRIVATE_UI_ACCOUNT_IDS:'+allowedAccounts,'--var','PRIVATE_UI_REVISION:'+privateUi.revision],{cwd:relay,stdio:'inherit',env:process.env,shell:process.platform==='win32'});
if(result.error)throw result.error;
process.exitCode=result.status??1;
