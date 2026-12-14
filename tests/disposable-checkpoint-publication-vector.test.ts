// Exercise the real CLI in the normal Node matrix, without PostgreSQL.
import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {spawnSync} from 'node:child_process';
import {fileURLToPath} from 'node:url';
const script=fileURLToPath(new URL('../scripts/disposable-checkpoint-publication-vector.ts',import.meta.url));
const id=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const previous='b'.repeat(64),snapshot='c'.repeat(64),args=['101','3',previous,'a','16|16|'+snapshot];
const sha=(s:string)=>createHash('sha256').update(s,'utf8').digest('hex');
const hex=(s:string)=>Buffer.from(s,'utf8').toString('hex');
function invoke(mode:string,input:readonly string[]=args,extra:readonly string[]=[]){
 return spawnSync(process.execPath,['--experimental-strip-types',script,mode,...input,...extra],{encoding:'utf8',timeout:10000,maxBuffer:1024*1024});
}
function ok(mode:string,extra:readonly string[]=[]){
 const r=invoke(mode,args,extra);assert.ifError(r.error);assert.equal(r.status,0,r.stderr);return r.stdout.trim();
}
// Independent fixture vector: literal field order, not production builders.
const body={streamId:id(900),issuerId:id(901),revision:3,previousDigest:previous,registryCount:16,registryHead:snapshot,namespaces:[],issuedAt:100000,expiresAt:120000};
const message=JSON.stringify(['checkpoint-signing-v1',body]);
const record=JSON.stringify(['checkpoint-record-v1',message,'a'.repeat(128)]);
const recordDigest=sha(record);
const proposal=JSON.stringify(['checkpoint-publication-attempt-v1',{attemptId:id(101),streamId:id(900),issuerId:id(901),expectedRevision:2,expectedCheckpointDigest:previous,candidateRevision:3,candidateDigest:recordDigest,registryCount:16,registryHead:snapshot,snapshotGeneration:16,snapshotDigest:snapshot,issuedAt:100000,expiresAt:120000}]);
const proposalDigest=sha(proposal),evidence=sha(JSON.stringify(['checkpoint-publication-committed-reference-v1',proposalDigest,recordDigest]));
test('disposable publication CLI runs and emits exact independent fixture bytes and digests',()=>{
 assert.equal(ok('vector'),[hex(proposal),hex(record),proposalDigest,recordDigest].join('|'));
});
test('disposable publication CLI recovery accepts exact reference and holds unknown or wrong evidence',()=>{
 assert.equal(ok('recover',[evidence]),'committed-reference');
 assert.equal(ok('recover',['unknown']),'unknown');
 assert.equal(ok('recover',['0'.repeat(64)]),'unknown');
});
test('disposable publication CLI rejects malformed arguments without generating output',()=>{
 for(const [mode,input,extra] of [
  ['invalid',args,[]],
  ['vector',['101','2',...args.slice(2)],[]],
  ['vector',['101','3',previous,'a','16|16|bad'],[]],
  ['vector',args,['extra']],
  ['recover',args,['bad']]
 ] as const){
  const r=invoke(mode,input,extra);assert.ifError(r.error);assert.notEqual(r.status,0);assert.equal(r.stdout,'');assert.match(r.stderr,/INVALID_DISPOSABLE_PUBLICATION_VECTOR/);
 }
});
