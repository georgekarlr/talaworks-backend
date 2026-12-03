import test from 'node:test';
import assert from 'node:assert/strict';
import {parseWorkflowDefinition} from '../src/workflow/workflow-definition.ts';
const id=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const group=id(90),other=id(91);
const definition={title:'Application',instructions:'Complete the required details',fields:[{id:id(99),type:'attachment',label:'Proof of eligibility',description:'Upload a certificate of eligibility.',required:true,minFiles:1,maxFiles:null,maxBytes:null,allowedMimeTypes:['application/pdf']}]};
const template=(n:number)=>({id:id(n),definition});
const step=(n:number,routes:unknown[],allowAdditional=false)=>({id:id(n),title:'Step '+n,allowAdditional,primary:template(n+10),additional:allowAdditional?[template(n+20)]:[],routes});
const next=(n:number,target:number)=>({id:id(n),kind:'next_step',targetStepId:id(target)});
const approve=(n:number)=>({id:id(n),kind:'approve'});
const reject=(n:number)=>({id:id(n),kind:'reject'});
const groupRoute=(n:number)=>({id:id(n),kind:'next_group',targetGroupId:other,targetVersion:2,targetStepId:id(80)});
const graph={title:'Registration',steps:[step(1,[next(31,2),next(32,3)],true),step(2,[next(33,3)]),step(3,[approve(34),reject(35),groupRoute(36)])]};
test('ordered graph with branch, supplemental form and pinned cross-group route is preserved',()=>{
 assert.deepEqual(parseWorkflowDefinition(graph,group),graph);
 assert.deepEqual(parseWorkflowDefinition({title:'Single step',steps:[step(1,[approve(30)])]},group).steps.length,1);
});
test('unreachable, cyclic, unknown or backward step routes fail closed',()=>{
 for(const steps of [[step(1,[approve(31)]),step(2,[approve(32)])],[step(1,[next(31,1)])],[step(1,[next(31,2)]),step(2,[next(32,1)])],[step(1,[next(31,42)])],[step(1,[])],[step(1,[next(31,3)]),step(2,[approve(32)]),step(3,[approve(33)])]])assert.throws(()=>parseWorkflowDefinition({title:'Invalid',steps},group));
});
test('cross-group route needs a different group and exact positive destination version and step',()=>{
 for(const route of [{...groupRoute(36),targetGroupId:group},{...groupRoute(36),targetVersion:0},{...groupRoute(36),targetVersion:1.5},{...groupRoute(36),targetStepId:'latest'}, {...groupRoute(36),targetVersion:2147483648}])assert.throws(()=>parseWorkflowDefinition({title:'Invalid',steps:[step(1,[route])]},group));
});
test('duplicate IDs, duplicate outcomes, disabled supplementary forms and private extras denied',()=>{
 for(const steps of [[step(1,[approve(31),approve(32)])],[step(1,[next(31,2)]),step(2,[approve(31)])],[step(1,[approve(11)])],[{...step(1,[approve(31)]),additional:[template(50)]}],[{...step(1,[approve(31)]),unexpected:'private'}],[step(1,[{...approve(31),targetStepId:id(2)}])]])assert.throws(()=>parseWorkflowDefinition({title:'Invalid',steps},group));
});
test('unified form policy still validates inside workflow templates',()=>{
 const s=step(1,[approve(31)]);
 assert.throws(()=>parseWorkflowDefinition({title:'Invalid',steps:[{...s,primary:{...s.primary,definition:{...definition,fields:[{...definition.fields[0],minFiles:0}]}}}]},group));
 assert.throws(()=>parseWorkflowDefinition({title:'Invalid',steps:[{...s,primary:{...s.primary,definition:{...definition,fields:[]}}}]},group));
});
