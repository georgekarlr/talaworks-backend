import test from 'node:test';
import assert from 'node:assert/strict';
import {prepareWorkflowSubmissionAttachmentEvidence as prepare} from '../src/workflow/workflow-submission-attachment-evidence.ts';
import type {AttachmentDraftContext} from '../src/workflow/workflow-attachment-preflight.ts';
const u=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const owner={organizationId:u(1),groupId:u(2),applicationId:u(3),applicantId:u(4),visitId:u(5),workflowVersion:2,stepInstanceId:u(6),templateId:u(7),submissionId:u(8)};
const scope={...owner,visitRevision:4,stepRevision:2,submissionRevision:3};
const amount=u(9),proof=u(10),extra=u(11);
const form={title:'Application',instructions:'',fields:[{id:amount,label:'Amount',description:'',required:true,type:'number'},{id:proof,label:'Proof',description:'',required:true,type:'attachment',minFiles:1,maxFiles:2,maxBytes:500,allowedMimeTypes:['application/pdf']},{id:extra,label:'Other',description:'',required:false,type:'attachment',minFiles:0,maxFiles:null,maxBytes:null,allowedMimeTypes:['image/png']}]};
const conditional={config:{visibility:[{fieldId:proof,when:{kind:'compare',fieldId:amount,op:'gte',value:100}}],routes:[],fallbackRouteIds:[]},routeIds:[]};
const row={owner,fieldId:proof,reservationId:u(12),attachmentId:u(14),bytes:100,mime:'application/pdf',state:'committed'};
const other={...row,fieldId:extra,reservationId:u(13),attachmentId:u(15),mime:'image/png'};
const ctx=(rows:unknown[],value=100):AttachmentDraftContext=>({scope,state:'draft',form,answers:{[amount]:value},snapshot:{scope,rows},conditional});
test('submission evidence is deterministic, minimal and pinned to pre-submit scope',()=>{
 const first=prepare(ctx([other,row])),second=prepare(ctx([row,other]));
 assert.deepEqual(first,second);
 assert.deepEqual(first,{scope,attachments:[{attachmentId:row.attachmentId,fieldId:proof,bytes:100,mime:'application/pdf'},{attachmentId:other.attachmentId,fieldId:extra,bytes:100,mime:'image/png'}]});
 assert.deepEqual(prepare({...ctx([row]),conditional:null}).attachments,first.attachments.slice(0,1));
});
test('candidate evidence is detached and frozen at every nested level',()=>{
 const s={...scope},r={...row,owner:{...owner}},rows=[r];
 const evidence=prepare({...ctx(rows),scope:s,snapshot:{scope:s,rows}});
 s.visitRevision++;r.bytes=1;rows.length=0;
 assert.equal(evidence.scope.visitRevision,4);assert.equal(evidence.attachments[0].bytes,100);
 for(const value of [evidence,evidence.scope,evidence.attachments,evidence.attachments[0]])assert.equal(Object.isFrozen(value),true);
});
test('unresolved rows, hidden committed files and missing required evidence block submission',()=>{
 for(const state of ['reserved','unconfirmed','expired','removal_pending'])assert.throws(()=>prepare(ctx([row,{...other,state,attachmentId:null}])));
 assert.throws(()=>prepare(ctx([row],99)));assert.throws(()=>prepare(ctx([])));
 assert.deepEqual(prepare(ctx([{...row,state:'released',attachmentId:null}],99)).attachments,[]);
 assert.throws(()=>prepare({...ctx([row]),answers:{}}));
});
test('stale scope, wrong ownership, leaked storage metadata and non-draft states fail closed',()=>{
 assert.throws(()=>prepare({...ctx([row]),snapshot:{scope:{...scope,visitRevision:5},rows:[row]}}));
 assert.throws(()=>prepare(ctx([{...row,owner:{...owner,applicantId:u(99)}}])));
 assert.throws(()=>prepare(ctx([{...row,objectId:u(99)}])));
 assert.throws(()=>prepare(ctx([row,{...row,reservationId:u(99)}])));
 assert.throws(()=>prepare({...ctx([row]),state:'submitted'} as unknown as AttachmentDraftContext));
});
