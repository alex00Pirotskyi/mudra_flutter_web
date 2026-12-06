import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {canonicalPath,privatePath,codeMatches,issuePermit,validPermit,handlePrivateUi} from '../src/private-ui.mjs';
const code='a'.repeat(64),hash=createHash('sha256').update(code).digest('hex'),session='account.session.secret',rev='b'.repeat(40);
const env={PRIVATE_UI_ACCESS_SHA256:hash,PRIVATE_UI_REVISION:rev,ASSETS:{fetch:async()=>new Response('private asset',{headers:{'Cache-Control':'public,max-age=3600'}})}};
const request=(path,init={})=>new Request('https://mudra.example'+path,init);
const context=(permit,verify=true)=>({session,permit,verifySession:async()=>verify});
test('private path aliases are gated or rejected',()=>{
  for(const p of ['/lab','/lab/main.dart.js','/%6cab/main.dart.js','/LAB/assets/a'])assert.equal(privatePath(canonicalPath(p)),true);
  for(const p of ['//lab/a','/lab%2f%2e%2e/a','/%256cab/a','/x%5clab/a','/x/%00a'])assert.equal(canonicalPath(p),null);
});
test('access code and session-bound permit reject wrong session, key or expired time',()=>{
  assert.equal(codeMatches(code,hash),true);
  assert.equal(codeMatches('b'.repeat(64),hash),false);
  const now=1_800_000_000_000,p=issuePermit(session,hash,now);
  assert.equal(validPermit(p,session,hash,now),true);
  assert.equal(validPermit(p,'another',hash,now),false);
  assert.equal(validPermit(p,session,'f'.repeat(64),now),false);
  assert.equal(validPermit(p,session,hash,now+91*24*60*60*1000),false);
});
test('every private asset is denied until both account and permit are valid',async()=>{
  const path='/lab/main.dart.js';
  assert.equal((await handlePrivateUi(request(path),env,context(null))).status,403);
  const permit=issuePermit(session,hash);
  assert.equal((await handlePrivateUi(request(path),env,context(permit,false))).status,401);
  const r=await handlePrivateUi(request(path),env,context(permit));
  assert.equal(await r.text(),'private asset');
  assert.equal(r.headers.get('Cache-Control'),'private, no-store');
});
test('private activation is same-origin and requires correct code',async()=>{
  const path='/auth/private-ui';
  const init={method:'POST',headers:{'Origin':'https://mudra.example','Content-Type':'application/x-www-form-urlencoded'},body:'code='+code};
  const r=await handlePrivateUi(request(path,init),env,context(null));
  assert.equal(r.status,303);assert.equal(r.headers.get('Location'),'/lab/');
  assert.match(r.headers.get('Set-Cookie'),/__Host-mudra_private_ui=.*HttpOnly; Secure; SameSite=Strict/);
  assert.equal((await handlePrivateUi(request(path,{...init,body:'code=bad'}),env,context(null))).status,403);
  assert.equal((await handlePrivateUi(request(path,{...init,headers:{...init.headers,Origin:'https://other.example'}}),env,context(null))).status,403);
});

test('expired account on private entry returns to login, not a public asset',async()=>{
  const r=await handlePrivateUi(request('/lab/'),env,context(null,false));
  assert.equal(r.status,303);assert.equal(r.headers.get('Location'),'/');
});
