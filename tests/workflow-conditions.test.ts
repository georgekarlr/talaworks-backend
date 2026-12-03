import test from 'node:test';
import assert from 'node:assert/strict';
import {parseConditionConfig,previewConditionalForm,validateConditionalSubmission,conditionalRouteIds} from '../src/workflow/workflow-conditions.ts';
import type {UnifiedForm} from '../src/workflow/unified-form.ts';
const u=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const category=u(1),amount=u(2),checks=u(3),details=u(4),file=u(5),standard=u(6),special=u(7),flag=u(8),a=u(9),b=u(10),fallback=u(11);
const form:UnifiedForm={title:'Example',instructions:'',fields:[{id:category,label:'Category',description:'',required:true,type:'select',options:[{id:standard,label:'Standard'},{id:special,label:'Special'}]},{id:amount,label:'Amount',description:'',required:true,type:'number'},{id:checks,label:'Flags',description:'',required:false,type:'checkboxes',options:[{id:flag,label:'Flag'}]},{id:details,label:'Details',description:'',required:true,type:'short_text'},{id:file,label:'Proof',description:'',required:true,type:'attachment',minFiles:1,maxFiles:1,maxBytes:null,allowedMimeTypes:['application/pdf']}]};
const cmp=(fieldId:string,op:string,value:unknown)=>({kind:'compare',fieldId,op,value});
const all=(...rules:unknown[])=>({kind:'all',rules});const any=(...rules:unknown[])=>({kind:'any',rules});
const high=all(cmp(category,'eq',special),cmp(amount,'gte',100));
const config={visibility:[{fieldId:details,when:high},{fieldId:file,when:any(high,cmp(checks,'contains',flag))}],routes:[{routeId:a,when:high},{routeId:b,when:cmp(checks,'contains',flag)}],fallbackRouteIds:[fallback]};
const routes=[a,b,fallback];const basic={[category]:standard,[amount]:99,[checks]:[]};
const owner={organizationId:u(20),groupId:u(21),applicationId:u(22),applicantId:u(23),visitId:u(24),workflowVersion:1,stepInstanceId:u(25),templateId:u(26),submissionId:u(27)};
const scope={...owner,visitRevision:1,stepRevision:1,submissionRevision:1};
const row={owner,fieldId:file,reservationId:u(28),attachmentId:u(29),bytes:20,mime:'application/pdf',state:'committed'};
const validate=(answers:unknown,rows:unknown[],complete=true)=>validateConditionalSubmission(scope,form,config,routes,answers,{scope,rows},complete);
test('nested AND/OR and numeric boundary enable only matching routes in declared order',()=>{
 assert.deepEqual(conditionalRouteIds(form,config,routes,basic),[fallback]);
 assert.deepEqual(conditionalRouteIds(form,config,routes,{...basic,[category]:special,[amount]:100,[checks]:[flag],[details]:'Proof'}),[a,b]);
 assert.deepEqual(conditionalRouteIds(form,config,routes,{...basic,[category]:special,[amount]:99,[checks]:[flag]}),[b]);
});
test('missing operands do not unlock negative comparisons or fallback',()=>{
 assert.deepEqual(conditionalRouteIds(form,config,routes,{[category]:special}),[]);
 const c={visibility:[],routes:[{routeId:a,when:cmp(amount,'ne',100)}],fallbackRouteIds:[fallback]};
 assert.deepEqual(conditionalRouteIds(form,c,[a,fallback],{[category]:standard}),[]);
 assert.throws(()=>conditionalRouteIds(form,c,[a,fallback],{[amount]:'99'}));
});
test('visibility uses prior visible fields and required fields apply only while visible',()=>{
 assert.deepEqual(previewConditionalForm(form,config,routes,basic).hiddenFieldIds,[details,file]);
 assert.equal(validate(basic,[]).attachmentCount,0);
 const expanded={...basic,[category]:special,[amount]:100,[details]:'Explanation'};
 assert.throws(()=>validate(expanded,[]));assert.equal(validate(expanded,[row]).attachmentCount,1);
 assert.throws(()=>validate({...basic,[details]:'stale'},[]));
 assert.deepEqual(previewConditionalForm(form,config,routes,{...basic,[details]:'stale'}).answers,basic);
});
test('hidden committed or pending files require confirmed cleanup before submission',()=>{
 assert.throws(()=>validate(basic,[row]));assert.deepEqual(validate(basic,[row],false).cleanupRequired,[file]);
 for(const state of ['reserved','expired','unconfirmed','removal_pending'])assert.throws(()=>validate(basic,[{...row,state,attachmentId:null}]));
 assert.equal(validate(basic,[{...row,state:'released',attachmentId:null}]).attachmentCount,0);
 assert.throws(()=>validate(basic,[{...row,owner:{...owner,visitId:u(99)}}],false));
});
test('numeric comparison operators are strict, including inclusive boundaries',()=>{
 for(const [op,expected] of [['eq',true],['ne',false],['lt',false],['lte',true],['gt',false],['gte',true]] as const){const c={visibility:[],routes:[{routeId:a,when:cmp(amount,op,100)}],fallbackRouteIds:[fallback]};assert.deepEqual(conditionalRouteIds(form,c,[a,fallback],{...basic,[amount]:100}),[expected?a:fallback]);}
});
test('reject cycles, forward references, unsupported fields, invalid constants and uncovered routes',()=>{
 for(const when of [cmp(details,'eq','x'),cmp(file,'eq','x'),cmp(amount,'gte','100'),cmp(amount,'gte',Infinity),cmp(category,'eq',u(99)),cmp(category,'gt',standard),cmp(u(99),'eq',standard),all(cmp(amount,'eq',1))])assert.throws(()=>parseConditionConfig({...config,visibility:[{fieldId:details,when}]},form,routes));
 assert.throws(()=>parseConditionConfig({...config,visibility:[{fieldId:amount,when:cmp(checks,'contains',flag)}]},form,routes));
 assert.throws(()=>parseConditionConfig({...config,fallbackRouteIds:[]},form,routes));
 assert.throws(()=>parseConditionConfig({...config,fallbackRouteIds:[a,fallback]},form,routes));
 let deep:unknown=high;for(let i=0;i<10;i++)deep=all(deep,high);assert.throws(()=>parseConditionConfig({...config,routes:[{routeId:a,when:deep},config.routes[1]]},form,routes));
});
