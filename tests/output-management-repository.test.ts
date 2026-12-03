import test from 'node:test';
import assert from 'node:assert/strict';
import {createOutputManagementRepository,parseOutputCommand} from '../src/storage/output-management-repository.ts';
import type {TransferPool} from '../src/storage/transfer-repository.ts';
const uid=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const submissionId=uid(1),draftId=uid(2),destinationId=uid(3),slotId=uid(4);
const slot={slotId,label:'Decision document',minFiles:1,maxFiles:1,maxBytes:1024,allowedMimeTypes:['application/pdf']};
const item={reservationId:uid(5),slotId,bytes:100,mime:'application/pdf',status:'committed',canRemove:true};
const status={submissionId,caseRevision:2,policy:'required_files',draftId,revision:1,slots:[slot],items:[item],released:false,allowedCommands:['approve_release']};
const released={...status,caseRevision:3,released:true,items:[{...item,canRemove:false}],allowedCommands:[]};
const command={kind:'approve_release',draftId,caseRevision:2,revision:1,reason:'Reviewed',confirm:true} as const;
function fixture(value:unknown,ready=true){
 const calls:{sql:string;params?:readonly unknown[]}[]=[];let destroy=false;
 const pool:TransferPool={async connect(){return {async query(sql,params){calls.push({sql,params});return {rows:sql.includes('attachment_bind_runtime')?[{ready}]:sql.includes('service_output_command')||sql.includes('staff_output_status')?[{value}]:[]};},release(d){destroy=!!d;}};}};
 return {calls,repo:createOutputManagementRepository(pool,async()=>({principalId:uid(6),sessionId:uid(7)}),submissionId,[{destinationId,mode:'byos',fingerprint:'a'.repeat(64)}]),destroyed:()=>destroy};
}
test('strict command parser rejects missing confirmation, unbounded reason and unknown fields',()=>{
 assert.deepEqual(parseOutputCommand(command),command);
 for(const bad of [{...command,confirm:false},{...command,reason:' '},{...command,reason:'a'.repeat(1001)},{...command,provider:'secret'},{kind:'create',caseRevision:0}])assert.throws(()=>parseOutputCommand(bad));
});
test('bound command returns validated released status in a single transaction',async()=>{
 const f=fixture(released);assert.deepEqual(await f.repo.command(command),released);
 assert.deepEqual(f.calls.find(x=>x.sql.includes('service_output_command'))?.params,[submissionId,JSON.stringify(command)]);
 assert.equal(f.calls.at(-1)?.sql,'COMMIT');assert.equal(f.destroyed(),false);
});
test('wrong scope or unverified response rolls back, and failed manifest stops command',async()=>{
 for(const bad of [{...released,submissionId:uid(9)},{...released,draftId:uid(9)},status,{...released,items:[{...item,canRemove:false,generation:'private'}]},{...released,items:[]}]){
  const f=fixture(bad);await assert.rejects(f.repo.command(command));assert.equal(f.calls.at(-1)?.sql,'ROLLBACK');assert.equal(f.destroyed(),true);
 }
 const f=fixture(released,false);await assert.rejects(f.repo.command(command));assert.equal(f.calls.some(x=>x.sql.includes('service_output_command')),false);
});

test('policy response is a strict enum and slot minimum agrees with the immutable policy',async()=>{
 const optional={...status,policy:'optional_files',slots:[{...slot,minFiles:0}]};
 const statusOnly={...status,policy:'status_only',draftId:null,revision:null,slots:[],items:[],allowedCommands:[]};
 for(const valid of [status,optional,statusOnly]){
  const f=fixture(valid);assert.deepEqual(await f.repo.status(),valid);
  assert.equal(f.calls.at(-1)?.sql,'COMMIT');assert.equal(f.destroyed(),false);
 }
 for(const bad of [{...status,policy:['required_files']},{...status,policy:{value:'required_files'}},{...status,policy:'optional_files'},{...status,slots:[{...slot,minFiles:0}]},{...statusOnly,policy:'required_files'}]){
  const f=fixture(bad);await assert.rejects(f.repo.status());
  assert.equal(f.calls.at(-1)?.sql,'ROLLBACK');assert.equal(f.destroyed(),true);
 }
});
