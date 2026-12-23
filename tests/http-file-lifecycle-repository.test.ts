import test from 'node:test';
import assert from 'node:assert/strict';
import {createHttpFileLifecycle} from '../src/storage/http-file-lifecycle-repository.ts';
import type {LifecycleHttpOperation} from '../src/storage/attachment-http-identity.ts';
import type {FileLifecycleCall} from '../src/storage/file-lifecycle-repository.ts';
import type {RuntimeDestination} from '../src/storage/destination-manifest.ts';
const uid=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const orgId=uid(1),groupId=uid(2),submissionId=uid(3),principalId=uid(4),sessionId=uid(5),destinationId=uid(6),key=uid(7);
const manifest:RuntimeDestination[]=[{destinationId,mode:'talaworks_managed',fingerprint:'a'.repeat(64)}];
const cases:FileLifecycleCall[]=[{kind:'control',orgId,groupId},{kind:'open',orgId,groupId,revision:3},{kind:'form',orgId,groupId},{kind:'create',orgId,groupId,version:1,key},{kind:'command',submissionId,revision:2,command:'save',values:{[uid(8)]:42}},{kind:'command',submissionId,revision:3,command:'submit',values:null}];
function fixture(value:unknown){
 const calls:{operation:LifecycleHttpOperation;args:Record<string,unknown>}[]=[];let checks=0;
 const invoke=createHttpFileLifecycle({async lifecycle(operation,args){calls.push({operation,args});return value;}},manifest);
 return {calls,invoke,verify:async()=>{checks++;return {principalId,sessionId}},checks:()=>checks};
}
test('maps five lifecycle RPCs using only verified actor and server manifest',async()=>{
 for(const call of cases){
  const f=fixture({organizationId:orgId,groupId,submissionId,intakeMode:'files',status:'active',ruleVersion:1});
  await f.invoke(f.verify,call);
  assert.equal(f.checks(),1);assert.equal(f.calls.length,1);assert.equal(f.calls[0].operation,call.kind);
  const scope={p_actor:principalId,p_session:sessionId,p_manifest:manifest};
  const expected=call.kind==='command'?{...scope,p_submission:submissionId,p_revision:call.revision,p_command:call.command,p_values:call.values}:{...scope,p_org:orgId,p_group:groupId,...(call.kind==='open'?{p_revision:3}:call.kind==='create'?{p_version:1,p_key:key}:{})};
  assert.deepEqual(f.calls[0].args,expected);
 }
});
test('denies foreign responses and unverified actors without retry',async()=>{
 const f=fixture({organizationId:uid(99),groupId,intakeMode:'files',status:'active'});
 await assert.rejects(f.invoke(f.verify,cases[1]));assert.equal(f.calls.length,1);
 await assert.rejects(f.invoke(async()=>{throw Error('revoked');},cases[0]),/revoked/);assert.equal(f.calls.length,1);
});
test('malformed scope, submit values and manifest fail locally',async()=>{
 const f=fixture(null);
 for(const call of [{...cases[0],orgId:'bad'},{kind:'command',submissionId,revision:2,command:'submit',values:{}},{kind:'create',orgId,groupId,version:0,key}] as FileLifecycleCall[])await assert.rejects(f.invoke(f.verify,call));
 assert.equal(f.calls.length,0);assert.equal(f.checks(),0);
 for(const m of [[],[manifest[0],manifest[0]],[{...manifest[0],fingerprint:'bad'}]])assert.throws(()=>createHttpFileLifecycle({lifecycle:async()=>null},m));
});
