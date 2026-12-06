import {existsSync,readFileSync,writeFileSync} from 'node:fs';
import {createHash} from 'node:crypto';
import {join} from 'node:path';
import {createInterface} from 'node:readline/promises';

// Use existing account login identifiers, not email ownership assertions.
// Store only deterministic account IDs in deployment configuration.
export function accountIdsForEmails(raw){
  if(typeof raw!=='string')throw Error('Enter existing Mudra login email(s).');
  const emails=raw.split(',').map(s=>s.trim().toLowerCase()).filter(Boolean);
  if(emails.length<1||emails.length>50||emails.some(email=>email.length>254||!/^([^\s@]+)@([^\s@]+)\.([^\s@]+)$/.test(email)))throw Error('Enter one to fifty existing Mudra login email addresses, separated by commas.');
  return [...new Set(emails.map(email=>createHash('sha256').update('mudra-password-v1\n'+email).digest('hex')))].join(',');
}
export function validAccountIds(value){
  return typeof value==='string'&&/^[a-f0-9]{64}(,[a-f0-9]{64}){0,49}$/.test(value);
}
export async function privateUiAccounts(root){
  const file=join(root,'relay','.private-ui-accounts');
  if(process.env.MUDRA_PRIVATE_UI_EMAILS){
    const ids=accountIdsForEmails(process.env.MUDRA_PRIVATE_UI_EMAILS);
    writeFileSync(file,ids+'\n',{mode:0o600});
    return ids;
  }
  if(existsSync(file)){
    const ids=readFileSync(file,'utf8').trim();
    if(!validAccountIds(ids))throw Error('Invalid private UI account list. Set MUDRA_PRIVATE_UI_EMAILS to update it.');
    return ids;
  }
  if(!process.stdin.isTTY)throw Error('Set MUDRA_PRIVATE_UI_EMAILS in relay/.deploy.env to existing Mudra login email(s), then deploy again.');
  const prompt=createInterface({input:process.stdin,output:process.stdout});
  try{
    const emails=await prompt.question('Allow existing Mudra login email(s) to open the original app (comma separated; saved for future deployments): ');
    const ids=accountIdsForEmails(emails);
    writeFileSync(file,ids+'\n',{mode:0o600,flag:'wx'});
    return ids;
  }finally{prompt.close();}
}
