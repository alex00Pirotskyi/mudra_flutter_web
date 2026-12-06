const headers={'Cache-Control':'private, no-store','X-Content-Type-Options':'nosniff','Referrer-Policy':'no-referrer','X-Frame-Options':'DENY'};
const HEX=/^[a-f0-9]{64}$/;
const ACCOUNT_LIST=/^[a-f0-9]{64}(,[a-f0-9]{64}){0,49}$/;
export const enabled=env=>typeof env.PRIVATE_UI_ACCOUNT_IDS==='string'&&ACCOUNT_LIST.test(env.PRIVATE_UI_ACCOUNT_IDS)&&typeof env.PRIVATE_UI_REVISION==='string'&&/^[a-f0-9]{40}$/.test(env.PRIVATE_UI_REVISION);
export const approvedAccount=(env,uid)=>enabled(env)&&typeof uid==='string'&&HEX.test(uid)&&env.PRIVATE_UI_ACCOUNT_IDS.split(',').includes(uid);
export const privateUiAllowed=(env,uid,strong)=>approvedAccount(env,uid)&&strong===true;
export const strongPrivatePassword=password=>typeof password==='string'&&Array.from(password).length>=15;
export function privateUiStatus(env,uid,strong){
  const privateUi=privateUiAllowed(env,uid,strong);
  const privateUiNotice=!enabled(env)||privateUi?null:approvedAccount(env,uid)?
    'Sign in again with a password of at least 15 characters to open the original Mudra app. If needed, use Forgot password with your recovery code.':
    'This account is not approved for the original Mudra app.';
  return {privateUi,privateUiNotice};
}
export function canonicalPath(path){
  let decoded;
  try{decoded=decodeURIComponent(path);}catch{return null;}
  if(!decoded.startsWith('/')||/[\\%\x00-\x1f\x7f]/.test(decoded)||decoded.includes('//')||decoded.split('/').some(s=>s==='.'||s==='..'))return null;
  return decoded;
}
export const privatePath=path=>path.toLowerCase()==='/lab'||path.toLowerCase().startsWith('/lab/');
export function redirect(path){
  return new Response(null,{status:303,headers:{...headers,Location:path}});
}
export async function handlePrivateUi(req,env,{session,verifySession}){
  const u=new URL(req.url),path=canonicalPath(u.pathname);
  if(!path)return new Response('Invalid path',{status:400,headers});
  if(!enabled(env))return new Response('Private workspace not deployed',{status:404,headers});
  if(!['GET','HEAD'].includes(req.method))return new Response('Method not allowed',{status:405,headers});
  const isEntry=path==='/lab'||path==='/lab/';
  const verified=session?await verifySession(session):null;
  if(!verified){
    if(isEntry)return redirect('/');
    return new Response('Unauthorized',{status:401,headers});
  }
  if(!privateUiAllowed(env,verified.uid,verified.strong)){
    if(isEntry)return redirect('/?account=1');
    return new Response('Forbidden',{status:403,headers});
  }
  if(path==='/lab')return redirect('/lab/');
  // Every private asset requires a live, approved ordinary account session.
  if(!path.startsWith('/lab/'))return new Response('Not found',{status:404,headers});
  const asset=await env.ASSETS.fetch(req);
  const h=new Headers(asset.headers);
  for(const [k,v] of Object.entries(headers))h.set(k,v);
  return new Response(asset.body,{status:asset.status,headers:h});
}
