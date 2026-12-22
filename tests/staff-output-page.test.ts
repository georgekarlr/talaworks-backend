import test from 'node:test';
import assert from 'node:assert/strict';
import {staffPageRequest,staffPageProjection,staffCommandInput,staffCommandReceipt} from '../src/http/staff-output-page.ts';
import {createStaffOutputPageRepository} from '../src/storage/staff-output-page-repository.ts';
import type {TransferPool} from '../src/storage/transfer-repository.ts';
const uid=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const submissionId=uid(1),draftId=uid(2),slotId=uid(3),reservationId=uid(4);
const summary={submissionId,caseRevision:7,policy:'required_files',draftId,revision:2,released:false,activeCount:102,blockingCount:1,slotCounts:[{slotId,activeCount:102,committedCount:101}],outputRequirementsMet:false,canReviewRelease:false};
const slot={slotId,label:'Document',minFiles:101,maxFiles:null,maxBytes:null,allowedMimeTypes:['application/pdf']};
const item={reservationId,slotId,bytes:10,mime:'application/pdf',status:'committed',canRemove:true};
const page={summary,slots:[slot],items:[item],allowedCommands:[],nextCursor:reservationId};
const request=staffPageRequest(submissionId,new URLSearchParams('caseRevision=7&limit=1'));
const command=staffCommandInput({caseRevision:7,command:{kind:'remove',draftId,reservationId,revision:2,confirm:true}});
const receipt={kind:'remove',submissionId,caseRevision:7,draftId,revision:3,released:false};
test('staff page requires known draft revision after cursor and validates full set',()=>{
 assert.equal(request.discover,true);assert.equal(request.revision,null);
 for(const q of ['limit=1','caseRevision=07&limit=1','caseRevision=7&limit=1&after='+reservationId,'caseRevision=7&caseRevision=7&limit=1','caseRevision=7&revision=0&limit=1'])assert.throws(()=>staffPageRequest(submissionId,new URLSearchParams(q)));
 assert.deepEqual(staffPageProjection(page,request),page);
 for(const bad of [{...page,allowedCommands:['approve_release']},{...page,allowedCommands:['take_over']},{...page,summary:{...summary,caseRevision:8}},{...page,items:[{...item,objectId:uid(9)}]},{...page,nextCursor:uid(9)},{...page,summary:{...summary,blockingCount:0}}])assert.throws(()=>staffPageProjection(bad,request));
 assert.throws(()=>staffPageProjection(page,{...request,discover:false,revision:1}));
 assert.throws(()=>staffPageProjection(page,{...request,discover:false,revision:2,after:reservationId}));
});
test('staff command receipt rejects mismatched scope, unknown metadata and unexpected revisions',()=>{
 assert.deepEqual(staffCommandReceipt(receipt,submissionId,command),receipt);
 for(const bad of [{...receipt,items:[]},{...receipt,revision:2},{...receipt,caseRevision:8},{...receipt,kind:'create'},{...receipt,released:true},{...receipt,draftId:uid(9)}])assert.throws(()=>staffCommandReceipt(bad,submissionId,command));
 assert.throws(()=>staffCommandInput({caseRevision:7,command:{kind:'create',caseRevision:8}}));
});
test('repository uses only scoped bounded SQL wrappers and commits validated receipts',async()=>{
 const calls:{sql:string;params:readonly unknown[]|undefined}[]=[];
 const pool:TransferPool={async connect(){return {async query(sql,params){calls.push({sql,params});return {rows:sql.includes('attachment_bind_runtime')?[{ready:true}]:sql.includes('service_staff_output_page')?[{value:page}]:sql.includes('service_staff_output_command')?[{value:receipt}]:[]};},release(){}};}};
 const repo=createStaffOutputPageRepository(pool,async()=>({principalId:uid(8),sessionId:uid(9)}),[{destinationId:uid(7),mode:'talaworks_managed',fingerprint:'a'.repeat(64)}]);
 assert.deepEqual(await repo.page(request),page);
 assert.deepEqual(await repo.command(submissionId,7,command.command),receipt);
 assert.deepEqual(calls.find(x=>x.sql.includes('service_staff_output_page'))?.params,[submissionId,7,null,true,null,1]);
 assert.equal(calls.some(x=>x.sql.includes('staff_output_status')||x.sql.includes('service_output_command(')),false);
 assert.equal(calls.filter(x=>x.sql==='COMMIT').length,2);
});

test('pending rows must fit the pending count of their own slot',()=>{
 const full={...summary.slotCounts[0],committedCount:102};
 const ready={...summary,blockingCount:0,slotCounts:[full],outputRequirementsMet:true,canReviewRelease:true};
 const other={...slot,slotId:uid(8),minFiles:0};
 const mixed={...summary,activeCount:103,slotCounts:[full,{slotId:other.slotId,activeCount:1,committedCount:0}]};
 for(const status of ['reserved','expired','unconfirmed','removal_pending']){
  const pending={...item,status,canRemove:false};
  const valid={...page,items:[pending]};
  assert.deepEqual(staffPageProjection(valid,request).items,[pending]);
  assert.throws(()=>staffPageProjection({...valid,summary:ready,allowedCommands:['approve_release']},request));
  // A pending reservation in a different slot cannot account for this row.
  assert.throws(()=>staffPageProjection({...valid,summary:mixed,slots:[slot,other]},request));
 }
});
