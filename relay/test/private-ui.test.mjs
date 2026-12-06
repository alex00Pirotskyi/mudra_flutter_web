import test from 'node:test';
import assert from 'node:assert/strict';
import {canonicalPath,privatePath,approvedAccount,privateUiAllowed,privateUiStatus,strongPrivatePassword,handlePrivateUi} from '../src/private-ui.mjs';
const uid='a'.repeat(64),other='c'.repeat(64),session='account.session.secret',rev='b'.repeat(40);
const env={PRIVATE_UI_ACCOUNT_IDS:uid,PRIVATE_UI_REVISION:rev,ASSETS:{fetch:async()=>new Response('private asset',{headers:{'Cache-Control':'public,max-age=3600'}})}};
const request=(path,init={})=>new Request('https://mudra.example'+path,init);
const context=(account=uid,strong=true)=>({session,verifySession:async()=>account?{uid:account,strong}:null});
test('private path aliases are gated or rejected',()=>{
  for(const p of ['/lab','/lab/main.dart.js','/%6cab/main.dart.js','/LAB/assets/a'])assert.equal(privatePath(canonicalPath(p)),true);
  for(const p of ['//lab/a','/lab%2f%2e%2e/a','/%256cab/a','/x%5clab/a','/x/%00a'])assert.equal(canonicalPath(p),null);
});
test('approved accounts require a current strong-password session; old activation code is irrelevant',()=>{
  assert.equal(approvedAccount(env,uid),true);
  assert.equal(approvedAccount(env,other),false);
  assert.equal(approvedAccount({...env,PRIVATE_UI_ACCOUNT_IDS:uid+','+other},other),true);
  assert.equal(approvedAccount({...env,PRIVATE_UI_ACCOUNT_IDS:'none'},uid),false);
  assert.equal(privateUiAllowed(env,uid,true),true);
  assert.equal(privateUiAllowed(env,uid,false),false);
  assert.equal(privateUiAllowed(env,uid,undefined),false);
  assert.equal(privateUiAllowed(env,other,true),false);
  assert.equal(privateUiStatus(env,uid,true).privateUiNotice,null);
  assert.match(privateUiStatus(env,uid,false).privateUiNotice,/15 characters/);
  assert.equal(strongPrivatePassword('x'.repeat(14)),false);
  assert.equal(strongPrivatePassword('x'.repeat(15)),true);
});
test('private UI and assets open directly with approved login, no extra code or permit',async()=>{
  const r=await handlePrivateUi(request('/lab/'),env,context());
  assert.equal(r.status,200);assert.equal(await r.text(),'private asset');
  const asset=await handlePrivateUi(request('/lab/main.dart.js'),env,context());
  assert.equal(asset.status,200);assert.equal(asset.headers.get('Cache-Control'),'private, no-store');
});
test('unauthenticated, unapproved and weak sessions cannot download private assets',async()=>{
  const path='/lab/main.dart.js';
  assert.equal((await handlePrivateUi(request(path),env,context(null))).status,401);
  assert.equal((await handlePrivateUi(request(path),env,context(other))).status,403);
  assert.equal((await handlePrivateUi(request(path),env,context(uid,false))).status,403);
  assert.equal((await handlePrivateUi(request(path),{...env,PRIVATE_UI_ACCOUNT_IDS:'none'},context())).status,404);
});
test('private entry redirects expired sessions to login and unapproved sessions to account setup',async()=>{
  const expired=await handlePrivateUi(request('/lab/'),env,context(null));
  assert.equal(expired.status,303);assert.equal(expired.headers.get('Location'),'/');
  const denied=await handlePrivateUi(request('/lab/'),env,context(other));
  assert.equal(denied.status,303);assert.equal(denied.headers.get('Location'),'/?account=1');
});
