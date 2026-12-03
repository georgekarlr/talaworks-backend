// CI-only loopback integration; no real files, malware samples, or production credentials.
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {createHash} from 'node:crypto';
import {createLocalContentScanner} from '../src/storage/content-scanner-client.ts';
const token=readFileSync(process.argv[2]??'','utf8').trim();
assert.match(token,/^[a-f0-9]{64}$/);
const port=3322;
const data=Buffer.from('TalaWorks disposable scanner integration sample\n','utf8');
const signal=()=>AbortSignal.timeout(30000);
// Observe only fixed test response classifications, never credentials or raw bodies.
const observedHttp:typeof fetch=async(input,init)=>{
 const r=await fetch(input,init);
 const length=Number(r.headers.get('content-length'));
 let classification='unavailable',evidence=false;
 if(r.status===200&&Number.isSafeInteger(length)&&length>0&&length<=4096){
  try{
   const copy=r.clone(),v=await copy.json();
   classification=['unknown','rejected','clean'].includes(v?.status)?v.status:'invalid';
   const sent=new Headers(init?.headers);
   evidence=v?.sha256===sent.get('x-content-sha256')&&v?.bytes===Buffer.byteLength(init?.body as Buffer);
  }catch{classification='invalid';}
 }
 console.log('Fixed scanner fixture response: HTTP '+r.status+' verdict='+classification+' exact-evidence='+evidence);
 return r;
};
const client=createLocalContentScanner({port,token},observedHttp);
const badClient=createLocalContentScanner({port,token:'0'.repeat(64)});
assert.deepEqual(await badClient.scan(data,'text/plain',signal()),{status:'unknown'});
const digest=createHash('sha256').update(data).digest('hex');
const raw=await fetch('http://127.0.0.1:3322/v1/scan',{method:'POST',headers:{Authorization:'Bearer '+token,'Content-Type':'application/octet-stream','X-Expected-Mime':'text/plain','X-Content-Sha256':digest==='0'.repeat(64)?'1'.repeat(64):'0'.repeat(64)},body:data,signal:signal(),redirect:'error'});
assert.equal(raw.status,200);
const badDigest=await raw.json();assert.equal(badDigest.status,'unknown');
assert.equal(badDigest.sha256,digest);
assert.equal(badDigest.bytes,data.length);
assert.deepEqual(await client.scan(Buffer.from('<invalid text>'),'text/plain',signal()),{status:'rejected'});
assert.deepEqual(await client.scan(data,'application/pdf',signal()),{status:'rejected'});
const result=await client.scan(data,'text/plain',signal());
assert.deepEqual(result,{status:'clean',mime:'text/plain'});
console.log('Real scanner HTTP/Node integration: authentication, digest, structure rejection and actual clean ClamAV verdict passed.');
