import test from 'node:test';
import assert from 'node:assert/strict';
import {analyzeConditionalStepCoverage,analyzeConditionalWorkflowCoverage} from '../src/workflow/workflow-condition-coverage.ts';
const u=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const amount=u(1),category=u(2),opt1=u(3),opt2=u(4),a=u(5),b=u(6),fallback=u(7),checks=u(8),flag=u(9),other=u(10);
const number={id:amount,label:'Amount',description:'',required:true,type:'number'};
const choice={id:category,label:'Category',description:'',required:true,type:'select',options:[{id:opt1,label:'One'},{id:opt2,label:'Two'}]};
const checkbox={id:checks,label:'Flags',description:'',required:true,type:'checkboxes',options:[{id:flag,label:'Flag'},{id:other,label:'Other'}]};
const form=(fields:unknown[])=>({title:'Application',instructions:'',fields});
const cmp=(fieldId:string,op:string,value:unknown)=>({kind:'compare',fieldId,op,value});
const all=(...rules:unknown[])=>({kind:'all',rules});
const any=(...rules:unknown[])=>({kind:'any',rules});
const config=(routes:{routeId:string;when:unknown}[],fallbackRouteIds:string[]=[],visibility:unknown[]=[])=>({routes,fallbackRouteIds,visibility});
const rr=(routeId:string,when:unknown)=>({routeId,when});
const analyze=(f:unknown,c:unknown,ids:string[])=>analyzeConditionalStepCoverage(f,c,ids);
test('numeric boundary gaps and adjacent floating-point values are covered precisely',()=>{
 const split=config([rr(a,cmp(amount,'lt',100)),rr(b,cmp(amount,'gt',100))]);
 const gap=analyze(form([number]),split,[a,b]);assert.equal(gap.status,'gap_found');assert.deepEqual(gap.gap?.answers,{[amount]:100});assert.deepEqual(gap.unmatchedRouteIds,[]);
 const adjacent=config([rr(a,cmp(amount,'lte',1)),rr(b,cmp(amount,'gte',1+Number.EPSILON))]);
 const proof=analyze(form([number]),adjacent,[a,b]);assert.equal(proof.status,'covered');assert.equal(proof.exhaustive,true);
 const tiny=config([rr(a,cmp(amount,'lte',0)),rr(b,cmp(amount,'gte',Number.MIN_VALUE))]);assert.equal(analyze(form([number]),tiny,[a,b]).status,'covered');
});
test('optional and transitively hidden operands cannot unlock fallback',()=>{
 const c=config([rr(a,cmp(amount,'gte',100))],[fallback]);
 const optional=analyze(form([{...number,required:false}]),c,[a,fallback]);assert.equal(optional.status,'gap_found');assert.deepEqual(optional.gap?.missingFieldIds,[amount]);
 const hidden=analyze(form([choice,number]),{...c,visibility:[{fieldId:amount,when:cmp(category,'eq',opt2)}]},[a,fallback]);assert.equal(hidden.status,'gap_found');assert.deepEqual(hidden.gap?.answers,{[category]:opt1});
 const safe=analyze(form([choice,number]),config([rr(a,all(cmp(category,'eq',opt2),cmp(amount,'gte',100)))],[fallback],[{fieldId:amount,when:cmp(category,'eq',opt2)}]),[a,fallback]);assert.equal(safe.status,'covered');
});
test('checkbox subsets include required unmentioned options and optional omission',()=>{
 const c=config([rr(a,cmp(checks,'contains',flag))],[fallback]);
 const proof=analyze(form([checkbox]),c,[a,fallback]);assert.equal(proof.status,'covered');assert.deepEqual(proof.matchedRouteIds,[a,fallback]);
 const only=analyze(form([{...checkbox,options:[checkbox.options[0]]}]),c,[a,fallback]);assert.deepEqual(only.unmatchedRouteIds,[fallback]);
 const missing=analyze(form([{...checkbox,required:false}]),c,[a,fallback]);assert.equal(missing.status,'gap_found');assert.deepEqual(missing.gap?.missingFieldIds,[checks]);
});
test('contradictory routes are flagged without declaring impossible conditions matched',()=>{
 const c=config([rr(a,all(cmp(amount,'gt',100),cmp(amount,'lte',100))),rr(b,any(cmp(amount,'lte',100),cmp(amount,'gt',100)))]);
 const proof=analyze(form([number]),c,[a,b]);assert.equal(proof.status,'covered');assert.deepEqual(proof.unmatchedRouteIds,[a]);assert.deepEqual(proof.matchedRouteIds,[b]);
});
test('large checkbox combinations terminate with inconclusive rather than false proof',()=>{
 const options=Array.from({length:20},(_,i)=>({id:u(100+i),label:'Option '+i}));
 const c=config([rr(a,any(...options.map(o=>cmp(checks,'contains',o.id))))],[fallback]);
 const result=analyze(form([{...checkbox,options}]),c,[a,fallback]);assert.equal(result.status,'inconclusive');assert.equal(result.exhaustive,false);assert.equal(result.unmatchedRouteIds,null);assert.equal(result.examinedNodes,8192);
});
test('workflow analysis propagates provably impossible local edges and never guarantees operations',()=>{
 const scope={organizationId:u(20),groupId:u(21),version:1},s1=u(22),s2=u(23),t1=u(24),t2=u(25),last=u(26);
 const f=form([number]),raw={...scope,kind:'conditional',guidance:null,definition:{title:'Workflow',steps:[{id:s1,title:'First',allowAdditional:false,primary:{id:t1,definition:f},additional:[],routes:[{id:a,kind:'next_step',targetStepId:s2},{id:b,kind:'approve'}]},{id:s2,title:'Second',allowAdditional:false,primary:{id:t2,definition:f},additional:[],routes:[{id:last,kind:'approve'}]}]},conditions:{steps:[{stepId:s1,primary:{templateId:t1,conditions:config([rr(a,all(cmp(amount,'gt',100),cmp(amount,'lte',100)))],[b])},additional:[]},{stepId:s2,primary:{templateId:t2,conditions:config([],[last])},additional:[]}]}};
 const result=analyzeConditionalWorkflowCoverage(raw,scope);assert.deepEqual(result.unreachableStepIds,[s2]);assert.equal(result.reviewRequired,true);assert.deepEqual(result.steps[0].unmatchedRouteIds,[a]);
 assert.throws(()=>analyzeConditionalWorkflowCoverage(raw,{...scope,version:2}));
});
