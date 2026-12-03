import test from 'node:test';
import assert from 'node:assert/strict';
import {draftPageProjection,draftPageRequest} from '../src/http/draft-attachment-page.ts';
const uid=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const slot={slotId:uid(1),label:'Document',minFiles:1,maxFiles:102,maxBytes:null,allowedMimeTypes:['application/pdf']};
const row={reservationId:uid(3),slotId:slot.slotId,bytes:10,mime:'application/pdf',expiresAt:1000,status:'committed',attachmentId:uid(4),canRemove:true};
const summary={submissionId:uid(2),revision:7,ruleVersion:1,canUpload:true,allocationWithinQuota:true,activeCount:102,blockingCount:1,attachmentRequirementsMet:false,slotCounts:[{slotId:slot.slotId,activeCount:102,committedCount:101}]};
const response={summary,slots:[slot],cleanupAvailable:true,items:[row],nextCursor:row.reservationId};
const request=draftPageRequest(uid(2),new URLSearchParams('revision=7&limit=1'));
test('draft page query validates revision and cursor strictly',()=>{
 assert.deepEqual(request,{submissionId:uid(2),revision:7,limit:1,after:null});
 for(const query of ['limit=1','revision=0&limit=1','revision=07&limit=1','revision=7&revision=7&limit=1','revision=2147483647&limit=1','revision=7&limit=101','revision=7&limit=1&other=1'])assert.throws(()=>draftPageRequest(uid(2),new URLSearchParams(query)));
});
test('draft page projection retains global blocker and rejects unsafe or inconsistent responses',()=>{
 assert.deepEqual(draftPageProjection(response,request),response);
 for(const bad of [
  {...response,summary:{...summary,revision:8}},
  {...response,summary:{...summary,submissionId:uid(9)}},
  {...response,summary:{...summary,attachmentRequirementsMet:true}},
  {...response,summary:{...summary,blockingCount:0}},
  {...response,items:[{...row,filename:'private.pdf'}]},
  {...response,items:[{...row,slotId:uid(9)}]},
  {...response,nextCursor:uid(9)},
  {...response,items:[row,row]},
  {...response,cleanupAvailable:false}
 ])assert.throws(()=>draftPageProjection(bad,request));
 assert.throws(()=>draftPageProjection(response,{...request,after:row.reservationId}));
});
