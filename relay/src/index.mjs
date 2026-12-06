import { DurableObject } from 'cloudflare:workers';
import { MAX_COMMAND, MAX_FRAME, ID, parseCredential, validateCommand, allowedAccount, validateState } from './protocol.mjs';

const SESSION = '__Host-mudra_session';
const OAUTH = '__Host-mudra_oauth';
const SESSION_MS = 12 * 60 * 60 * 1000;
const GATEWAY_MS = 90 * 24 * 60 * 60 * 1000;
const encoder = new TextEncoder();
const hex = bytes => [...new Uint8Array(bytes)].map(x => x.toString(16).padStart(2, '0')).join('');
const random = () => hex(crypto.getRandomValues(new Uint8Array(32)));
const digest = async s => hex(await crypto.subtle.digest('SHA-256', encoder.encode(s)));
const json = (v, status = 200) => Response.json(v, {status, headers: {'Cache-Control':'no-store', 'X-Content-Type-Options':'nosniff'}});
const cookie = (name, val, age) => name+'='+val+'; Path=/; HttpOnly; Secure; SameSite=Lax; Max-Age='+age;
const readCookie = (req, key) => (req.headers.get('Cookie') || '').split(';').map(v=>v.trim()).find(v=>v.startsWith(key+'='))?.slice(key.length+1);
const redirect = (url, cookies=[]) => { const h=new Headers({Location:url,'Cache-Control':'no-store','Referrer-Policy':'no-referrer'}); for(const c of cookies)h.append('Set-Cookie',c); return new Response(null,{status:302,headers:h}); };
const b64url = bytes => btoa(String.fromCharCode(...new Uint8Array(bytes))).replaceAll('+','-').replaceAll('/','_').replaceAll('=','');
const object = (env,uid) => env.ACCOUNTS.get(env.ACCOUNTS.idFromName(uid));
function safeEqual(a,b){ if(typeof a!=='string'||typeof b!=='string'||a.length!==b.length)return false;let v=0;for(let i=0;i<a.length;i++)v|=a.charCodeAt(i)^b.charCodeAt(i);return v===0;}
async function oauth(req,env,url){
  if(!env.GITHUB_CLIENT_ID||!env.GITHUB_CLIENT_SECRET||!env.GITHUB_ALLOWED_IDS)return json({error:'Administrator must configure OAuth and the account allowlist'},503);
  if(url.pathname==='/auth/login'){
    const state=random(), verifier=random();
    const challenge=b64url(await crypto.subtle.digest('SHA-256',encoder.encode(verifier)));
    const dest=new URL('https://github.com/login/oauth/authorize');
    dest.search=new URLSearchParams({client_id:env.GITHUB_CLIENT_ID,redirect_uri:url.origin+'/auth/callback',state,code_challenge:challenge,code_challenge_method:'S256'}).toString();
    return redirect(dest.toString(),[cookie(OAUTH,state+'.'+verifier,600)]);
  }
  const saved=readCookie(req,OAUTH)?.split('.');
  const state=url.searchParams.get('state'),code=url.searchParams.get('code');
  if(!saved||saved.length!==2||!safeEqual(state,saved[0])||!code)return json({error:'Invalid or expired OAuth state'},400);
  const tokenRes=await fetch('https://github.com/login/oauth/access_token',{method:'POST',headers:{Accept:'application/json','Content-Type':'application/x-www-form-urlencoded'},body:new URLSearchParams({client_id:env.GITHUB_CLIENT_ID,client_secret:env.GITHUB_CLIENT_SECRET,code,redirect_uri:url.origin+'/auth/callback',code_verifier:saved[1]})});
  const token=await tokenRes.json();
  if(!tokenRes.ok||!token.access_token)return json({error:'OAuth exchange failed'},401);
  const profileRes=await fetch('https://api.github.com/user',{headers:{Authorization:'Bearer '+token.access_token,'User-Agent':'Mudra-Web',Accept:'application/vnd.github+json'}});
  const profile=await profileRes.json();const uid=String(profile.id);
  if(!profileRes.ok||!allowedAccount(uid,env.GITHUB_ALLOWED_IDS))return json({error:'Account not authorized'},403);
  const sid=crypto.randomUUID(),secret=random(),expires=Date.now()+SESSION_MS;
  const result=await object(env,uid).fetch('https://internal/session',{method:'POST',body:JSON.stringify({id:sid,hash:await digest(secret),expires,login:String(profile.login).slice(0,100)})});
  if(!result.ok)return json({error:'Session setup failed'},503);
  return redirect(url.origin+'/',[cookie(SESSION,uid+'.'+sid+'.'+secret,SESSION_MS/1000),cookie(OAUTH,'',0)]);
}
export default {async fetch(req,env){
  const u=new URL(req.url);
  try {
    if(req.method==='GET'&&(u.pathname==='/auth/login'||u.pathname==='/auth/callback'))return await oauth(req,env,u);
    if(!u.pathname.startsWith('/api/')&&!u.pathname.startsWith('/ws/'))return env.ASSETS.fetch(req);
    const gateway=u.pathname==='/ws/bridge';
    if(gateway && req.headers.get('Origin'))return json({error:'Native gateway only'},403);
    if(!gateway&&(u.pathname==='/ws/browser'||req.method!=='GET')&&req.headers.get('Origin')!==u.origin)return json({error:'Origin rejected'},403);
    const token=gateway?(req.headers.get('Authorization')||'').replace(/^Bearer /,''):readCookie(req,SESSION);
    const cred=parseCredential(token);
    if(!cred||!allowedAccount(cred.uid,env.GITHUB_ALLOWED_IDS))return json({error:'Sign in or pair gateway'},401);
    const h=new Headers();h.set('x-role',gateway?'gateway':'browser');h.set('x-id',cred.id);h.set('x-hash',await digest(cred.secret));h.set('x-account',cred.uid);
    if(req.headers.get('Upgrade')?.toLowerCase()==='websocket')h.set('Upgrade','websocket');
    const body=req.method==='GET'||req.method==='HEAD'?undefined:await req.text();
    if(body&&body.length>MAX_COMMAND)return json({error:'Request too large'},413);
    const r=await object(env,cred.uid).fetch(new Request('https://internal'+u.pathname,{method:req.method,headers:h,body}));
    if(u.pathname==='/api/logout'&&r.ok){return new Response(r.body,{status:r.status,headers:{'Content-Type':'application/json','Cache-Control':'no-store','Set-Cookie':cookie(SESSION,'',0)}});}
    return r;
  } catch {return json({error:'Relay temporarily unavailable'},503);}
}};

export class AccountRelay extends DurableObject {
  constructor(ctx,env){super(ctx,env);this.ctx=ctx;}
  async fetch(req){
    const path=new URL(req.url).pathname, store=this.ctx.storage;
    // This endpoint is reachable only by the trusted Worker after OAuth.
    if(path==='/session'&&req.method==='POST'){
      const s=await req.json();
      // Bound persistent session registry and prune expired sessions.
      const sessions=await store.list({prefix:'s:'});
      for(const [k,v] of sessions)if(v.expires<Date.now())await store.delete(k);
      if(sessions.size>=128 && [...sessions.values()].filter(v=>v.expires>=Date.now()).length>=128)return json({error:'Session limit'},429);
      await store.put('s:'+s.id,s);return json({ok:true});
    }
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
    if(path==='/api/me'&&req.method==='GET')return json({login:rec.login});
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
  live(tag){return this.ctx.getWebSockets(tag).find(s=>s.readyState===1&&s.deserializeAttachment()?.expires>Date.now());}
  send(s,msg){try{if(s&&s.readyState===1&&s.deserializeAttachment()?.expires>Date.now()){s.send(JSON.stringify(msg));return true;}}catch{}return false;}
  close(s,code,reason){try{s.close(code,reason);}catch{}}
  async list(){
    const rows=await this.ctx.storage.list({prefix:'g:'});
    return [...rows.values()].map(g=>{const socket=this.live('g:'+g.id),a=socket?.deserializeAttachment();return {id:g.id,name:g.name,online:!!socket,expires:g.expires,devices:a?.devices||[],controlled:!!a?.controller};});
  }
  async broadcastList(){const msg={type:'gateways',gateways:await this.list()};for(const s of this.ctx.getWebSockets('browser'))this.send(s,msg);}
  release(g,a){
    if(a.inflight!==null)this.send(g,{type:'ack',seq:a.inflight});
    a.inflight=null;a.controller=null;g.serializeAttachment(a);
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
        ga.controller=a.connection;g.serializeAttachment(ga);this.send(ws,{type:'claimed',gateway:m.gateway});await this.broadcastList();return;
      }
      if(ga.controller!==a.connection){fail('Claim gateway first');return;}
      if(m.type==='release'){this.release(g,ga);await this.broadcastList();return;}
      if(m.type==='ack'){if(ga.inflight===m.seq){ga.inflight=null;g.serializeAttachment(ga);this.send(g,{type:'ack',seq:m.seq});}return;}
      if(!validateCommand(m)||!ga.devices.some(d=>d.id===m.device&&(m.op!=='write'||d.writable))){fail('Invalid or locally unapproved command');return;}
      // The native gateway serializes and bounds work; this relay never retries writes.
      if(!this.send(g,{...m,requester:a.connection}))fail('Gateway unavailable');
      return;
    }
    if(m.type==='state'&&validateState(m.devices)){a.devices=m.devices;ws.serializeAttachment(a);await this.broadcastList();return;}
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
