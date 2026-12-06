import { scrypt, randomBytes, timingSafeEqual, createHash } from 'node:crypto';
import { Buffer } from 'node:buffer';
export const randomSecret = () => randomBytes(32).toString('hex');
export const sha256 = value => createHash('sha256').update(value).digest('hex');
export function normalizeEmail(value) {
  if(typeof value!=='string')return null;
  const email=value.trim().toLowerCase();
  return email.length<=254 && /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) ? email : null;
}
export const validPassword = value => typeof value==='string' && value.length>=12 && Buffer.byteLength(value,'utf8')<=256;
export const validRecovery = value => typeof value==='string' && /^[a-f0-9]{64}$/i.test(value);
export const accountId = email => sha256('mudra-password-v1\n'+email);
export function equalHex(a,b){
  if(typeof a!=='string'||typeof b!=='string'||!/^[a-f0-9]{64}$/.test(a)||!/^[a-f0-9]{64}$/.test(b))return false;
  return timingSafeEqual(Buffer.from(a,'hex'),Buffer.from(b,'hex'));
}
// OWASP scrypt alternative parameters (32 MiB, p=3); bounded memory.
export function derivePassword(password,salt){
  return new Promise((resolve,reject)=>scrypt(password,Buffer.from(salt,'hex'),32,
    {N:32768,r:8,p:3,maxmem:64*1024*1024},(err,key)=>err?reject(err):resolve(key.toString('hex'))));
}
export async function hashPassword(password){
  if(!validPassword(password))throw Error('Use at least 12 characters (maximum 256 UTF-8 bytes)');
  const salt=randomBytes(16).toString('hex');
  return {algorithm:'scrypt-v1',salt,hash:await derivePassword(password,salt)};
}
export async function verifyPassword(password,record){
  if(!validPassword(password))return false;
  // Dummy derivation on missing account keeps login work comparable.
  const valid=record?.algorithm==='scrypt-v1'&&/^[a-f0-9]{32}$/.test(record.salt);
  const actual=await derivePassword(password,valid?record.salt:'0'.repeat(32));
  return valid&&equalHex(actual,record.hash);
}
export function consumeLimit(previous,now,limit,windowMs){
  const old=previous&&previous.until>now?previous:{count:0,until:now+windowMs};
  if(old.count>=limit)return {allowed:false,record:old};
  return {allowed:true,record:{count:old.count+1,until:old.until}};
}
