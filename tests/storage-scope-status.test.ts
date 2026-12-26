import {test} from 'node:test';
import assert from 'node:assert/strict';
import {resolveAuthorizedStorage} from '../src/workers/storage-scope-status.ts';
import {machineJsonRequest} from '../src/storage/machine-json-response.ts';

test('only a denied scope becomes an access refusal, never a transport or validation failure',async()=>{
 const signal=new AbortController().signal;
 const select=(rpc:typeof fetch)=>machineJsonRequest(rpc,'https://fixture.invalid/rest/v1/rpc/tw_user_storage_resolve_scope',{method:'POST'},16384,signal);
 let calls=0;
 const result=await resolveAuthorizedStorage(async()=>{
  calls++;return Response.json({message:'internal detail'},{status:403});
 },signal,select);
 assert.equal(result,null);
 assert.equal(calls,1);
 for(const status of [400,401,409,429,500,503]){
  await assert.rejects(resolveAuthorizedStorage(async()=>Response.json({},{status}),signal,select));
 }
 await assert.rejects(resolveAuthorizedStorage(async()=>{throw Error('offline');},signal,select));
 await assert.rejects(resolveAuthorizedStorage(async()=>new Response('bad data'),signal,select));
 assert.deepEqual(await resolveAuthorizedStorage(async()=>Response.json([{id:'test'}]),signal,select),[{id:'test'}]);
 const controller=new AbortController();
 await assert.rejects(resolveAuthorizedStorage(async()=>{controller.abort();return Response.json({},{status:403});},controller.signal,select));
});
