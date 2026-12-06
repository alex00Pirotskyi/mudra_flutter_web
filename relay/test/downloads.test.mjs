import test from 'node:test';
import assert from 'node:assert/strict';
import {installerDownload} from '../src/downloads.mjs';
const rev='0123456789abcdef0123456789abcdef01234567';
const old='f'.repeat(40);
const req=(path,method='GET')=>new Request('https://mudra.example'+path,{method});
const binary=()=>new Response(Uint8Array.from([77,90,1,2]),{headers:{'Content-Type':'application/octet-stream'}});
test('download matches the deployed commit and versioned attachment name',async()=>{
  const r=await installerDownload(req('/download/windows/'+rev),rev,async(url,opts)=>{
    assert.equal(url,'https://github.com/alex00Pirotskyi/mudra_flutter_web/releases/download/bridge-windows-'+rev+'/MudraBridgeSetup-0123456789ab.exe');
    assert.deepEqual(opts,{method:'GET',redirect:'follow'});
    return binary();
  });
  assert.equal(r.status,200);assert.equal(r.headers.get('X-Mudra-Revision'),rev);
  assert.equal(r.headers.get('Content-Disposition'),'attachment; filename="MudraBridgeSetup-0123456789ab.exe"');
  assert.deepEqual([...new Uint8Array(await r.arrayBuffer())],[77,90,1,2]);
});
test('no fallback to stale or unsigned rolling releases',async()=>{
  const never=()=>{throw Error('unexpected fetch')};
  assert.equal((await installerDownload(req('/download/windows/'+old),rev,never)).status,409);
  assert.equal((await installerDownload(req('/download/windows'),'bad',never)).status,503);
  const r=await installerDownload(req('/download/windows'),rev,async()=>new Response(null,{status:404}));
  assert.equal(r.status,404);assert.equal(r.headers.get('Location'),null);
});
test('readiness reports exact version and each platform separately',async()=>{
  const r=await installerDownload(req('/download/status'),rev,async(url,opts)=>{
    assert.equal(opts.method,'HEAD');assert.equal(opts.redirect,'manual');
    return new Response(null,{status:url.includes('bridge-windows-'+rev)?302:404});
  });
  const m=await r.json();
  assert.equal(m.revision,rev);assert.equal(m.installers.windows.status,'ready');
  assert.equal(m.installers.macos.status,'building');
  assert.equal(m.installers['windows-signed'].status,'building');
  assert.equal(m.installers.windows.path,'/download/windows/'+rev);
});
test('Mac and signed Windows use separate revision-specific release tags',async()=>{
  for(const p of ['macos','windows-signed','windows-test-signed']){
    const r=await installerDownload(req('/download/'+p),rev,async(url)=>{
      assert.ok(url.includes('/bridge-'+p+'-'+rev+'/'));return binary();
    });
    assert.equal(r.status,200);
  }
});
test('reject HTML, unknown routes and upstream errors',async()=>{
  const r=await installerDownload(req('/download/windows'),rev,async()=>new Response('<html>oops</html>',{headers:{'Content-Type':'text/html'}}));
  assert.equal(r.status,503);
  assert.equal((await installerDownload(req('/download/other'),rev)).status,404);
  assert.equal((await installerDownload(req('/download/windows'),rev,async()=>{throw Error('unreachable')})).status,503);
});

test('self-signed demo uses a distinct versioned attachment',async()=>{
  const r=await installerDownload(req('/download/windows-test-signed/'+rev),rev,async(url)=>{
    assert.ok(url.endsWith('/bridge-windows-test-signed-'+rev+'/MudraBridgeSetup-test-signed-0123456789ab.exe'));return binary();
  });
  assert.equal(r.headers.get('Content-Disposition'),'attachment; filename="MudraBridgeSetup-test-signed-0123456789ab.exe"');
});

test('locally signed installer uses only deployed static asset with revision and hash',async()=>{
  const hash='a'.repeat(64), filename='MudraBridgeSetup-test-signed-0123456789ab-aaaaaaaaaaaa.exe';
  const local={hash,assets:{fetch:async r=>{
    assert.equal(new URL(r.url).pathname,'/_bridge_installers/'+rev+'/'+hash+'/'+filename);
    return r.method==='HEAD'?new Response(null,{status:200}):binary();
  }}};
  const never=()=>{throw Error('must not fetch GitHub for local installer')};
  const path='/download/windows-test-signed/'+rev;
  const h=await installerDownload(req(path,'HEAD'),rev,never,local);
  assert.equal(h.status,200);
  const r=await installerDownload(req(path),rev,never,local);
  assert.equal(r.status,200);
  assert.equal(r.headers.get('Content-Disposition'),'attachment; filename="'+filename+'"');
  assert.deepEqual([...new Uint8Array(await r.arrayBuffer())],[77,90,1,2]);
});
test('missing local signed installer never falls back to a different binary',async()=>{
  const local={hash:'b'.repeat(64),assets:{fetch:async()=>new Response(null,{status:404})}};
  const never=()=>{throw Error('unexpected GitHub fetch')};
  const r=await installerDownload(req('/download/windows-test-signed/'+rev),rev,never,local);
  assert.equal(r.status,404);
});
