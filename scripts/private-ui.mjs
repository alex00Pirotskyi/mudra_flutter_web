import {spawnSync} from 'node:child_process';
import {createHash,randomBytes} from 'node:crypto';
import {existsSync,readFileSync,writeFileSync,rmSync,cpSync,readdirSync,statSync,mkdtempSync} from 'node:fs';
import {join} from 'node:path';

const revision='500dac9398e11bca9eddde8a9a1fe8ca7819ca69';
const repo='https://github.com/alex00Pirotskyi/MudraFlutter.git';
function run(program,args,cwd,capture=false){
  const result=spawnSync(program,args,{cwd,encoding:'utf8',stdio:capture?'pipe':'inherit',shell:process.platform==='win32'&&program==='flutter'});
  if(result.error)throw result.error;
  if(result.status!==0)throw Error(program+' failed. Check your local Git/Flutter access; no private app was deployed.');
  return (result.stdout||'').trim();
}
// Reuse the private clone only as a Git object cache. Its checked-out files,
// index and working tree are never used as build inputs or modified.
export function withPinnedCheckout(root,cache,commit,build){
  if(!/^[a-f0-9]{40}$/.test(commit))throw Error('Invalid pinned source revision');
  const worktree=mkdtempSync(join(root,'.private-mudra-build-'));
  let added=false;
  try{
    run('git',['worktree','add','--detach',worktree,commit],cache);
    added=true;
    if(run('git',['rev-parse','HEAD'],worktree,true)!==commit)throw Error('Unexpected private UI revision');
    return build(worktree);
  }finally{
    if(added){
      try{run('git',['worktree','remove','--force',worktree],cache);}
      catch(_){console.warn('Could not clean the temporary private build worktree: '+worktree);}
    }else{
      // Only remove the empty scratch directory created by this invocation.
      try{rmSync(worktree,{recursive:false,force:true});}
      catch(_){console.warn('Temporary private build checkout creation failed: '+worktree);}
    }
  }
}
function checkFiles(dir){
  for(const e of readdirSync(dir,{withFileTypes:true})){
    const p=join(dir,e.name);
    if(e.isSymbolicLink())throw Error('Unexpected symlink in private web build');
    if(e.isDirectory()){checkFiles(p);continue;}
    if(/\.(?:map|symbols|info\.json)$/.test(e.name)||e.name==='flutter_service_worker.js'){
      rmSync(p);continue;
    }
    if(statSync(p).size>25*1024*1024)throw Error('Private web asset exceeds Cloudflare per-file limit: '+e.name);
  }
}
export function stagePrivateUi(root){
  const checkout=join(root,'.private-mudra-ui');
  const output=join(root,'web','build','web','lab');
  const file=join(root,'relay','.private-ui-access');
  rmSync(output,{recursive:true,force:true});
  if(!existsSync(join(checkout,'.git'))){
    console.log('Fetching private MudraFlutter UI using your existing Git credentials.');
    run('git',['clone','--single-branch','--branch','feature/remote-web',repo,checkout],root);
  }
  if(run('git',['remote','get-url','origin'],checkout,true)!==repo)throw Error('Unexpected private UI checkout origin');
  // A previous Flutter run may have changed generated files in this cache.
  // Use the Git object directly, regardless of its current branch or changes.
  const present=spawnSync('git',['cat-file','-e',revision+'^{commit}'],{cwd:checkout,stdio:'ignore'});
  if(present.error)throw present.error;
  if(present.status!==0)run('git',['fetch','origin','feature/remote-web'],checkout);
  console.log('Building original MudraFlutter UI at '+revision.slice(0,12)+' in a fresh isolated checkout.');
  withPinnedCheckout(root,checkout,revision,worktree=>{
    if(!existsSync(join(worktree,'lib','main_remote.dart')))throw Error('Pinned private UI entrypoint missing');
    run('flutter',['pub','get'],worktree);
    run('flutter',['build','web','--release','--target','lib/main_remote.dart','--base-href','/lab/','--pwa-strategy=none','--dart-define=APP_FLAVOR=release','--dart-define=ENABLE_DEVICE_EMULATOR=false'],worktree);
    const built=join(worktree,'build','web');
    if(!existsSync(join(built,'index.html')))throw Error('Private app build missing');
    cpSync(built,output,{recursive:true});
    checkFiles(output);
  });
  // Keep source checkout, access code and private keys out of deployed assets.
  if(!existsSync(file))writeFileSync(file,randomBytes(32).toString('hex')+'\n',{mode:0o600,flag:'wx'});
  const code=readFileSync(file,'utf8').trim();
  if(!/^[a-f0-9]{64}$/.test(code))throw Error('Invalid private UI access code file');
  console.log('Private workspace staged. Your one-time browser access code is stored locally in relay/.private-ui-access (keep it private).');
  return {hash:createHash('sha256').update(code).digest('hex'),revision};
}
