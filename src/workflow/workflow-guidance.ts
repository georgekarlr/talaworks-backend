import {parseWorkflowDefinition,type WorkflowDefinition,type WorkflowRoute} from './workflow-definition.ts';
import type {AttachmentField} from './unified-form.ts';
// Companion to a sealed workflow version. This candidate is not publication,
// authorization, attachment evidence or an operational route decision.
export const MAX_GUIDANCE_BYTES=262144;
const fail=():never=>{throw Error('WORKFLOW_GUIDANCE_INVALID');};
const id=(v:unknown):v is string=>typeof v==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(v);
const text=(v:unknown,n:number):v is string=>typeof v==='string'&&[...v].length<=n&&!v.includes('\0');
function object(v:unknown,keys:string):Record<string,unknown>{
 if(!v||typeof v!=='object'||Array.isArray(v)||Object.keys(v).sort().join(',')!==keys)return fail();
 return v as Record<string,unknown>;
}
function ids(v:unknown):string[]{
 if(!Array.isArray(v)||!v.every(id)||new Set(v).size!==v.length)return fail();
 return [...v];
}
export type RouteGuidance={routeId:string;directions:string;allowDocuments:boolean};
export type ChoiceCondition={fieldId:string;choices:{optionId:string;routeIds:string[]}[]};
export type StepGuidance={stepId:string;instructions:string;referenceIds:string[];condition:ChoiceCondition|null;routes:RouteGuidance[]};
export type WorkflowGuidance={overview:string;referenceIds:string[];steps:StepGuidance[]};
export type GuidedWorkflow={definition:WorkflowDefinition;guidance:WorkflowGuidance};
// Reference IDs must later resolve to verified, version-scoped, group-owned
// guide assets. Never treat a parsed ID as permission to read or release bytes.
export function parseGuidedWorkflow(definition:unknown,raw:unknown,groupId:string):GuidedWorkflow{
 const d=parseWorkflowDefinition(definition,groupId);
 const serialized=JSON.stringify(raw);
 if(typeof serialized!=='string'||Buffer.byteLength(serialized,'utf8')>MAX_GUIDANCE_BYTES)return fail();
 const p=object(raw,'overview,referenceIds,steps');
 if(!text(p.overview,4000)||!Array.isArray(p.steps)||p.steps.length!==d.steps.length)return fail();
 const refs=ids(p.referenceIds);
 const steps=p.steps.map((v,i):StepGuidance=>{
  const s=object(v,'condition,instructions,referenceIds,routes,stepId'),base=d.steps[i];
  if(s.stepId!==base.id||!text(s.instructions,4000)||!Array.isArray(s.routes)||s.routes.length!==base.routes.length)return fail();
  const routes=s.routes.map((raw,j):RouteGuidance=>{
   const r=object(raw,'allowDocuments,directions,routeId');
   if(r.routeId!==base.routes[j].id||!text(r.directions,2000)||typeof r.allowDocuments!=='boolean')return fail();
   return {routeId:base.routes[j].id,directions:r.directions,allowDocuments:r.allowDocuments};
  });
  let condition:ChoiceCondition|null=null;
  if(s.condition!==null){
   const c=object(s.condition,'choices,fieldId');
   const field=base.primary.definition.fields.find(f=>f.id===c.fieldId);
   // First release: required single-choice field in this step's primary form.
   // No free-text rules, arbitrary expressions, optional or cross-visit answers.
   if(!field||field.type!=='select'||!field.required||!Array.isArray(c.choices)||c.choices.length!==field.options.length)return fail();
   const options=new Set(field.options.map(o=>o.id)),seen=new Set<string>(),used=new Set<string>(),valid=new Set(base.routes.map(r=>r.id));
   const choices=c.choices.map(raw=>{
    const q=object(raw,'optionId,routeIds');
    if(!id(q.optionId)||!options.has(q.optionId)||seen.has(q.optionId))return fail();
    seen.add(q.optionId);
    const routeIds=ids(q.routeIds);
    if(!routeIds.length||routeIds.some(r=>!valid.has(r)))return fail();
    routeIds.forEach(r=>used.add(r));
    return {optionId:q.optionId,routeIds};
   });
   if(used.size!==valid.size)return fail();
   condition={fieldId:field.id,choices};
  }
  return {stepId:base.id,instructions:s.instructions,referenceIds:ids(s.referenceIds),condition,routes};
 });
 return {definition:d,guidance:{overview:p.overview,referenceIds:refs,steps}};
}
// Pure selection helper: authoritative callers MUST load the exact immutable
// accepted primary answers under lock and independently enforce the rule in SQL.
// Missing or unknown selections fail closed; never silently choose a fallback.
export function matchingRoutes(config:GuidedWorkflow,stepId:string,answers:Readonly<Record<string,unknown>>):WorkflowRoute[]{
 const step=config.definition.steps.find(s=>s.id===stepId),g=config.guidance.steps.find(s=>s.stepId===stepId);
 if(!step||!g||!answers||typeof answers!=='object'||Array.isArray(answers))return fail();
 if(g.condition===null)return [...step.routes];
 const c=g.condition,option=Object.hasOwn(answers,c.fieldId)?answers[c.fieldId]:undefined;
 const choice=c.choices.find(q=>q.optionId===option);
 if(!choice)return fail();
 return step.routes.filter(r=>choice.routeIds.includes(r.id));
}
// Guide derives every required attachment from the published template rather
// than maintaining a second, possibly contradictory requirements list.
// Additional template requirements are conditional on a reviewer request.
export function preparationGuide(config:GuidedWorkflow){
 const files=(fields:readonly import('./unified-form.ts').UnifiedField[])=>fields.filter((f):f is AttachmentField=>f.type==='attachment');
 return {title:config.definition.title,overview:config.guidance.overview,referenceIds:[...config.guidance.referenceIds],
 steps:config.definition.steps.map((s,i)=>({stepId:s.id,title:s.title,instructions:config.guidance.steps[i].instructions,
 referenceIds:[...config.guidance.steps[i].referenceIds],formInstructions:s.primary.definition.instructions,primaryRequirements:files(s.primary.definition.fields),
 additionalTemplates:s.additional.map(f=>({templateId:f.id,title:f.definition.title,when:'if_requested' as const,instructions:f.definition.instructions,requirements:files(f.definition.fields)})),
 condition:config.guidance.steps[i].condition,conditionOptions:s.primary.definition.fields.flatMap(f=>f.type==='select'&&f.id===config.guidance.steps[i].condition?.fieldId?f.options.map(o=>({...o})):[]),routes:s.routes.map((r,j)=>({...r,...config.guidance.steps[i].routes[j]}))}))};
}
