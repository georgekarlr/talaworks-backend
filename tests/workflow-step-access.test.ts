import test from 'node:test';
import assert from 'node:assert/strict';
import {parseStepSelection,authorizedStepIds,canProcessStep} from '../src/workflow/workflow-step-access.ts';
import type {WorkflowDefinition} from '../src/workflow/workflow-definition.ts';
const id=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const d={title:'Registration',steps:[1,2,3].map(n=>({id:id(n),title:'Step '+n,allowAdditional:false,primary:{id:id(n+10),definition:{title:'Form',instructions:'',fields:[]}},additional:[],routes:[]}))} satisfies WorkflowDefinition;
const all=parseStepSelection(null,d);
test('default all steps for authorized staff, never Viewer or missing role',()=>{
 assert.deepEqual(all,{mode:'all',stepIds:[]});
 for(const role of ['Owner','Manager','Processor','Approver'] as const)assert.deepEqual(authorizedStepIds(d,role,all),[id(1),id(2),id(3)]);
 assert.deepEqual(authorizedStepIds(d,'Viewer',all),[]);
 assert.deepEqual(authorizedStepIds(d,null,all),[]);
});
test('selected steps are normalized in workflow order; empty is explicit denial',()=>{
 const subset=parseStepSelection({mode:'selected',stepIds:[id(3),id(1)]},d);
 assert.deepEqual(subset,{mode:'selected',stepIds:[id(1),id(3)]});
 assert.deepEqual(authorizedStepIds(d,'Manager',subset),[id(1),id(3)]);
 const none=parseStepSelection({mode:'selected',stepIds:[]},d);
 assert.deepEqual(authorizedStepIds(d,'Approver',none),[]);
 assert.deepEqual(authorizedStepIds(d,'Owner',none),[id(1),id(2),id(3)]);
});
test('invalid, duplicate or foreign step selections are rejected',()=>{
 for(const x of [{mode:'all',stepIds:[id(1)]},{mode:'selected',stepIds:[id(99)]},{mode:'selected',stepIds:[id(1),id(1)]},{mode:'selected',stepIds:['not-an-id']},{mode:'selected',stepIds:[],role:'Owner'},{mode:'unknown',stepIds:[]}])assert.throws(()=>parseStepSelection(x,d));
});
test('step authorization narrows rather than elevates role permissions',()=>{
 const s=parseStepSelection({mode:'selected',stepIds:[id(2)]},d);
 assert.equal(canProcessStep(d,'Processor',s,id(2),'next_step'),true);
 assert.equal(canProcessStep(d,'Processor',s,id(2),'approve'),false);
 assert.equal(canProcessStep(d,'Manager',s,id(1),'review'),false);
 assert.equal(canProcessStep(d,'Approver',s,id(2),'reject'),true);
 assert.equal(canProcessStep(d,'Viewer',s,id(2),'chat'),false);
});
