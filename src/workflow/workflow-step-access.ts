import type {WorkflowDefinition} from './workflow-definition.ts';
const fail=():never=>{throw Error('WORKFLOW_STEP_ACCESS_INVALID');};
const id=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(x);
export type StepSelection={mode:'all';stepIds:[]}|{mode:'selected';stepIds:string[]};
export type WorkflowStaffRole='Owner'|'Manager'|'Processor'|'Approver'|'Viewer';
// No restriction means all steps. An explicit empty selection means none.
// This is a UI/contract helper; authorization must be checked in SQL.
export function parseStepSelection(raw:unknown,definition:WorkflowDefinition):StepSelection{
 if(raw===null)return {mode:'all',stepIds:[]};
 if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.keys(raw).sort().join(',')!=='mode,stepIds')return fail();
 const p=raw as Record<string,unknown>;
 if(!Array.isArray(p.stepIds)||!p.stepIds.every(id)||new Set(p.stepIds).size!==p.stepIds.length)return fail();
 if(p.mode==='all'&&p.stepIds.length===0)return {mode:'all',stepIds:[]};
 if(p.mode!=='selected')return fail();
 const allowed=new Set(definition.steps.map(s=>s.id));
 if(p.stepIds.some(s=>!allowed.has(s)))return fail();
 const selected=new Set(p.stepIds);
 return {mode:'selected',stepIds:definition.steps.filter(s=>selected.has(s.id)).map(s=>s.id)};
}
export function authorizedStepIds(definition:WorkflowDefinition,role:WorkflowStaffRole|null,selection:StepSelection):string[]{
 if(role==='Owner')return definition.steps.map(s=>s.id);
 if(role!=='Manager'&&role!=='Processor'&&role!=='Approver')return [];
 const p=parseStepSelection(selection,definition);
 return p.mode==='all'?definition.steps.map(s=>s.id):p.stepIds;
}
export function canProcessStep(definition:WorkflowDefinition,role:WorkflowStaffRole|null,selection:StepSelection,stepId:string,action:'review'|'chat'|'next_step'|'next_group'|'approve'|'reject'):boolean{
 if(!authorizedStepIds(definition,role,selection).includes(stepId))return false;
 if(action==='review'||action==='chat'||action==='next_step')return true;
 if(action==='next_group'||action==='approve'||action==='reject')return role==='Owner'||role==='Manager'||role==='Approver';
 return false;
}
