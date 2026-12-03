import test from 'node:test';
import assert from 'node:assert/strict';
import {parseConditionalPreparationGuide} from '../src/workflow/workflow-conditional-guide.ts';
const u=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const scope={organizationId:u(1),groupId:u(2),version:1},s=u(3),second=u(4),primary=u(5),extra=u(6),later=u(7),amount=u(8),file=u(9),optional=u(10),next=u(11),fallback=u(12),approve=u(13);
const form={title:'Application',instructions:'Prepare',fields:[{id:amount,label:'Amount',description:'',required:true,type:'number'},{id:file,label:'Proof',description:'',required:true,type:'attachment',minFiles:1,maxFiles:2,maxBytes:null,allowedMimeTypes:['application/pdf']},{id:optional,label:'Note',description:'',required:false,type:'short_text'}]};
const rule={kind:'compare',fieldId:amount,op:'gte',value:100};
const primaryCfg={visibility:[{fieldId:file,when:rule},{fieldId:optional,when:rule}],routes:[{routeId:next,when:rule}],fallbackRouteIds:[fallback]};
const additionalCfg={visibility:[{fieldId:file,when:{...rule,op:'lt'}}],routes:[],fallbackRouteIds:[]};
const definition={title:'Workflow',steps:[{id:s,title:'Entry',allowAdditional:true,primary:{id:primary,definition:form},additional:[{id:extra,definition:form}],routes:[{id:next,kind:'next_step',targetStepId:second},{id:fallback,kind:'reject'}]},{id:second,title:'Assessment',allowAdditional:false,primary:{id:later,definition:form},additional:[],routes:[{id:approve,kind:'approve'}]}]};
const conditions={steps:[{stepId:s,primary:{templateId:primary,conditions:primaryCfg},additional:[{templateId:extra,conditions:additionalCfg}]},{stepId:second,primary:{templateId:later,conditions:{visibility:[],routes:[],fallbackRouteIds:[approve]}},additional:[]}]};
const guidance={overview:'Prepare',referenceIds:[],steps:definition.steps.map(step=>({stepId:step.id,instructions:'Read first',referenceIds:[],condition:null,routes:step.routes.map(r=>({routeId:r.id,directions:'Next instructions',allowDocuments:true}))}))};
const raw={...scope,kind:'conditional',definition,guidance,conditions};
const parse=(x:unknown)=>parseConditionalPreparationGuide(x,scope);
test('derive ordered required, conditional and optional requirements from actual form rules',()=>{
 const g=parse(raw);assert.deepEqual(g.steps[0].primary.fields.map(f=>f.requirement),['required','required_if_visible','optional_if_visible']);assert.deepEqual(g.steps[0].primary.fields[1].when,rule);assert.equal(g.steps[0].additional[0].when,'if_requested');assert.deepEqual(g.steps[0].additional[0].fields[1].when,{...rule,op:'lt'});assert.equal(g.steps[1].when,'if_reached');assert.equal(g.steps[0].primary.fields[1].field.type,'attachment');
});
test('routes are advisory and fallback explicitly requires all rules false',()=>{
 const g=parse(raw);assert.deepEqual(g.steps[0].routes.map(r=>[r.id,r.when,r.advisory]),[[next,'if_matched',true],[fallback,'fallback_if_all_false',true]]);assert.equal(g.steps[1].routes[0].when,'configured');assert.equal(g.steps[0].routes[0].directions,'Next instructions');assert.equal(g.outcomeFilesAvailable,false);assert.equal(g.referenceFilesAvailable,false);assert.equal(parse({...raw,guidance:null}).overview,'');
});
test('scope and exact sealed template order are checked',()=>{
 for(const bad of [{...raw,version:2},{...raw,groupId:u(99)},{...raw,answers:{}},{...raw,conditions:{steps:[...conditions.steps].reverse()}},{...raw,conditions:{steps:[{...conditions.steps[0],primary:{templateId:extra,conditions:primaryCfg}},conditions.steps[1]]}},{...raw,conditions:{steps:[{...conditions.steps[0],additional:[]},conditions.steps[1]]}}])assert.throws(()=>parse(bad));
});
test('reject legacy conflict, unverified reference IDs and additional route rules',()=>{
 assert.throws(()=>parse({...raw,guidance:{...guidance,referenceIds:[u(99)]}}));assert.throws(()=>parse({...raw,guidance:{...guidance,steps:[{...guidance.steps[0],referenceIds:[u(99)]},guidance.steps[1]]}}));assert.throws(()=>parse({...raw,guidance:{...guidance,steps:[{...guidance.steps[0],condition:{fieldId:amount,choices:[]}},guidance.steps[1]]}}));assert.throws(()=>parse({...raw,conditions:{steps:[{...conditions.steps[0],additional:[{templateId:extra,conditions:primaryCfg}]},conditions.steps[1]]}}));
});
