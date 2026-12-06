import test from 'node:test';
import assert from 'node:assert/strict';
import { SignJWT, generateKeyPair, exportJWK, createLocalJWKSet } from 'jose';
import { accessConfig, verifyAccessToken } from '../src/access-auth.mjs';

const config=accessConfig('https://mudra-test.cloudflareaccess.com','a'.repeat(64));
const { privateKey, publicKey }=await generateKeyPair('RS256',{extractable:true});
const jwk=await exportJWK(publicKey);jwk.kid='test';
const keys=createLocalJWKSet({keys:[jwk]});
async function signed(overrides={}) {
  return new SignJWT({email:'user@example.com',type:'app',...overrides})
    .setProtectedHeader({alg:'RS256',kid:'test'})
    .setIssuer(config.issuer).setAudience(config.audience)
    .setSubject('stable-user-id').setIssuedAt()
    .setExpirationTime('10m').sign(privateKey);
}
test('valid signed application token identifies the email user',async()=>{
  const u=await verifyAccessToken(await signed(),config,keys);
  assert.equal(u.email,'user@example.com');assert.equal(u.subject,'stable-user-id');
});
test('reject missing email, wrong token type, wrong audience, wrong issuer and invalid signature',async()=>{
  await assert.rejects(verifyAccessToken(await signed({email:undefined}),config,keys));
  await assert.rejects(verifyAccessToken(await signed({type:'org'}),config,keys));
  const token=await signed();
  await assert.rejects(verifyAccessToken(token,{...config,audience:'b'.repeat(64)},keys));
  await assert.rejects(verifyAccessToken(token,{...config,issuer:'https://other.cloudflareaccess.com'},keys));
  await assert.rejects(verifyAccessToken(token.slice(0,token.lastIndexOf('.')+1)+'AAAA',config,keys));
  await assert.rejects(verifyAccessToken('',config,keys));
});
test('reject expired token',async()=>{
  const token=await new SignJWT({email:'user@example.com',type:'app'}).setProtectedHeader({alg:'RS256',kid:'test'})
    .setIssuer(config.issuer).setAudience(config.audience).setSubject('stable-user-id')
    .setIssuedAt(Math.floor(Date.now()/1000)-600).setExpirationTime(Math.floor(Date.now()/1000)-30).sign(privateKey);
  await assert.rejects(verifyAccessToken(token,config,keys));
});
test('configuration fails closed',()=>{
  assert.throws(()=>accessConfig('https://untrusted.example','a'.repeat(64)));
  assert.throws(()=>accessConfig(config.issuer,''));
});
