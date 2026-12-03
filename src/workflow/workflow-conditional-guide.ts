import {parseWorkflowDefinition,type FormTemplate} from './workflow-definition.ts';
import {parseGuidedWorkflow} from './workflow-guidance.ts';
import {parseConditionConfig,type ConditionConfig} from './workflow-conditions.ts';
const fail=():never=>{throw Error('WORKFLOW_CONDITIONAL_GUIDE_INVALID');};
const id=(v:unknown):v is string=>typeof v==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(v);
function obj(v:unknown,keys:string):Record<string,unknown>{if(!v||typeof v!=='object'||Array.isArray(v)||Object.keys(v).sort().join(',')!==keys)return fail();return v as Record<string,unknown>;}
export type GuideScope={organizationId:string;groupId:string;version:number};
function template(raw:unknown,f:FormTemplate,routes:readonly string[]){
 const t=obj(raw,'conditions,templateId');if(t.templateId!==f.id)return fail();
 const cfg=parseConditionConfig(t.conditions,f.definition,routes);
 return cfg;
}
function requirements(f:FormTemplate,c:ConditionConfig){
 const rules=new Map(c.visibility.map(v=>[v.fieldId,v.when]));
 return {templateId:f.id,title:f.definition.title,instructions:f.definition.instructions,
 fields:f.definition.fields.map(field=>({field,when:rules.get(field.id)??null,requirement:field.required?(rules.has(field.id)?'required_if_visible':'required'):(rules.has(field.id)?'optional_if_visible':'optional')}))};
}
// Preparation only: never evaluate guessed answers, promise a destination,
// read a draft or turn published document policy into download permission.
export function parseConditionalPreparationGuide(raw:unknown,expected:GuideScope){
 const p=obj(raw,'conditions,definition,groupId,guidance,kind,organizationId,version');
 if(p.kind!=='conditional'||!id(p.organizationId)||!id(p.groupId)||typeof p.version!=='number'||!Number.isInteger(p.version)||p.version<1||p.version>2147483647||p.organizationId!==expected.organizationId||p.groupId!==expected.groupId||p.version!==expected.version)return fail();
 const d=parseWorkflowDefinition(p.definition,p.groupId),g=p.guidance===null?null:parseGuidedWorkflow(d,p.guidance,p.groupId).guidance;
 if(g&&(g.referenceIds.length||g.steps.some(s=>s.condition!==null||s.referenceIds.length)))return fail();
 const c=obj(p.conditions,'steps'),encoded=JSON.stringify(c);if(Buffer.byteLength(encoded,'utf8')>262144||!Array.isArray(c.steps)||c.steps.length!==d.steps.length)return fail();
 const configs=c.steps;
 return {organizationId:p.organizationId,groupId:p.groupId,version:p.version,title:d.title,overview:g?.overview??'',referenceFilesAvailable:false as const,outcomeFilesAvailable:false as const,
 steps:d.steps.map((s,i)=>{
  const x=obj(configs[i],'additional,primary,stepId');if(x.stepId!==s.id||!Array.isArray(x.additional)||x.additional.length!==s.additional.length)return fail();
  const extra=x.additional,primary=template(x.primary,s.primary,s.routes.map(r=>r.id)),rules=new Map(primary.routes.map(r=>[r.routeId,r.when]));
  return {stepId:s.id,title:s.title,instructions:g?.steps[i].instructions??'',when:i===0?'entry' as const:'if_reached' as const,
   primary:requirements(s.primary,primary),additional:s.additional.map((f,j)=>({...requirements(f,template(extra[j],f,[])),when:'if_requested' as const})),
   routes:s.routes.map((r,j)=>({...r,when:rules.has(r.id)?'if_matched' as const:primary.routes.length?'fallback_if_all_false' as const:'configured' as const,condition:rules.get(r.id)??null,directions:g?.steps[i].routes[j].directions??'',allowDocuments:g?.steps[i].routes[j].allowDocuments??false,advisory:true as const}))};
 })};
}
