import { DurableObject } from 'cloudflare:workers';
import { installerDownload } from './downloads.mjs';
import {approvedAccount,privateUiStatus,strongPrivatePassword,canonicalPath,privatePath,handlePrivateUi} from './private-ui.mjs';
import { MAX_COMMAND, MAX_FRAME, ID, parseCredential, validateAvailable, canRouteCommand, validateState } from './protocol.mjs';
import {normalizeEmail,validPassword,validRecovery,accountId,hashPassword,verifyPassword,equalHex,consumeLimit,randomSecret,sha256} from './password-auth.mjs';

const SESSION = '__Host-mudra_session';
const SESSION_MS = 90 * 24 * 60 * 60 * 1000;
const GATEWAY_MS = 90 * 24 * 60 * 60 * 1000;
const encoder = new TextEncoder();
const hex = bytes => [...new Uint8Array(bytes)].map(x => x.toString(16).padStart(2, '0')).join('');
const random = () => hex(crypto.getRandomValues(new Uint8Array(32)));
const digest = async s => hex(await crypto.subtle.digest('SHA-256', encoder.encode(s)));
const json = (v, status = 200) => Response.json(v, {status, headers: {'Cache-Control':'no-store', 'X-Content-Type-Options':'nosniff'}});
const cookie = (name, val, age) => name+'='+val+'; Path=/; HttpOnly; Secure; SameSite=Lax; Max-Age='+age;
const readCookie = (req, key) => (req.headers.get('Cookie') || '').split(';').map(v=>v.trim()).find(v=>v.startsWith(key+'='))?.slice(key.length+1);
const object = (env,uid) => env.ACCOUNTS.get(env.ACCOUNTS.idFromName(uid));
async function verifyBrowserSession(env,token){
  const cred=parseCredential(token);if(!cred)return null;
  const result=await object(env,cred.uid).fetch('https://internal/api/me',{headers:{'x-role':'browser','x-id':cred.id,'x-hash':sha256(cred.secret),'x-account':cred.uid}});
  if(!result.ok)return null;
  const data=await result.json();
  return {uid:cred.uid,strong:data.privateUiStrong===true};
}
function safeEqual(a,b){ if(typeof a!=='string'||typeof b!=='string'||a.length!==b.length)return false;let v=0;for(let i=0;i<a.length;i++)v|=a.charCodeAt(i)^b.charCodeAt(i);return v===0;}
async function readSmallJson(req){
  if(!req.body||!(req.headers.get('Content-Type')||'').toLowerCase().startsWith('application/json'))throw Error('JSON required');
  const reader=req.body.getReader();let n=0;const decoder=new TextDecoder();let raw='';
  try{for(;;){const {done,value}=await reader.read();if(done)break;n+=value.byteLength;if(n>4096){await reader.cancel();throw Error('Request too large');}raw+=decoder.decode(value,{stream:true});}}
  finally{reader.releaseLock();}
  return JSON.parse(raw+decoder.decode());
}
async function authenticate(req,env,url){
  if(req.headers.get('Origin')!==url.origin)return json({error:'Origin rejected'},403);
  let body;try{body=await readSmallJson(req);}catch{return json({error:'Invalid request'},400);}
  const op=url.pathname.split('/').pop(),email=normalizeEmail(body?.email),password=body?.password;
  if(!email||!validPassword(password)||(op==='reset'&&!validRecovery(body?.recovery)))return json({error:'Enter a valid email, a non-empty password, and your recovery code if resetting.'},400);
  const ip=req.headers.get('CF-Connecting-IP')||'unknown';
  const throttle=object(env,'auth-rate:'+sha256(ip));
  const allowed=await throttle.fetch('https://internal/auth-limit',{method:'POST',body:JSON.stringify({op})});
  if(!allowed.ok)return json({error:'Too many attempts. Try again later.'},429);
  const uid=accountId(email);
  const result=await object(env,uid).fetch('https://internal/auth-local',{method:'POST',body:JSON.stringify({op,email,password,recovery:op==='reset'?body.recovery.toLowerCase():null})});
  if(!result.ok)return result;
  const saved=await result.json();
  const response=json({login:email,...(saved.recovery?{recovery:saved.recovery}:{}),expires:saved.expires,...privateUiStatus(env,uid,saved.privateUiStrong)});
  response.headers.append('Set-Cookie',cookie(SESSION,uid+'.'+saved.id+'.'+saved.secret,Math.floor((saved.expires-Date.now())/1000)));
  return response;
}
const PAIR_MS=5*60*1000;
const pairIdOk=id=>typeof id==='string'&&/^[a-f0-9]{64}$/.test(id);
const pairObject=(env,id)=>object(env,'pair:'+id);
async function pairRequest(req,env,url){
  const action=url.pathname.split('/').pop();
  if(!['start','poll','info','approve'].includes(action))return json({error:'Unknown pairing action'},404);
  const native=action==='start'||action==='poll';
  if(native?!!req.headers.get('Origin'):req.headers.get('Origin')!==url.origin)return json({error:'Origin rejected'},403);
  let body;try{body=await readSmallJson(req);}catch{return json({error:'Invalid request'},400);}
  if(action==='start'){
    const ip=req.headers.get('CF-Connecting-IP')||'unknown';
    const limit=await object(env,'auth-rate:'+sha256(ip)).fetch('https://internal/auth-limit',{method:'POST',body:JSON.stringify({op:'pair'})});
    if(!limit.ok)return json({error:'Too many pairing attempts'},429);
    const id=randomSecret(),secret=randomSecret(),name=String(body?.name||'Mudra Bridge').trim().slice(0,80)||'Mudra Bridge';
    const result=await pairObject(env,id).fetch('https://internal/pair-create',{method:'POST',body:JSON.stringify({id,name,hash:sha256(secret)})});
    if(!result.ok)return result;
    return json({id,secret,code:id.slice(0,6).toUpperCase()});
  }
  const id=body?.id;
  if(!pairIdOk(id))return json({error:'Invalid link'},400);
  if(action==='poll'){
    if(!pairIdOk(body.secret))return json({error:'Invalid link'},400);
    const result=await pairObject(env,id).fetch('https://internal/pair-poll',{method:'POST',body:JSON.stringify({hash:sha256(body.secret)})});
    if(!result.ok)return result;
    const m=await result.json();
    return m.status==='approved'?json({status:'approved',login:m.login,token:m.uid+'.'+id+'.'+body.secret}):json({status:'pending'});
  }
  const cred=parseCredential(readCookie(req,SESSION));
  if(!cred)return json({error:'Sign in first'},401);
  const h={'x-role':'browser','x-id':cred.id,'x-hash':sha256(cred.secret),'x-account':cred.uid};
  const verified=await object(env,cred.uid).fetch('https://internal/api/me',{headers:h});
  if(!verified.ok)return json({error:'Sign in first'},401);
  const login=(await verified.json()).login;
  return pairObject(env,id).fetch('https://internal/pair-'+action,{method:'POST',body:JSON.stringify({uid:cred.uid,sessionId:cred.id,sessionHash:h['x-hash'],login})});
}
export default {async fetch(req,env){
  const u=new URL(req.url);
  try {
    const path=canonicalPath(u.pathname);
    if(path===null)return json({error:'Invalid path'},400);
    if(privatePath(path))return await handlePrivateUi(req,env,{session:readCookie(req,SESSION),verifySession:token=>verifyBrowserSession(env,token)});
    if(path==='/auth/private-ui')return json({error:'Private activation codes are no longer used. Sign in normally.'},410);
    if(req.method==='POST'&&['/auth/register','/auth/login','/auth/reset'].includes(u.pathname))return await authenticate(req,env,u);
    if(req.method==='POST'&&u.pathname.startsWith('/auth/pair/'))return await pairRequest(req,env,u);
    if(u.pathname.startsWith('/download/'))return await installerDownload(req,env.BRIDGE_REVISION,fetch,{hash:env.BRIDGE_LOCAL_WINDOWS_SHA256,assets:env.ASSETS});
    if(u.pathname.startsWith('/auth/'))return json({error:'Unknown authentication endpoint'},404);
    if(!u.pathname.startsWith('/api/')&&!u.pathname.startsWith('/ws/'))return env.ASSETS.fetch(req);
    const gateway=u.pathname==='/ws/bridge';
    if(gateway && req.headers.get('Origin'))return json({error:'Native gateway only'},403);
    if(!gateway&&(u.pathname==='/ws/browser'||req.method!=='GET')&&req.headers.get('Origin')!==u.origin)return json({error:'Origin rejected'},403);
    const token=gateway?(req.headers.get('Authorization')||'').replace(/^Bearer /,''):readCookie(req,SESSION);
    const cred=parseCredential(token);
    if(!cred)return json({error:'Sign in or pair gateway'},401);
    const h=new Headers();h.set('x-role',gateway?'gateway':'browser');h.set('x-id',cred.id);h.set('x-hash',await digest(cred.secret));h.set('x-account',cred.uid);
    if(req.headers.get('Upgrade')?.toLowerCase()==='websocket')h.set('Upgrade','websocket');
    const body=req.method==='GET'||req.method==='HEAD'?undefined:await req.text();
    if(body&&body.length>MAX_COMMAND)return json({error:'Request too large'},413);
    const r=await object(env,cred.uid).fetch(new Request('https://internal'+u.pathname,{method:req.method,headers:h,body}));
    if(u.pathname==='/api/me'&&r.ok){const data=await r.json();return json({login:data.login,...privateUiStatus(env,cred.uid,data.privateUiStrong)});}
    if(u.pathname==='/api/logout'&&(r.ok||r.status===401)){const response=new Response(r.body,{status:r.status,headers:{'Content-Type':'application/json','Cache-Control':'no-store'}});response.headers.append('Set-Cookie',cookie(SESSION,'',0));response.headers.append('Set-Cookie',cookie('__Host-mudra_private_ui','',0));return response;}
    return r;
  } catch {return json({error:'Relay temporarily unavailable'},503);}
}};

export class AccountRelay extends DurableObject {
  constructor(ctx,env){super(ctx,env);this.ctx=ctx;this.env=env;}
  async fetch(req){
    const path=new URL(req.url).pathname, store=this.ctx.storage;
    if(path==='/pair-create'&&req.method==='POST'){
      const body=await req.json();
      return this.ctx.blockConcurrencyWhile(async()=>{
        if(await store.get('pair'))return json({error:'Link already exists'},409);
        const expires=Date.now()+PAIR_MS;
        await store.put('pair',{...body,expires});
        await store.setAlarm(expires);
        return json({ok:true});
      });
    }
    if(['/pair-poll','/pair-info','/pair-approve'].includes(path)&&req.method==='POST'){
      const body=await req.json();
      return this.ctx.blockConcurrencyWhile(async()=>{
        const p=await store.get('pair');
        if(!p||p.expires<=Date.now())return json({error:'Link expired. Restart linking in Mudra Bridge.'},410);
        if(path==='/pair-poll'){
          if(!equalHex(p.hash,body.hash))return json({error:'Invalid link'},401);
          return p.uid?json({status:'approved',uid:p.uid,login:p.login}):json({status:'pending'});
        }
        if(p.uid)return json({error:'Computer already linked'},409);
        if(path==='/pair-info')return json({name:p.name,code:p.id.slice(0,6).toUpperCase()});
        // Only the account owning a valid browser session can create a gateway.
        // The gateway secret never travels to the browser.
        const h={'x-role':'browser','x-id':body.sessionId,'x-hash':body.sessionHash,'x-account':body.uid};
        const result=await object(this.env,body.uid).fetch('https://internal/pair-gateway',{method:'POST',headers:h,body:JSON.stringify({id:p.id,name:p.name,hash:p.hash})});
        if(!result.ok)return result;
        await store.put('pair',{...p,uid:body.uid,login:body.login});
        return json({ok:true});
      });
    }
    // Internal-only endpoints: the edge Worker never routes public requests here.
    if(path==='/auth-limit'&&req.method==='POST'){
      const {op}=await req.json();
      return this.ctx.blockConcurrencyWhile(async()=>{
        const key=op==='register'?'signup':op==='pair'?'pair':'attempt',now=Date.now();
        const r=consumeLimit(await store.get(key),now,op==='register'?5:op==='pair'?10:30,15*60*1000);
        await store.put(key,r.record);
        return json({ok:r.allowed},r.allowed?200:429);
      });
    }
    if(path==='/auth-local'&&req.method==='POST'){
      const {op,email,password,recovery}=await req.json();
      return this.ctx.blockConcurrencyWhile(async()=>{
        const now=Date.now(),limit=consumeLimit(await store.get('auth-attempts'),now,10,15*60*1000);
        if(!limit.allowed)return json({error:'Too many attempts. Try again in 15 minutes.'},429);
        await store.put('auth-attempts',limit.record);
        const account=await store.get('account');
        const isApproved=approvedAccount(this.env,accountId(email));
        const privateUiStrong=strongPrivatePassword(password);
        let newRecovery;
        if(op==='register'){
          if(account)return json({error:'Account already exists. Sign in or reset your password.'},409);
          if(isApproved)return json({error:'Approved accounts must already exist. Contact the deployment administrator.'},403);
          newRecovery=randomSecret();
          await store.put('account',{email,password:await hashPassword(password),recoveryHash:sha256(newRecovery)});
        }else if(op==='reset'){
          if(!account||!validRecovery(recovery)||!equalHex(sha256(recovery),account.recoveryHash))return json({error:'Invalid email or recovery code.'},401);
          if(isApproved&&!privateUiStrong)return json({error:'Use a password of at least 15 characters for the original Mudra app.'},400);
          newRecovery=randomSecret();
          const next={...account,password:await hashPassword(password),recoveryHash:sha256(newRecovery)};
          // Reset revokes old browser sessions and gateway credentials, including sockets.
          const sessions=await store.list({prefix:'s:'}),gateways=await store.list({prefix:'g:'});
          for(const key of [...sessions.keys(),...gateways.keys()])await store.delete(key);
          for(const socket of this.ctx.getWebSockets()){
            const attachment=socket.deserializeAttachment();
            if(attachment){attachment.expires=0;socket.serializeAttachment(attachment);}
            this.close(socket,4003,'Password reset');
          }
          await store.put('account',next);
        }else if(op==='login'){
          if(!await verifyPassword(password,account?.password))return json({error:'Incorrect email or password.'},401);
        }else return json({error:'Invalid request'},400);
        const sessions=await store.list({prefix:'s:'});
        let count=0;
        for(const [key,value] of sessions){if(value.expires<=now)await store.delete(key);else count++;}
        if(count>=128)return json({error:'Too many sessions'},429);
        const id=crypto.randomUUID(),secret=randomSecret(),expires=Date.now()+SESSION_MS;
        await store.put('s:'+id,{id,hash:sha256(secret),expires,login:email,privateUiStrong});
        await store.delete('auth-attempts');
        return json({id,secret,expires,privateUiStrong,...(newRecovery?{recovery:newRecovery}:{})});
      });
    }
    if(!await store.get('account'))return json({error:'Sign in or pair gateway'},401);
    const role=req.headers.get('x-role'), id=req.headers.get('x-id');
    if(!ID.test(id||'')||!['gateway','browser'].includes(role))return json({error:'Unauthorized'},401);
    const rec=await store.get((role==='gateway'?'g:':'s:')+id);
    if(!rec||rec.expires<Date.now()||!safeEqual(rec.hash,req.headers.get('x-hash')))return json({error:'Unauthorized or expired'},401);
    if(path==='/ws/bridge'&&role==='gateway'||path==='/ws/browser'&&role==='browser'){
      if(req.headers.get('Upgrade')!=='websocket')return json({error:'WebSocket required'},426);
      if(role==='browser'&&this.ctx.getWebSockets('browser').length>=16)return json({error:'Too many browsers'},429);
      if(role==='gateway')for(const s of this.ctx.getWebSockets('g:'+id))this.close(s,4001,'Gateway replaced');
      const [client,server]=Object.values(new WebSocketPair()), connection=crypto.randomUUID();
      this.ctx.acceptWebSocket(server,role==='gateway'?['gateway','g:'+id]:['browser','b:'+connection]);
      server.serializeAttachment({role,id,connection,expires:rec.expires,controller:null,devices:[],inflight:null});
      this.send(server,{type:'hello',version:1,role});
      if(role==='browser')this.send(server,{type:'gateways',gateways:await this.list()});
      else await this.broadcastList();
      return new Response(null,{status:101,webSocket:client});
    }
    if(role!=='browser')return json({error:'Forbidden'},403);
    if(path==='/pair-gateway'&&req.method==='POST'){
      const p=await req.json();
      if(!pairIdOk(p.id)||!pairIdOk(p.hash))return json({error:'Invalid pairing'},400);
      const key='g:'+p.id;
      const result=await this.ctx.blockConcurrencyWhile(async()=>{
        const old=await store.get(key);
        if(old)return equalHex(old.hash,p.hash)?json({ok:true}):json({error:'Gateway conflict'},409);
        const gateways=await store.list({prefix:'g:'});
        if(gateways.size>=20)return json({error:'Remove an old gateway first'},429);
        await store.put(key,{id:p.id,name:String(p.name).slice(0,80),hash:p.hash,expires:Date.now()+GATEWAY_MS});
        return json({ok:true});
      });
      if(result.ok)await this.broadcastList();return result;
    }
    if(path==='/api/me'&&req.method==='GET')return json({login:rec.login,privateUiStrong:rec.privateUiStrong===true});
    if(path==='/api/gateways'&&req.method==='GET')return json({gateways:await this.list()});
    if(path==='/api/gateways'&&req.method==='POST'){
      const gateways=await store.list({prefix:'g:'});
      if(gateways.size>=20)return json({error:'Remove an old gateway first (limit 20)'},429);
      const body=await req.json(),name=String(body.name||'').trim().slice(0,80);
      if(!name)return json({error:'Gateway name required'},400);
      const gid=crypto.randomUUID(),secret=random(),expires=Date.now()+GATEWAY_MS;
      await store.put('g:'+gid,{id:gid,name,hash:await digest(secret),expires});
      await this.broadcastList();
      return json({id:gid,token:req.headers.get('x-account')+'.'+gid+'.'+secret,expires},201);
    }
    if(path.startsWith('/api/gateways/')&&req.method==='DELETE'){
      const gid=path.split('/').pop();if(!ID.test(gid))return json({error:'Invalid gateway'},400);
      await store.delete('g:'+gid);for(const s of this.ctx.getWebSockets('g:'+gid))this.close(s,4003,'Revoked');
      await this.broadcastList();return json({ok:true});
    }
    if(path==='/api/logout'&&req.method==='POST'){
      await store.delete('s:'+id);for(const s of this.ctx.getWebSockets('browser'))if(s.deserializeAttachment()?.id===id)this.close(s,4003,'Signed out');
      return json({ok:true});
    }
    return json({error:'Unknown endpoint'},404);
  }
  async alarm(){await this.ctx.storage.deleteAll();}
  live(tag){return this.ctx.getWebSockets(tag).find(s=>s.readyState===1&&s.deserializeAttachment()?.expires>Date.now());}
  send(s,msg){try{if(s&&s.readyState===1&&s.deserializeAttachment()?.expires>Date.now()){s.send(JSON.stringify(msg));return true;}}catch{}return false;}
  close(s,code,reason){try{s.close(code,reason);}catch{}}
  async list(){
    const rows=await this.ctx.storage.list({prefix:'g:'});
    return [...rows.values()].map(g=>{const socket=this.live('g:'+g.id),a=socket?.deserializeAttachment();return {id:g.id,name:g.name,online:!!socket,expires:g.expires,devices:a?.devices||[],available:a?.available||[],remoteDiscovery:a?.remoteDiscovery===true,scanning:a?.scanning===true,connecting:a?.connecting||null,discoveryError:a?.discoveryError||null,revision:a?.revision||null,controlled:!!a?.controller};});
  }
  async broadcastList(){const msg={type:'gateways',gateways:await this.list()};for(const s of this.ctx.getWebSockets('browser'))this.send(s,msg);}
  release(g,a){
    if(a.inflight!==null)this.send(g,{type:'ack',seq:a.inflight});
    a.inflight=null;a.controller=null;g.serializeAttachment(a);
    this.send(g,{type:'controller',requester:null});
  }
  async webSocketMessage(ws,raw){
    const a=ws.deserializeAttachment();
    if(!a||a.expires<=Date.now()){this.close(ws,4003,'Expired');return;}
    if(typeof raw!=='string'||raw.length>(a.role==='gateway'?MAX_FRAME:MAX_COMMAND)){this.close(ws,1009,'Message too large');return;}
    let m;try{m=JSON.parse(raw);}catch{return;}
    if(!m||typeof m!=='object')return;
    if(a.role==='browser'){
      const fail=(error)=>this.send(ws,{type:'error',id:m.id,error});
      if(m.type==='ping'){this.send(ws,{type:'pong'});return;}
      if(!ID.test(m.gateway||'')){fail('Invalid gateway');return;}
      const g=this.live('g:'+m.gateway);
      if(!g){fail('Gateway offline');return;}
      const ga=g.deserializeAttachment();
      if(ga.controller&&!this.live('b:'+ga.controller))this.release(g,ga);
      if(m.type==='claim'){
        if(ga.controller&&ga.controller!==a.connection){fail('Another browser controls this gateway');return;}
        if(ga.controller!==a.connection){
          ga.controller=a.connection;g.serializeAttachment(ga);
          if(!this.send(g,{type:'controller',requester:a.connection})){this.release(g,ga);fail('Gateway unavailable');return;}
        }
        this.send(ws,{type:'claimed',gateway:m.gateway});await this.broadcastList();return;
      }
      if(ga.controller!==a.connection){fail('Claim gateway first');return;}
      if(m.type==='release'){this.release(g,ga);await this.broadcastList();return;}
      if(m.type==='ack'){if(ga.inflight===m.seq){ga.inflight=null;g.serializeAttachment(ga);this.send(g,{type:'ack',seq:m.seq});}return;}
      if(!canRouteCommand(m,ga)){fail('Invalid or locally unapproved command');return;}
      // The native gateway serializes and bounds work; this relay never retries writes.
      if(!this.send(g,{...m,requester:a.connection}))fail('Gateway unavailable');
      return;
    }
    if(m.type==='state'&&validateState(m.devices)){
      a.devices=m.devices;
      a.remoteDiscovery=m.remoteDiscovery===true&&validateAvailable(m.available);
      a.available=a.remoteDiscovery?m.available:[];
      a.scanning=a.remoteDiscovery&&m.scanning===true;
      a.connecting=a.remoteDiscovery&&typeof m.connecting==='string'?m.connecting.slice(0,150):null;
      a.discoveryError=a.remoteDiscovery&&typeof m.discoveryError==='string'?m.discoveryError.slice(0,300):null;
      a.revision=typeof m.revision==='string'&&/^[a-f0-9]{40}$/.test(m.revision)?m.revision:null;
      ws.serializeAttachment(a);await this.broadcastList();return;
    }
    if(m.type==='pong')return;
    const b=a.controller?this.live('b:'+a.controller):null;
    if(m.type==='result'&&m.requester===a.controller&&ID.test(m.id||''))this.send(b,{...m,gateway:a.id});
    if(m.type==='batch'&&Number.isSafeInteger(m.seq)&&Array.isArray(m.frames)&&m.frames.length<=256){
      if(!b){this.send(ws,{type:'ack',seq:m.seq});return;}
      if(a.inflight!==null){this.close(ws,1008,'Unacknowledged frame');return;}
      a.inflight=m.seq;ws.serializeAttachment(a);
      if(!this.send(b,{...m,gateway:a.id})){a.inflight=null;ws.serializeAttachment(a);this.send(ws,{type:'ack',seq:m.seq});}
    }
  }
  async webSocketClose(ws){
    const a=ws.deserializeAttachment();
    if(a?.role==='browser')for(const g of this.ctx.getWebSockets('gateway')){const ga=g.deserializeAttachment();if(ga?.controller===a.connection)this.release(g,ga);}
    await this.broadcastList();
  }
  async webSocketError(ws){this.close(ws,1011,'Socket error');await this.webSocketClose(ws);}
}
