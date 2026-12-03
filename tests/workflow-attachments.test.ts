import test from 'node:test';
import assert from 'node:assert/strict';
import {parseWorkflowAttachmentScope,validateWorkflowAttachmentSubmission,type WorkflowAttachmentScope} from '../src/workflow/workflow-attachments.ts';
import type {UnifiedForm} from '../src/workflow/unified-form.ts';
const uid=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const owner={organizationId:uid(1),groupId:uid(2),applicationId:uid(3),applicantId:uid(4),visitId:uid(5),workflowVersion:2,stepInstanceId:uid(6),templateId:uid(7),submissionId:uid(8)};
const scope:WorkflowAttachmentScope={...owner,visitRevision:4,stepRevision:2,submissionRevision:3};
const fieldId=uid(9),optionalId=uid(10),textId=uid(11);
const form:UnifiedForm={title:'Application',instructions:'',fields:[{id:fieldId,label:'Required document',description:'',required:true,type:'attachment',minFiles:1,maxFiles:2,maxBytes:1000000,allowedMimeTypes:['application/pdf']},{id:optionalId,label:'Supporting documents',description:'',required:false,type:'attachment',minFiles:0,maxFiles:null,maxBytes:null,allowedMimeTypes:['image/png']},{id:textId,label:'Reference',description:'',required:true,type:'short_text'}]};
const answers={[textId]:'Reference'};
const row={owner,fieldId,reservationId:uid(12),attachmentId:uid(13),bytes:200,mime:'application/pdf',state:'committed'};
const pending={...row,reservationId:uid(14),attachmentId:null,fieldId:optionalId,mime:'image/png',state:'unconfirmed'};
const run=(rows:unknown[],complete=true,rawAnswers:unknown=answers,actual=scope,sealed:unknown=form)=>validateWorkflowAttachmentSubmission(scope,sealed,rawAnswers,{scope:actual,rows},complete);
test('exact canonical ownership validates unified form and returns only minimal evidence',()=>{
 assert.deepEqual(parseWorkflowAttachmentScope(scope),scope);
 assert.deepEqual(run([row]),{answers,attachmentCount:1,attachments:[{attachmentId:row.attachmentId,fieldId,bytes:200,mime:'application/pdf'}],fields:[{fieldId,committed:1,pending:0},{fieldId:optionalId,committed:0,pending:0}],pendingCount:0});
});
test('every immutable ownership coordinate and current revision is pinned',()=>{
 for(const k of Object.keys(owner) as (keyof typeof owner)[]){const wrong={...owner,[k]:k==='workflowVersion'?3:uid(99)};assert.throws(()=>run([{...row,owner:wrong}]));assert.throws(()=>run([row],true,answers,{...scope,...wrong}));}
 for(const k of ['visitRevision','stepRevision','submissionRevision'] as const)assert.throws(()=>run([row],true,answers,{...scope,[k]:scope[k]+1}));
});
test('pending, expired and removal-pending reservations block completion even for optional fields',()=>{
 for(const state of ['reserved','unconfirmed','expired','removal_pending']){const p={...pending,state};assert.throws(()=>run([row,p]));const draft=run([row,p],false);assert.equal(draft.pendingCount,1);assert.equal(draft.attachmentCount,1);}
});
test('released rows contribute neither requirements nor active limits',()=>{
 const released={...row,attachmentId:null,state:'released'};
 assert.throws(()=>run([released]));
 const live={...row,reservationId:uid(15)};
 assert.equal(run([released,live]).attachmentCount,1);
 assert.equal(run([released,live,{...live,reservationId:uid(16),attachmentId:uid(17)}]).attachmentCount,2);
});
test('policy counts all live reservations; no new file size or count limit for unrestricted fields',()=>{
 const p={...row,attachmentId:null,state:'reserved',reservationId:uid(15)};
 assert.throws(()=>run([row,p,{...p,reservationId:uid(16)}],false));
 for(const bad of [{...row,bytes:1000001},{...row,mime:'image/png'},{...row,fieldId:textId},{...row,fieldId:uid(99)}])assert.throws(()=>run([bad]));
 const extra=Array.from({length:40},(_,i)=>({...pending,reservationId:uid(100+i),attachmentId:uid(200+i),state:'committed',bytes:20000000}));
 assert.equal(run([row,...extra]).attachmentCount,41);
});
test('reject duplicate or fabricated identities, malformed states and leaked private fields',()=>{
 for(const rows of [[row,row],[row,{...row,reservationId:uid(99)}],[{...row,attachmentId:null}],[{...pending,attachmentId:uid(99)}],[{...row,state:'ready'}],[{...row,filename:'private.pdf'}],[{...row,owner:{...owner,extra:true}}],[{...row,bytes:0}],[{...row,bytes:NaN}]])assert.throws(()=>run(rows,false));
 assert.throws(()=>run([row],true,{...answers,[fieldId]:[row.attachmentId]}));
 assert.throws(()=>run([row],true,{}));
 assert.throws(()=>parseWorkflowAttachmentScope({...scope,extra:true}));
});
