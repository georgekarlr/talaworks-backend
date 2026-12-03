import test from 'node:test';
import assert from 'node:assert/strict';
import {parseConditionalWorkflowUnitDetail} from '../src/workflow/workflow-conditional-detail.ts';
import type {UnifiedForm} from '../src/workflow/unified-form.ts';
const u=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const scope={applicationId:u(1),visitId:u(2),stepInstanceId:u(3),submissionId:u(4)};
const amount=u(5),details=u(6),fileId=u(7);
const form:UnifiedForm={title:'Application',instructions:'',fields:[{id:amount,label:'Amount',description:'',required:true,type:'number'},{id:details,label:'Details',description:'',required:true,type:'short_text'}]};
const visibilityRules=[{fieldId:details,when:{kind:'compare',fieldId:amount,op:'gte',value:100}}];
const hidden={visibleFieldIds:[amount],hiddenFieldIds:[details]},shown={visibleFieldIds:[amount,details],hiddenFieldIds:[]};
const progress={...scope,visitRevision:2,stepRevision:2,submissionRevision:2,stepState:'in_review',submissionState:'submitted',kind:'primary',required:true};
const base={progress,form,answers:{[amount]:99},requestInstructions:'',readyToProceed:false};
const raw={...base,conditional:{visibilityRules,fieldVisibility:hidden}};
const parse=(x:unknown,access:'applicant'|'staff'='applicant')=>parseConditionalWorkflowUnitDetail(x,access,scope);
test('legacy response remains compatible and advanced submitted visibility is verified',()=>{
 assert.equal(parse({...base,answers:{[amount]:99,[details]:'Details'}}).conditional,null);
 for(const access of ['applicant','staff'] as const){const p=parse(raw,access);assert.deepEqual(p.form,form);assert.deepEqual(p.conditional?.fieldVisibility,hidden);assert.deepEqual(p.answers,base.answers);}
 const accepted={...raw,progress:{...progress,submissionState:'accepted',stepState:'completed'}};
 assert.deepEqual(parse(accepted,'staff').conditional?.fieldVisibility,hidden);
});
test('applicant draft can be incomplete while visible required fields block submitted response',()=>{
 const draft={...raw,progress:{...progress,stepState:'awaiting_submission',submissionState:'draft'},answers:{[amount]:100},conditional:{visibilityRules,fieldVisibility:shown}};
 assert.deepEqual(parse(draft).conditional?.fieldVisibility,shown);
 assert.throws(()=>parse({...draft,progress}));
 assert.deepEqual(parse({...draft,progress,answers:{[amount]:100,[details]:'Complete'}}).conditional?.fieldVisibility,shown);
});
test('staff draft and cancelled additional details redact answers and derived visibility',()=>{
 for(const state of ['draft','cancelled']){const x={...raw,progress:{...progress,kind:'additional',submissionState:state},answers:null,conditional:{visibilityRules,fieldVisibility:null}};
 assert.equal(parse(x,'staff').conditional?.fieldVisibility,null);
 assert.throws(()=>parse({...x,answers:base.answers},'staff'));
 assert.throws(()=>parse({...x,conditional:{visibilityRules,fieldVisibility:hidden}},'staff'));
 }
});
test('reject stale hidden answers, forged or reordered visibility, wrong scope and private extra fields',()=>{
 for(const fieldVisibility of [shown,{visibleFieldIds:[amount,amount],hiddenFieldIds:[details]},{...hidden,extra:true},null])assert.throws(()=>parse({...raw,conditional:{visibilityRules,fieldVisibility}}));
 assert.throws(()=>parse({...raw,answers:{...base.answers,[details]:'Hidden'}}));
 assert.throws(()=>parse({...raw,progress:{...progress,visitId:u(99)}}));
 assert.throws(()=>parse({...raw,conditional:{...raw.conditional,routes:[]}}));
 assert.throws(()=>parse({...raw,conditional:{...raw.conditional,visibilityRules:[{fieldId:amount,when:{kind:'compare',fieldId:details,op:'eq',value:'x'}}]}}));
 assert.throws(()=>parse({...raw,answers:{[amount]:100,[details]:'Complete'},conditional:{visibilityRules,fieldVisibility:{visibleFieldIds:[details,amount],hiddenFieldIds:[]}}}));
});
test('original attachment-bearing form cannot complete even when attachment is hidden',()=>{
 const withFile={...form,fields:[...form.fields,{id:fileId,label:'Proof',description:'',required:true,type:'attachment',minFiles:1,maxFiles:1,maxBytes:null,allowedMimeTypes:['application/pdf']}]};
 const x={...raw,form:withFile,conditional:{visibilityRules:[...visibilityRules,{...visibilityRules[0],fieldId:fileId}],fieldVisibility:{visibleFieldIds:[amount],hiddenFieldIds:[details,fileId]}}};
 assert.throws(()=>parse(x));
 assert.deepEqual(parse({...x,progress:{...progress,submissionState:'draft',stepState:'awaiting_submission'}}).conditional?.fieldVisibility?.hiddenFieldIds,[details,fileId]);
});
