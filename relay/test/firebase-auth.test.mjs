import test from 'node:test';
import assert from 'node:assert/strict';
import { SignJWT, generateKeyPair } from 'jose';
import {firebaseConfig,verifyFirebaseToken} from '../src/firebase-auth.mjs';
const config=firebaseConfig({apiKey:'AIzaexample',authDomain:'mudra-test.firebaseapp.com',projectId:'mudra-test',appId:'1:123:web:abcd',messagingSenderId:'123',private_key:'not returned'});
const {privateKey,publicKey}=await generateKeyPair('RS256');
async function signed(overrides={},opts={}){
  const now=Math.floor(Date.now()/1000);
  return new SignJWT({email:'user@example.com',email_verified:true,firebase:{sign_in_provider:'password'},auth_time:now,...overrides})
    .setProtectedHeader({alg:'RS256',kid:'test'})
    .setIssuer(opts.issuer||'https://securetoken.google.com/mudra-test').setAudience(opts.audience||'mudra-test')
    .setSubject(opts.sub??'uid123').setIssuedAt(now).setExpirationTime(opts.exp??now+600).sign(privateKey);
}
test('configuration is validated and private keys never returned',()=>{
  assert.equal(config.projectId,'mudra-test');assert.equal(config.private_key,undefined);
  assert.throws(()=>firebaseConfig({}));assert.throws(()=>firebaseConfig({...config,projectId:'bad /'}));
});
test('accept verified email/password and Google Firebase ID tokens',async()=>{
  assert.equal((await verifyFirebaseToken(await signed(),config,publicKey)).subject,'uid123');
  assert.equal((await verifyFirebaseToken(await signed({firebase:{sign_in_provider:'google.com'}}),config,publicKey)).email,'user@example.com');
});
test('reject wrong audience, issuer, unverified email, unsupported provider, bad signature and expired token',async()=>{
  const now=Math.floor(Date.now()/1000);
  for(const tok of [await signed({}, {audience:'other-project'}),await signed({}, {issuer:'https://accounts.google.com'}),await signed({email_verified:false}),await signed({firebase:{sign_in_provider:'anonymous'}}),await signed({}, {exp:now-60}),await signed({auth_time:now+120})]){
    await assert.rejects(verifyFirebaseToken(tok,config,publicKey));
  }
  const token=await signed();
  await assert.rejects(verifyFirebaseToken(token.slice(0,token.lastIndexOf('.')+1)+'AAAA',config,publicKey));
});
