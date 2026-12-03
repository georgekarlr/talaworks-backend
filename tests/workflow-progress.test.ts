import test from 'node:test';
import assert from 'node:assert/strict';
import {parseWorkflowProgress,parseWorkflowUnitDetail} from '../src/workflow/workflow-progress.ts';
const id=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const scope={applicationId:id(1),visitId:id(2),stepInstanceId:id(3),submissionId:id(4)};
const progress={...scope,visitRevision:2,stepRevision:1,submissionRevision:2,stepState:'awaiting_submission',submissionState:'draft',kind:'primary',required:true};
const form={title:'Registration',instructions:'',fields:[{id:id(5),type:'short_text',label:'Details',description:'',required:true}]};
const detail={progress,form,answers:{[id(5)]:'Sample'},requestInstructions:'',readyToProceed:false};
test('strict scoped workflow progress accepts a valid draft and rejects drift',()=>{
 assert.deepEqual(parseWorkflowProgress(progress,scope),progress);
 for(const bad of [{...progress,visitRevision:0},{...progress,submissionRevision:2147483648},{...progress,visitId:id(99)},{...progress,stepState:'in_review'},{...progress,required:false},{...progress,providerId:'private'}])assert.throws(()=>parseWorkflowProgress(bad,scope));
});
test('applicant can read draft answers while staff receives null',()=>{
 assert.deepEqual(parseWorkflowUnitDetail(detail,'applicant',scope),detail);
 assert.throws(()=>parseWorkflowUnitDetail(detail,'staff',scope));
 const hidden={...detail,answers:null};
 assert.deepEqual(parseWorkflowUnitDetail(hidden,'staff',scope),hidden);
 assert.throws(()=>parseWorkflowUnitDetail(hidden,'applicant',scope));
});
test('submitted answers validated against pinned form and official review state',()=>{
 const submitted={...detail,progress:{...progress,stepState:'in_review',submissionState:'submitted'}};
 assert.deepEqual(parseWorkflowUnitDetail(submitted,'staff',scope),submitted);
 assert.throws(()=>parseWorkflowUnitDetail({...submitted,answers:{}},'staff',scope));
 assert.throws(()=>parseWorkflowUnitDetail({...detail,readyToProceed:true},'applicant',scope));
 assert.throws(()=>parseWorkflowUnitDetail({...submitted,form:{...form,fields:[...form.fields,{id:id(6),label:'Proof',description:'',type:'attachment',required:false,minFiles:0,maxFiles:null,maxBytes:null,allowedMimeTypes:['application/pdf']}]}},'staff',scope));
});
test('additional requests carry distinct request instructions and scope',()=>{
 const additional={...detail,progress:{...progress,kind:'additional',required:false,stepState:'in_review'},requestInstructions:'Optional clarification',readyToProceed:true};
 assert.deepEqual(parseWorkflowUnitDetail(additional,'applicant',scope),additional);
 assert.throws(()=>parseWorkflowUnitDetail({...additional,requestInstructions:'a'.repeat(2001)},'applicant',scope));
 assert.throws(()=>parseWorkflowProgress({...additional.progress,stepState:'awaiting_submission'},scope));
});
