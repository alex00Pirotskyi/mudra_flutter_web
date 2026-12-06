import test from 'node:test';
import assert from 'node:assert/strict';
import {spawnSync} from 'node:child_process';
import {mkdtempSync,mkdirSync,readFileSync,writeFileSync,readdirSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {withPinnedCheckout} from '../../scripts/private-ui.mjs';

function git(cwd,...args){
  const r=spawnSync('git',args,{cwd,encoding:'utf8'});
  if(r.error)throw r.error;
  assert.equal(r.status,0,r.stderr);
  return r.stdout.trim();
}
function fixture(t){
  const root=mkdtempSync(join(tmpdir(),'mudra-build-test-')),cache=join(root,'cache');
  t.after(()=>rmSync(root,{recursive:true,force:true}));
  mkdirSync(cache);
  git(cache,'init','-q');
  git(cache,'config','user.name','Test');
  git(cache,'config','user.email','test@example.invalid');
  mkdirSync(join(cache,'lib'));
  writeFileSync(join(cache,'lib','main.dart'),'original source\n');
  writeFileSync(join(cache,'pubspec.lock'),'pinned dependencies\n');
  git(cache,'add','.');
  git(cache,'commit','-qm','Pinned source');
  const revision=git(cache,'rev-parse','HEAD');
  // Simulate both Flutter-generated changes and real user edits, including staged files.
  writeFileSync(join(cache,'pubspec.lock'),'generated dependencies\n');
  writeFileSync(join(cache,'lib','main.dart'),'local source change\n');
  git(cache,'add','lib/main.dart');
  writeFileSync(join(cache,'local-only.txt'),'preserve this\n');
  const status=git(cache,'status','--porcelain'), index=git(cache,'diff','--cached'), diff=git(cache,'diff');
  return {root,cache,revision,assertPreserved(){
    assert.equal(git(cache,'rev-parse','HEAD'),revision);
    assert.equal(git(cache,'status','--porcelain'),status);
    assert.equal(git(cache,'diff','--cached'),index);
    assert.equal(git(cache,'diff'),diff);
    assert.equal(readFileSync(join(cache,'local-only.txt'),'utf8'),'preserve this\n');
    assert.equal(readdirSync(root).filter(n=>n.startsWith('.private-mudra-build-')).length,0);
    assert.equal(git(cache,'worktree','list','--porcelain').split('\n').filter(l=>l.startsWith('worktree ')).length,1);
  }};
}
test('build uses pinned files and preserves dirty cache across repeat deployments',t=>{
  const f=fixture(t);
  for(let i=0;i<2;i++){
    const result=withPinnedCheckout(f.root,f.cache,f.revision,checkout=>{
      assert.equal(git(checkout,'rev-parse','HEAD'),f.revision);
      assert.equal(readFileSync(join(checkout,'lib','main.dart'),'utf8').trim(),'original source');
      assert.equal(readFileSync(join(checkout,'pubspec.lock'),'utf8').trim(),'pinned dependencies');
      writeFileSync(join(checkout,'pubspec.lock'),'Flutter generated change');
      return 'built';
    });
    assert.equal(result,'built');
    f.assertPreserved();
  }
});
test('failed build leaves cache edits intact and removes only generated scratch checkout',t=>{
  const f=fixture(t);
  assert.throws(()=>withPinnedCheckout(f.root,f.cache,f.revision,checkout=>{
    writeFileSync(join(checkout,'lib','main.dart'),'temporary build mutation');
    throw Error('simulated compile failure');
  }),/simulated compile failure/);
  f.assertPreserved();
});
