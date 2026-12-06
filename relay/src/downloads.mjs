const base = 'https://github.com/alex00Pirotskyi/mudra_flutter_web/releases/download/';
const installers = {
  '/download/windows': { filename: 'MudraBridgeSetup.exe', url: base + 'windows-demo/MudraBridgeSetup.exe' },
  '/download/windows-signed': { filename: 'MudraBridgeSetup.exe', url: base + 'windows-signed/MudraBridgeSetup.exe' },
  '/download/macos': { filename: 'MudraBridge-macOS.dmg', url: base + 'macos-demo/MudraBridge-macOS.dmg' }
};
const common = {'Cache-Control':'no-store','X-Content-Type-Options':'nosniff'};
const fail = (error,status) => Response.json({error},{status,headers:common});

// The only upstream URLs are the fixed public installer assets. No user input,
// cookies, authorization or request headers are passed to GitHub.
export async function installerDownload(request,fetchAsset=fetch){
  const path=new URL(request.url).pathname;
  if(!Object.hasOwn(installers,path))return fail('Unknown installer',404);
  if(!['HEAD','GET'].includes(request.method))return fail('Method not allowed',405);
  const asset=installers[path];
  let upstream;
  try {
    if(request.method==='HEAD'){
      // Check the public release URL without following its short-lived signed redirect.
      // GitHub returns 302 for an available public asset and 404 before publication.
      upstream=await fetchAsset(asset.url,{method:'HEAD',redirect:'manual'});
      const available=upstream.ok||[301,302,303,307,308].includes(upstream.status);
      if(available)return new Response(null,{status:200,headers:common});
      return new Response(null,{status:upstream.status===404?404:503,headers:common});
    }
    upstream=await fetchAsset(asset.url,{method:'GET',redirect:'follow'});
  } catch {
    return fail('Installer download temporarily unavailable. Please try again.',503);
  }
  if(upstream.status!==200||!upstream.body){
    await upstream.body?.cancel();
    return upstream.status===404?fail('This installer has not been published yet.',404):fail('Installer download temporarily unavailable.',503);
  }
  // A release asset must be binary. Never proxy a GitHub HTML error/login page as an executable.
  const contentType=(upstream.headers.get('Content-Type')||'').toLowerCase();
  if(contentType.includes('text/html')||contentType.includes('application/json')){
    await upstream.body.cancel();
    return fail('Installer download temporarily unavailable.',503);
  }
  // Stream the file instead of loading it into Worker memory.
  return new Response(upstream.body,{status:200,headers:{
    ...common,'Content-Type':'application/octet-stream',
    'Content-Disposition':'attachment; filename="'+asset.filename+'"'
  }});
}
