import {parseUnifiedForm,type UnifiedForm} from './unified-form.ts';
export const MAX_WORKFLOW_BYTES=262144;
const fail=():never=>{throw Error('WORKFLOW_DEFINITION_INVALID');};
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const id=(v:unknown):v is string=>typeof v==='string'&&uuid.test(v);
const version=(v:unknown):v is number=>typeof v==='number'&&Number.isInteger(v)&&v>=1&&v<=2147483647;
const label=(v:unknown):v is string=>typeof v==='string'&&v.trim().length>0&&[...v].length<=80&&!v.includes('\0');
function obj(v:unknown,keys:string):Record<string,unknown>{
 if(!v||typeof v!=='object'||Array.isArray(v)||Object.keys(v).sort().join(',')!==keys)return fail();
 return v as Record<string,unknown>;
}
export type FormTemplate={id:string;definition:UnifiedForm};
export type WorkflowRoute={id:string;kind:'approve'|'reject'}|{id:string;kind:'next_step';targetStepId:string}|{id:string;kind:'next_group';targetGroupId:string;targetVersion:number;targetStepId:string};
export type WorkflowStep={id:string;title:string;allowAdditional:boolean;primary:FormTemplate;additional:FormTemplate[];routes:WorkflowRoute[]};
export type WorkflowDefinition={title:string;steps:WorkflowStep[]};
export function parseWorkflowDefinition(raw:unknown,groupId:string):WorkflowDefinition{
 if(!id(groupId))return fail();
 const serialized=JSON.stringify(raw);
 if(typeof serialized!=='string'||Buffer.byteLength(serialized,'utf8')>MAX_WORKFLOW_BYTES)return fail();
 const p=obj(raw,'steps,title');
 if(!label(p.title)||!Array.isArray(p.steps)||p.steps.length<1)return fail();
 const seen=new Set<string>();
 function take(v:unknown){
  if(!id(v)||seen.has(v))return fail();seen.add(v);return v;
 }
 function form(v:unknown):FormTemplate{
  const f=obj(v,'definition,id');return {id:take(f.id),definition:parseUnifiedForm(f.definition)};
 }
 const steps=p.steps.map((v):WorkflowStep=>{
  const s=obj(v,'additional,allowAdditional,id,primary,routes,title');
  if(!label(s.title)||typeof s.allowAdditional!=='boolean'||!Array.isArray(s.additional)||!Array.isArray(s.routes)||!s.routes.length||(!s.allowAdditional&&s.additional.length))return fail();
  const stepId=take(s.id),primary=form(s.primary),additional=s.additional.map(form);
  const destinations=new Set<string>();
  const routes=s.routes.map((v):WorkflowRoute=>{
   if(!v||typeof v!=='object'||Array.isArray(v))return fail();
   const kind=(v as Record<string,unknown>).kind;
   let route:WorkflowRoute,key:string;
   if(kind==='approve'||kind==='reject'){
    const r=obj(v,'id,kind');route={id:take(r.id),kind};key=kind;
   }else if(kind==='next_step'){
    const r=obj(v,'id,kind,targetStepId');if(!id(r.targetStepId))return fail();route={id:take(r.id),kind,targetStepId:r.targetStepId};key=kind+':'+r.targetStepId;
   }else if(kind==='next_group'){
    const r=obj(v,'id,kind,targetGroupId,targetStepId,targetVersion');
    if(!id(r.targetGroupId)||r.targetGroupId===groupId||!id(r.targetStepId)||!version(r.targetVersion))return fail();
    route={id:take(r.id),kind,targetGroupId:r.targetGroupId,targetVersion:r.targetVersion,targetStepId:r.targetStepId};
    key=kind+':'+r.targetGroupId+':'+r.targetVersion+':'+r.targetStepId;
   }else return fail();
   if(destinations.has(key))return fail();destinations.add(key);return route;
  });
  return {id:stepId,title:s.title,allowAdditional:s.allowAdditional,primary,additional,routes};
 });
 const positions=new Map(steps.map((s,i)=>[s.id,i])),reachable=new Set([steps[0].id]);
 // Forward-only edges give a finite, acyclic local workflow. Every step must
 // be reachable from the entry step; every reachable step has an exit.
 for(const [i,s] of steps.entries()){
  if(!reachable.has(s.id))return fail();
  for(const r of s.routes)if(r.kind==='next_step'){
   const dest=positions.get(r.targetStepId);
   if(dest===undefined||dest<=i)return fail();
   reachable.add(r.targetStepId);
  }
 }
 return {title:p.title,steps};
}
