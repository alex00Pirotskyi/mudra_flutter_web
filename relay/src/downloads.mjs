const base='https://github.com/alex00Pirotskyi/mudra_flutter_web/releases/download/';
const platforms={
  windows:{prefix:'MudraBridgeSetup',extension:'.exe'},
  'windows-signed':{prefix:'MudraBridgeSetup',extension:'.exe'},
  'windows-test-signed':{prefix:'MudraBridgeSetup-test-signed',extension:'.exe'},
  macos:{prefix:'MudraBridge-macOS',extension:'.dmg'}
};
export const validRevision=s=>typeof s==='string'&&/^[a-f0-9]{40}$/.test(s);
const common={'Cache-Control':'no-store, max-age=0','X-Content-Type-Options':'nosniff'};
const fail=(error,status)=>Response.json({error},{status,headers:common});
function assetFor(platform,revision,local){
  const spec=platforms[platform];
  const path='/download/'+platform+'/'+revision;
  if(platform==='windows-test-signed'&&local?.assets&&typeof local.hash==='string'&&/^[a-f0-9]{64}$/.test(local.hash)){
    const filename=spec.prefix+'-'+revision.slice(0,12)+'-'+local.hash.slice(0,12)+spec.extension;
    return {filename,path,localPath:'/_bridge_installers/'+revision+'/'+local.hash+'/'+filename};
  }
  const filename=spec.prefix+'-'+revision.slice(0,12)+spec.extension;
  return {filename,path,url:base+'bridge-'+platform+'-'+revision+'/'+filename};
}
async function fetchInstaller(asset,method,fetchAsset,local,request){
  if(asset.localPath)return local.assets.fetch(new Request(new URL(asset.localPath,request.url),{method}));
  return fetchAsset(asset.url,{method,redirect:method==='HEAD'?'manual':'follow'});
}
async function ready(asset,fetchAsset,local,request){
  try{
    const r=await fetchInstaller(asset,'HEAD',fetchAsset,local,request);
    if(r.status===404)return 'building';
    return r.ok||[301,302,303,307,308].includes(r.status)?'ready':'unavailable';
  }catch{return 'unavailable';}
}
// Never serve an older rolling installer. Only fixed platform names and the
// configured deployment SHA may select a public, revision-specific release.
export async function installerDownload(request,revision,fetchAsset=fetch,local=null){
  if(!validRevision(revision))return fail('Release revision is not configured',503);
  const path=new URL(request.url).pathname;
  if(!['HEAD','GET'].includes(request.method))return fail('Method not allowed',405);
  if(path==='/download/status'){
    const result=await Promise.all(['windows','macos','windows-signed','windows-test-signed'].map(async platform=>{
      const asset=assetFor(platform,revision,local);
      return [platform,{filename:asset.filename,path:asset.path,status:await ready(asset,fetchAsset,local,request)}];
    }));
    return Response.json({revision,build:revision.slice(0,12),installers:Object.fromEntries(result)},{headers:common});
  }
  const match=path.match(/^\/download\/(windows|windows-signed|windows-test-signed|macos)(?:\/([a-f0-9]{40}))?$/);
  if(!match)return fail('Unknown installer',404);
  if(match[2]&&match[2]!==revision)return fail('Website version changed. Refresh and try again.',409);
  const asset=assetFor(match[1],revision,local);
  if(request.method==='HEAD'){
    const state=await ready(asset,fetchAsset,local,request);
    return new Response(null,{status:state==='ready'?200:state==='building'?404:503,headers:{...common,'X-Mudra-Revision':revision}});
  }
  let upstream;
  try{upstream=await fetchInstaller(asset,'GET',fetchAsset,local,request);}
  catch{return fail('Installer temporarily unavailable',503);}
  if(upstream.status!==200||!upstream.body){
    await upstream.body?.cancel();
    return upstream.status===404?fail('This exact build has not been published yet.',404):fail('Installer temporarily unavailable',503);
  }
  const type=(upstream.headers.get('Content-Type')||'').toLowerCase();
  if(type.includes('text/html')||type.includes('application/json')){
    await upstream.body.cancel();return fail('Installer temporarily unavailable',503);
  }
  return new Response(upstream.body,{status:200,headers:{
    ...common,'Content-Type':'application/octet-stream','Content-Disposition':'attachment; filename="'+asset.filename+'"','X-Mudra-Revision':revision
  }});
}
