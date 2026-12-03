import test from 'node:test';
import assert from 'node:assert/strict';
import {parseGuidedWorkflow,matchingRoutes,preparationGuide} from '../src/workflow/workflow-guidance.ts';
const id=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const group=id(90);
const file={id:id(10),type:'attachment',label:'Identity document',description:'Upload proof of identity.',required:true,minFiles:1,maxFiles:5,maxBytes:10000000,allowedMimeTypes:['application/pdf']};
const select={id:id(11),type:'select',label:'Category',description:'Select category.',required:true,options:[{id:id(12),label:'New'},{id:id(13),label:'Renewal'}]};
const form={title:'Registration',instructions:'Prepare documents first.',fields:[select,file]};
const terminal=(n:number)=>({id:id(n),kind:'approve'});
const next=(n:number,to:number)=>({id:id(n),kind:'next_step',targetStepId:id(to)});
const step=(n:number,routes:unknown[],fields:unknown[])=>({id:id(n),title:'Step '+n,allowAdditional:n===1,primary:{id:id(n+20),definition:{...form,fields}},additional:n===1?[{id:id(30),definition:{...form,fields:[file]}}]:[],routes});
const def={title:'Process',steps:[step(1,[next(40,2),next(41,3)],[select,file]),step(2,[terminal(42)],[file]),step(3,[terminal(43)],[file])]};
const config={overview:'Prepare your documents.',referenceIds:[id(80)],steps:def.steps.map((s,i)=>({stepId:s.id,instructions:'Read instructions.',referenceIds:[id(81+i)],condition:i===0?{fieldId:select.id,choices:[{optionId:id(12),routeIds:[id(40)]},{optionId:id(13),routeIds:[id(41)]}]}:null,routes:s.routes.map((r:any)=>({routeId:r.id,directions:'Follow the next instructions.',allowDocuments:true}))}))};
test('matching required choice produces exactly the configured route',()=>{
 const g=parseGuidedWorkflow(def,config,group);
 assert.deepEqual(matchingRoutes(g,id(1),{[select.id]:id(12)}),[def.steps[0].routes[0]]);
 assert.deepEqual(matchingRoutes(g,id(1),{[select.id]:id(13)}),[def.steps[0].routes[1]]);
 assert.deepEqual(matchingRoutes(g,id(2),{}),def.steps[1].routes);
 assert.throws(()=>matchingRoutes(g,id(1),{}));
 assert.throws(()=>matchingRoutes(g,id(1),{[select.id]:id(99)}));
});
test('every option and every route must be covered without duplicates or foreign routes',()=>{
 const good=config.steps[0].condition!;
 for(const condition of [{...good,choices:[good.choices[0]]},{...good,choices:[good.choices[0],good.choices[0]]},{...good,choices:[good.choices[0],{optionId:id(13),routeIds:[id(40)]}]},{...good,choices:[good.choices[0],{optionId:id(13),routeIds:[id(42)]}]},{...good,choices:[good.choices[0],{optionId:id(13),routeIds:[]}]},{...good,fieldId:file.id}]){
  assert.throws(()=>parseGuidedWorkflow(def,{...config,steps:[{...config.steps[0],condition},...config.steps.slice(1)]},group));
 }
 const optional={...def,steps:[{...def.steps[0],primary:{...def.steps[0].primary,definition:{...form,fields:[{...select,required:false},file]}}},...def.steps.slice(1)]};
 assert.throws(()=>parseGuidedWorkflow(optional,config,group));
});
test('whole guide derives primary and if-requested file requirements from exact forms',()=>{
 const g=preparationGuide(parseGuidedWorkflow(def,config,group));
 assert.equal(g.overview,config.overview);
 assert.deepEqual(g.steps[0].conditionOptions,select.options);
 assert.deepEqual(g.steps[1].conditionOptions,[]);
 assert.deepEqual(g.steps[0].primaryRequirements,[file]);
 assert.deepEqual(g.steps[0].additionalTemplates[0].requirements,[file]);
 assert.equal(g.steps[0].additionalTemplates[0].when,'if_requested');
 assert.equal(g.steps[0].routes[0].allowDocuments,true);
 assert.equal(g.steps[2].routes[0].directions,'Follow the next instructions.');
});
test('guidance must cover exact ordered steps and routes, with opaque unique reference IDs',()=>{
 for(const bad of [{...config,referenceIds:[id(80),id(80)]},{...config,referenceIds:['private.pdf']},{...config,steps:config.steps.slice(1)},{...config,steps:[{...config.steps[0],routes:config.steps[0].routes.slice(1)},...config.steps.slice(1)]},{...config,steps:[{...config.steps[0],routes:[{...config.steps[0].routes[0],directions:'x'.repeat(2001)},config.steps[0].routes[1]]},...config.steps.slice(1)]}])assert.throws(()=>parseGuidedWorkflow(def,bad,group));
});
