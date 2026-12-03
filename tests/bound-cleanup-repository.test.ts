import test from 'node:test';
import assert from 'node:assert/strict';
import {createCleanupRepository} from '../src/storage/cleanup-repository.ts';
import type {TransferPool} from '../src/storage/transfer-repository.ts';
const reservationId='10000000-0000-4000-8000-000000000001',destinationId='20000000-0000-4000-8000-000000000001',cleanupKey='30000000-0000-4000-8000-000000000001',objectId='40000000-0000-4000-8000-000000000001',fingerprint='a'.repeat(64);
const binding={destinationId,fingerprint,mode:'byos' as const},target={reservationId,destinationId,cleanupKey,objectId,generation:'generation'};
function fixture(value:unknown){
 const calls:{sql:string;params?:readonly unknown[]}[]=[];let destroy=false;
 const pool:TransferPool={async connect(){return {async query(sql,params){calls.push({sql,params});return {rows:sql.includes('bound_storage_cleanup_target')?[{value}]:[]};},release(d){destroy=!!d;}};}};
 return {pool,calls,destroyed:()=>destroy};
}
test('target and finish use only the bound role and exact parameterized identity',async()=>{
 const f=fixture(target),r=createCleanupRepository(f.pool,binding);
 assert.deepEqual(await r.target(reservationId),target);
 await r.finish(target);
 assert.deepEqual(f.calls.find(c=>c.sql.includes('bound_storage_cleanup_target'))?.params,[reservationId,destinationId,fingerprint,'byos']);
 assert.deepEqual(f.calls.find(c=>c.sql.includes('finish_bound_storage_cleanup'))?.params,[reservationId,cleanupKey,objectId,'generation',destinationId,fingerprint,'byos']);
 assert.equal(f.calls.filter(c=>c.sql==='SET LOCAL ROLE tw_attachment_cleanup').length,2);
 assert.equal(f.destroyed(),false);
});
test('mismatched destination cannot be read or completed',async()=>{
 const wrong={...target,destinationId:objectId},f=fixture(wrong),r=createCleanupRepository(f.pool,binding);
 await assert.rejects(r.target(reservationId));
 assert.equal(f.calls.at(-1)?.sql,'ROLLBACK');assert.equal(f.destroyed(),true);
 await assert.rejects(r.finish(wrong));
 assert.equal(f.calls.some(c=>c.sql.includes('finish_bound_storage_cleanup')),false);
});

test('managed cleanup passes the explicit managed mode, never the BYOS mode',async()=>{
 const f=fixture(target),r=createCleanupRepository(f.pool,{...binding,mode:'talaworks_managed'});
 await r.target(reservationId);await r.finish(target);
 assert.deepEqual(f.calls.find(c=>c.sql.includes('bound_storage_cleanup_target'))?.params,[reservationId,destinationId,fingerprint,'talaworks_managed']);
 assert.deepEqual(f.calls.find(c=>c.sql.includes('finish_bound_storage_cleanup'))?.params,[reservationId,cleanupKey,objectId,'generation',destinationId,fingerprint,'talaworks_managed']);
});
