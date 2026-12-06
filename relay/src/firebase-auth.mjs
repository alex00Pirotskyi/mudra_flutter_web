import { importX509, jwtVerify } from 'jose';

// Firebase web options are public client configuration, not a service account key.
export function firebaseConfig(raw) {
  const c=typeof raw==='string'?JSON.parse(raw):raw;
  if(!c||typeof c!=='object'||Array.isArray(c))throw new Error('Missing Firebase web config');
  for(const k of ['apiKey','authDomain','projectId','appId','messagingSenderId']){
    if(typeof c[k]!=='string'||!c[k].trim()||c[k].length>512)throw new Error('Invalid Firebase web config: '+k);
  }
  if(!/^[a-z][a-z0-9-]{4,29}$/.test(c.projectId)||!/^AIza[a-zA-Z0-9_-]+$/.test(c.apiKey)||
      !/^[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$/.test(c.authDomain)||!/^1:[0-9]+:web:[a-zA-Z0-9]+$/.test(c.appId)||
      !/^\d+$/.test(c.messagingSenderId))throw new Error('Invalid Firebase web config');
  return Object.fromEntries(['apiKey','authDomain','projectId','appId','messagingSenderId','storageBucket','measurementId'].filter(k=>typeof c[k]==='string').map(k=>[k,c[k]]));
}

const CERTS='https://www.googleapis.com/robot/v1/metadata/x509/securetoken@system.gserviceaccount.com';
let keys=new Map(), expires=0, lastFetch=0, loading;
async function refreshKeys(){
  if(loading)return loading;
  loading=(async()=>{
    const r=await fetch(CERTS,{signal:AbortSignal.timeout(5000)});
    if(!r.ok)throw new Error('Firebase certificates unavailable');
    const certs=await r.json(), next=new Map();
    for(const [kid,pem] of Object.entries(certs))if(typeof pem==='string')next.set(kid,await importX509(pem,'RS256'));
    if(!next.size)throw new Error('Firebase certificates unavailable');
    const age=Number(/(?:^|,|\s)max-age=(\d+)/i.exec(r.headers.get('Cache-Control')||'')?.[1]||60);
    keys=next;lastFetch=Date.now();expires=lastFetch+Math.min(age,86400)*1000;
  })();
  try{await loading;}finally{loading=undefined;}
}
async function firebaseKey(header){
  if(header.alg!=='RS256'||typeof header.kid!=='string'||!header.kid)throw new Error('Invalid Firebase key ID');
  if(Date.now()>=expires||(!keys.has(header.kid)&&Date.now()-lastFetch>30000))await refreshKeys();
  const key=keys.get(header.kid);
  if(!key)throw new Error('Unknown Firebase key ID');
  return key;
}
export async function verifyFirebaseToken(token,config,key=firebaseKey){
  if(typeof token!=='string'||!token||token.length>16384)throw new Error('Missing ID token');
  const {payload}=await jwtVerify(token,key,{
    issuer:'https://securetoken.google.com/'+config.projectId,audience:config.projectId,
    algorithms:['RS256'],requiredClaims:['sub','exp','iat','auth_time','iss','aud'],clockTolerance:5
  });
  const now=Math.floor(Date.now()/1000);
  if(payload.aud!==config.projectId||typeof payload.sub!=='string'||!payload.sub||payload.sub.length>128||
     typeof payload.iat!=='number'||payload.iat>now+5||typeof payload.auth_time!=='number'||payload.auth_time>now+5||
     payload.exp<=now||payload.email_verified!==true||typeof payload.email!=='string'||payload.email.length>254||
     !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(payload.email)||
     !['google.com','password'].includes(payload.firebase?.sign_in_provider))throw new Error('Verified email account required');
  return {subject:payload.sub,email:payload.email,expires:payload.exp*1000};
}
