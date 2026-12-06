import test from 'node:test';
import assert from 'node:assert/strict';
import {enabled,canonicalPath,privatePath,handlePrivateUi} from '../src/private-ui.mjs';

const rev='b'.repeat(40);
const env={PRIVATE_UI_REVISION:rev,ASSETS:{fetch:async()=>new Response('application asset',{headers:{'Cache-Control':'public,max-age=3600'}})}};
const request=(path,init={})=>new Request('https://mudra.example'+path,init);
const context=(session='account.session.secret',verified=true)=>({session,verifySession:async()=>verified});

test('application path aliases are gated or rejected',()=>{
  for(const p of ['/lab','/lab/main.dart.js','/%6cab/main.dart.js','/LAB/assets/a'])assert.equal(privatePath(canonicalPath(p)),true);
  for(const p of ['//lab/a','/lab%2f%2e%2e/a','/%256cab/a','/x%5clab/a','/x/%00a'])assert.equal(canonicalPath(p),null);
});
test('deployment requires only a pinned UI revision; legacy allowlists do not matter',()=>{
  assert.equal(enabled(env),true);
  assert.equal(enabled({...env,PRIVATE_UI_ACCOUNT_IDS:'none',PRIVATE_UI_ACCESS_SHA256:'none'}),true);
  assert.equal(enabled({...env,PRIVATE_UI_REVISION:'none'}),false);
});
test('any authenticated account, including newly registered accounts, opens the same application',async()=>{
  for(const session of ['existing.account.session','new.account.session']){
    const r=await handlePrivateUi(request('/lab/'),env,context(session));
    assert.equal(r.status,200);assert.equal(await r.text(),'application asset');
    const asset=await handlePrivateUi(request('/lab/main.dart.js'),env,context(session));
    assert.equal(asset.status,200);assert.equal(asset.headers.get('Cache-Control'),'private, no-store');
  }
});
test('unauthenticated or expired sessions cannot download application assets',async()=>{
  const path='/lab/main.dart.js';
  assert.equal((await handlePrivateUi(request(path),env,context(null))).status,401);
  assert.equal((await handlePrivateUi(request(path),env,context('expired',false))).status,401);
  assert.equal((await handlePrivateUi(request(path),{...env,PRIVATE_UI_REVISION:'none'},context())).status,404);
});
test('expired entry redirects to login, and authenticated entry opens directly',async()=>{
  const expired=await handlePrivateUi(request('/lab/'),env,context('expired',false));
  assert.equal(expired.status,303);assert.equal(expired.headers.get('Location'),'/');
  const direct=await handlePrivateUi(request('/lab'),env,context());
  assert.equal(direct.status,303);assert.equal(direct.headers.get('Location'),'/lab/');
  assert.equal((await handlePrivateUi(request('/lab/',{method:'POST'}),env,context())).status,405);
});
