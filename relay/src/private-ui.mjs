import {createHash,createHmac,timingSafeEqual} from 'node:crypto';

const HEX=/^[a-f0-9]{64}$/;
const TTL=90*24*60*60;
export const PRIVATE_COOKIE='__Host-mudra_private_ui';
const headers={'Cache-Control':'private, no-store','X-Content-Type-Options':'nosniff','Referrer-Policy':'no-referrer','X-Frame-Options':'DENY'};
export const enabled=env=>typeof env.PRIVATE_UI_ACCESS_SHA256==='string'&&HEX.test(env.PRIVATE_UI_ACCESS_SHA256)&&typeof env.PRIVATE_UI_REVISION==='string'&&/^[a-f0-9]{40}$/.test(env.PRIVATE_UI_REVISION);
function equal(a,b){
  return typeof a==='string'&&typeof b==='string'&&HEX.test(a)&&HEX.test(b)&&timingSafeEqual(Buffer.from(a,'hex'),Buffer.from(b,'hex'));
}
export function canonicalPath(path){
  let decoded;
  try{decoded=decodeURIComponent(path);}catch{return null;}
  if(!decoded.startsWith('/')||/[\\%\x00-\x1f\x7f]/.test(decoded)||decoded.includes('//')||decoded.split('/').some(s=>s==='.'||s==='..'))return null;
  return decoded;
}
export const privatePath=path=>path.toLowerCase()==='/lab'||path.toLowerCase().startsWith('/lab/');
export function codeMatches(code,hash){
  return typeof code==='string'&&HEX.test(code)&&equal(createHash('sha256').update(code).digest('hex'),hash);
}
const signature=(session,expiry,key)=>createHmac('sha256',key).update('mudra-private-ui-v1\n'+expiry+'\n'+session).digest('hex');
export function issuePermit(session,key,now=Date.now()){
  if(!HEX.test(key)||typeof session!=='string'||!session)throw Error('Invalid permit inputs');
  const expiry=Math.floor(now/1000)+TTL;
  return expiry+'.'+signature(session,expiry,key);
}
export function validPermit(value,session,key,now=Date.now()){
  if(typeof value!=='string'||typeof session!=='string'||!session||!HEX.test(key))return false;
  const m=value.match(/^(\d{1,12})\.([a-f0-9]{64})$/);
  if(!m)return false;
  const expiry=Number(m[1]),time=Math.floor(now/1000);
  return expiry>time&&expiry<=time+TTL&&equal(m[2],signature(session,expiry,key));
}
export const permitCookie=value=>PRIVATE_COOKIE+'='+value+'; Path=/; HttpOnly; Secure; SameSite=Strict; Max-Age='+TTL;
export function redirect(path){
  return new Response(null,{status:303,headers:{...headers,Location:path}});
}
const page=(error=false)=>new Response(`<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Mudra Link</title><style>body{font:16px system-ui;color:#e8ecf0;background:#15191f;margin:0;min-height:100vh;display:grid;place-items:center}main{width:min(420px,85vw)}h1{font-size:30px}p{color:#bec8d4;line-height:1.5}input,button{font:inherit;box-sizing:border-box;width:100%;padding:13px;margin-top:12px;border-radius:9px;border:1px solid #596676}input{color:white;background:#252d37}button{color:#142031;background:#b2d1ff;cursor:pointer;font-weight:600}a{color:#b2d1ff}small{display:block;margin-top:20px;color:#b7c2cf}</style></head><body><main><h1>Mudra Link</h1><p>Activate access to the private application once in this browser.</p>${error?'<p>Access code rejected. Check the code from your deployment.</p>':''}<form method="post" action="/auth/private-ui"><label for="code">Private access code</label><input id="code" name="code" type="password" maxlength="64" minlength="64" required autocomplete="off"><button type="submit">Open Mudra Link</button></form><small><a href="/?account=1">Account and bridge setup</a></small></main></body></html>`,{status:error?403:200,headers:{...headers,'Content-Type':'text/html; charset=utf-8','Content-Security-Policy':"default-src 'none'; style-src 'unsafe-inline'; form-action 'self'; frame-ancestors 'none'; base-uri 'none'"}});
export async function handlePrivateUi(req,env,{session,permit,verifySession}){
  const u=new URL(req.url),path=canonicalPath(u.pathname);
  if(!path)return new Response('Invalid path',{status:400,headers});
  if(!enabled(env))return new Response('Private workspace not deployed',{status:404,headers});
  if(!session||!await verifySession(session)){
    if(path==='/lab'||path==='/lab/'||path==='/auth/private-ui')return redirect('/?account=1');
    return new Response('Unauthorized',{status:401,headers});
  }
  const key=env.PRIVATE_UI_ACCESS_SHA256;
  if(path==='/auth/private-ui'){
    if(req.method!=='POST'||req.headers.get('Origin')!==u.origin)return new Response('Forbidden',{status:403,headers});
    if(!(req.headers.get('Content-Type')||'').startsWith('application/x-www-form-urlencoded')||!req.body)return new Response('Invalid form',{status:400,headers});
    const reader=req.body.getReader();let n=0,raw='';const decoder=new TextDecoder();
    try{
      for(;;){const {value,done}=await reader.read();if(done)break;n+=value.byteLength;if(n>256){await reader.cancel();return new Response('Invalid form',{status:400,headers});}raw+=decoder.decode(value,{stream:true});}
      raw+=decoder.decode();
    }finally{reader.releaseLock();}
    if(!codeMatches(new URLSearchParams(raw).get('code'),key))return page(true);
    const result=redirect('/lab/');
    result.headers.append('Set-Cookie',permitCookie(issuePermit(session,key)));
    return result;
  }
  if(!['GET','HEAD'].includes(req.method))return new Response('Method not allowed',{status:405,headers});
  if(!validPermit(permit,session,key)){
    if(path==='/lab'||path==='/lab/')return page();
    return new Response('Forbidden',{status:403,headers});
  }
  if(path==='/lab')return redirect('/lab/');
  // All assets remain behind this check; no public fallback or cache.
  if(!path.startsWith('/lab/'))return new Response('Not found',{status:404,headers});
  const asset=await env.ASSETS.fetch(req);
  const h=new Headers(asset.headers);
  for(const [k,v] of Object.entries(headers))h.set(k,v);
  return new Response(asset.body,{status:asset.status,headers:h});
}
