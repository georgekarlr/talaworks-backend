import test from 'node:test';
import assert from 'node:assert/strict';
import {transferTransaction} from '../src/storage/transfer-transaction.ts';
import type {TransferPool} from '../src/storage/transfer-repository.ts';
import type {RuntimeDestination} from '../src/storage/destination-manifest.ts';
const id='10000000-0000-4000-8000-000000000001',manifest:RuntimeDestination[]=[{destinationId:id,mode:'byos',fingerprint:'a'.repeat(64)}];
const verify=async()=>({principalId:id,sessionId:id});
function fixture(ready:boolean){
 const calls:{sql:string;params?:readonly unknown[]}[]=[];let destroyed=false;
 const pool:TransferPool={async connect(){return {async query(sql,params){calls.push({sql,params});return {rows:sql.includes('attachment_bind_runtime')?[{ready}]:[]};},release(d){destroyed=!!d;}};}};
 return {pool,calls,destroyed:()=>destroyed};
}
test('manifest checked before actor-required work; mismatch rolls back',async()=>{
 for(const ready of [true,false]){
  const f=fixture(ready);let worked=0;
  const result=transferTransaction(f.pool,verify,true,async()=>{worked++;return 'ok';},manifest);
  if(ready)assert.equal(await result,'ok');else await assert.rejects(result);
  assert.equal(worked,ready?1:0);
  assert.deepEqual(f.calls.find(x=>x.sql.includes('attachment_bind_runtime'))?.params,[JSON.stringify(manifest)]);
  assert.equal(f.calls.at(-1)?.sql,ready?'COMMIT':'ROLLBACK');assert.equal(f.destroyed(),!ready);
 }
});
test('stored-marker recovery is not blocked by disabled runtime',async()=>{
 const f=fixture(false);
 assert.equal(await transferTransaction(f.pool,verify,false,async()=>42,manifest),42);
 assert.equal(f.calls.some(x=>x.sql.includes('attachment_bind_runtime')),false);
});
