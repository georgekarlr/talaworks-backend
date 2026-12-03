// Fixed benign fixtures only; invoke the real authenticated loopback service.
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {join} from 'node:path';
import {createLocalContentScanner} from '../src/storage/content-scanner-client.ts';

const token=readFileSync(process.argv[2]??'','utf8').trim();
const directory=process.argv[3];
assert.match(token,/^[a-f0-9]{64}$/);
assert.ok(directory);
const client=createLocalContentScanner({port:3322,token});
const signal=()=>AbortSignal.timeout(30000);
const formats=[
 ['txt','text/plain'],['csv','text/csv'],['png','image/png'],['jpg','image/jpeg'],
 ['webp','image/webp'],['pdf','application/pdf'],
 ['docx','application/vnd.openxmlformats-officedocument.wordprocessingml.document'],
 ['xlsx','application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'],
 ['pptx','application/vnd.openxmlformats-officedocument.presentationml.presentation'],
] as const;
let failures=0;
for(const [kind,mime] of formats){
 const input=readFileSync(join(directory,kind));
 const result=await client.scan(input,mime,signal());
 console.log('Benign format '+kind+': '+result.status);
 if(result.status!=='clean'||result.mime!==mime)failures++;
 // These are actual file-type mismatches, not CSV/plain-text ambiguity.
 if(kind!=='txt'&&kind!=='csv'){
  const mismatch=await client.scan(input,'text/plain',signal());
  console.log('Wrong MIME '+kind+': '+mismatch.status);
  if(mismatch.status==='clean')failures++;
 }
}
const boundary=readFileSync(join(directory,'max-text'));
assert.equal(boundary.byteLength,10*1024*1024);
const exact=await client.scan(boundary,'text/plain',signal());
console.log('Exact 10 MiB benign input: '+exact.status);
if(exact.status!=='clean')failures++;
const oversized=await client.scan(Buffer.concat([boundary,Buffer.from('x')]),'text/plain',signal());
console.log('Over 10 MiB input: '+oversized.status);
if(oversized.status!=='unknown')failures++;
assert.equal(failures,0,'One or more actual format/boundary checks failed');
console.log('All nine benign formats, seven MIME mismatches and upload-size boundary checks passed.');
