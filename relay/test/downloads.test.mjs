import test from 'node:test';
import assert from 'node:assert/strict';
import {installerDownload} from '../src/downloads.mjs';

const req=(path,method='GET')=>new Request('https://mudra.example'+path,{method});
test('available Windows installer streams as same-origin attachment',async()=>{
  const result=await installerDownload(req('/download/windows'),async(url,opts)=>{
    assert.match(url,/windows-demo\/MudraBridgeSetup\.exe$/);
    assert.deepEqual(opts,{method:'GET',redirect:'follow'});
    return new Response(Uint8Array.from([77,90,1,2]),{headers:{'Content-Type':'application/octet-stream'}});
  });
  assert.equal(result.status,200);
  assert.equal(result.headers.get('Content-Disposition'),'attachment; filename="MudraBridgeSetup.exe"');
  assert.deepEqual([...new Uint8Array(await result.arrayBuffer())],[77,90,1,2]);
});
test('Mac uses the matching DMG filename',async()=>{
  const r=await installerDownload(req('/download/macos'),async(url)=>{
    assert.match(url,/macos-demo\/MudraBridge-macOS\.dmg$/);
    return new Response(new Uint8Array([1,2]));
  });
  assert.equal(r.headers.get('Content-Disposition'),'attachment; filename="MudraBridge-macOS.dmg"');
});
test('HEAD reports readiness without downloading an installer',async()=>{
  const r=await installerDownload(req('/download/windows','HEAD'),async(url,opts)=>{
    assert.deepEqual(opts,{method:'HEAD',redirect:'manual'});
    return new Response(null,{status:302,headers:{Location:'https://release-assets.githubusercontent.com/demo'}});
  });
  assert.equal(r.status,200);assert.equal(await r.text(),'');
});
test('unpublished asset returns a local error, never an external redirect',async()=>{
  const get=async()=>new Response(null,{status:404});
  const r=await installerDownload(req('/download/windows'),get);
  assert.equal(r.status,404);assert.equal(r.headers.get('Location'),null);
  assert.match((await r.json()).error,/not been published/);
  const h=await installerDownload(req('/download/macos','HEAD'),get);
  assert.equal(h.status,404);
});
test('reject HTML and unknown routes; handle upstream failures',async()=>{
  const r=await installerDownload(req('/download/windows'),async()=>new Response('<html>oops</html>',{headers:{'Content-Type':'text/html'}}));
  assert.equal(r.status,503);assert.equal(r.headers.get('Content-Disposition'),null);
  assert.equal((await installerDownload(req('/download/other'),async()=>{throw Error('must not fetch');})).status,404);
  assert.equal((await installerDownload(req('/download/windows'),async()=>{throw Error('unreachable');})).status,503);
});

test('signed Windows release remains independently available',async()=>{
  const r=await installerDownload(req('/download/windows-signed'),async(url)=>{
    assert.match(url,/windows-signed\/MudraBridgeSetup\.exe$/);
    return new Response(new Uint8Array([77,90]));
  });
  assert.equal(r.status,200);
});
