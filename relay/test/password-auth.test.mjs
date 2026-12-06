import test from 'node:test';
import assert from 'node:assert/strict';
import {normalizeEmail,validPassword,validRecovery,accountId,hashPassword,verifyPassword,randomSecret,equalHex,sha256,consumeLimit} from '../src/password-auth.mjs';
test('valid email and password policy',()=>{
  assert.equal(normalizeEmail(' A@Example.COM '),'a@example.com');
  assert.equal(normalizeEmail('bad'),null);
  assert.equal(validPassword(''),false);
  assert.equal(validPassword('a'),true);
  assert.equal(validPassword('short'),true);
  assert.equal(validPassword('x'.repeat(257)),false);
  assert.equal(validPassword('a secure phrase!'),true);
  assert.equal(accountId('a@example.com'),accountId('a@example.com'));
  assert.notEqual(accountId('a@example.com'),accountId('b@example.com'));
});
test('salted password derivation, login and recovery',async()=>{
  const password='a',a=await hashPassword(password),b=await hashPassword(password);
  assert.notEqual(a.salt,b.salt);assert.notEqual(a.hash,b.hash);
  assert.equal(await verifyPassword(password,a),true);
  assert.equal(await verifyPassword('wrong-password-12',a),false);
  assert.equal(await verifyPassword(password,undefined),false);
  const recovery=randomSecret();assert.equal(validRecovery(recovery),true);
  assert.equal(equalHex(sha256(recovery),sha256(recovery)),true);
  assert.equal(equalHex(sha256(recovery),sha256(randomSecret())),false);
});
test('rate limiter blocks excess attempts until expiry',()=>{
  let state;for(let i=0;i<3;i++){const r=consumeLimit(state,1000,3,1000);assert.equal(r.allowed,true);state=r.record;}
  assert.equal(consumeLimit(state,1500,3,1000).allowed,false);
  assert.equal(consumeLimit(state,2000,3,1000).allowed,true);
});
