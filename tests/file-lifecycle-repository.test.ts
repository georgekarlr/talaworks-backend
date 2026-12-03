import test from 'node:test';
import assert from 'node:assert/strict';
import {createFileLifecycle} from '../src/storage/file-lifecycle-repository.ts';
import type {TransferPool} from '../src/storage/transfer-repository.ts';
const principalId='10000000-0000-4000-8000-000000000001',sessionId='10000000-0000-4000-8000-000000000002',orgId='20000000-0000-4000-8000-000000000001',groupId='30000000-0000-4000-8000-000000000001',destination='40000000-0000-4000-8000-000000000001',submissionId='50000000-0000-4000-8000-000000000001';
function fixture(value:unknown){
 const calls:{sql:string;params?:readonly unknown[]}[]=[];let destroyed:boolean|undefined;
 const pool:TransferPool={async connect(){return {async query(sql,params){calls.push({sql,params});return {rows:sql.includes('tw_identity.service_')?[{value}]:[]};},release(destroy){destroyed=destroy;}};}};
 return {pool,calls,destroyed:()=>destroyed};
}
const verify=async()=>({principalId,sessionId});
test('file opening uses configured destinations and verified actor in one transaction',async()=>{
 const f=fixture({organizationId:orgId,groupId,intakeMode:'files',status:'active'});
 const invoke=createFileLifecycle(f.pool,[destination]);
 await invoke(verify,{kind:'open',orgId,groupId,revision:3});
 assert.deepEqual(f.calls.find(c=>c.sql.includes('service_open_file_intake'))?.params,[orgId,groupId,3,[destination]]);
 assert.equal(f.calls[1].sql,'SET LOCAL ROLE tw_attachment_service');
 assert.equal(f.calls.at(-1)?.sql,'COMMIT');
 assert.equal(f.destroyed(),false);
});
test('mismatched scope, file mode or opening state roll back without retry',async()=>{
 for(const value of [{organizationId:principalId,groupId,intakeMode:'files',status:'active'},{organizationId:orgId,groupId,intakeMode:'data_only',status:'active'},{organizationId:orgId,groupId,intakeMode:'files',status:'paused'}]){
  const f=fixture(value);
  await assert.rejects(createFileLifecycle(f.pool,[destination])(verify,{kind:'open',orgId,groupId,revision:3}));
  assert.equal(f.calls.at(-1)?.sql,'ROLLBACK');assert.equal(f.destroyed(),true);
 }
});
test('file command passes saved values only and rejects unexpected submission response',async()=>{
 const f=fixture({submissionId,intakeMode:'files'});
 await createFileLifecycle(f.pool,[destination])(verify,{kind:'command',submissionId,revision:2,command:'submit',values:null});
 assert.deepEqual(f.calls.find(c=>c.sql.includes('service_file_command'))?.params,[submissionId,2,'submit',null,[destination]]);
 const wrong=fixture({submissionId:groupId,intakeMode:'files'});
 await assert.rejects(createFileLifecycle(wrong.pool,[destination])(verify,{kind:'command',submissionId,revision:2,command:'submit',values:null}));
 assert.equal(wrong.calls.at(-1)?.sql,'ROLLBACK');
});
