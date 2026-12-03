import {parseUnifiedForm,validateUnifiedSubmission,type UnifiedField,type UnifiedForm} from './unified-form.ts';
import {validateWorkflowAttachmentSubmission,type WorkflowAttachmentScope} from './workflow-attachments.ts';
const fail=():never=>{throw Error('WORKFLOW_CONDITION_INVALID');};
const obj=(v:unknown):Record<string,unknown>=>{if(!v||typeof v!=='object'||Array.isArray(v))return fail();return v as Record<string,unknown>;};
const keys=(v:Record<string,unknown>,k:string)=>{if(Object.keys(v).sort().join(',')!==k)return fail();};
const id=(v:unknown):v is string=>typeof v==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(v);
const num=(v:unknown):v is number=>typeof v==='number'&&Number.isFinite(v)&&Math.abs(v)<=1e12;
type Operator='eq'|'ne'|'lt'|'lte'|'gt'|'gte'|'contains'|'not_contains';
export type Condition={kind:'all'|'any';rules:Condition[]}|{kind:'compare';fieldId:string;op:Operator;value:string|number};
export type VisibilityRule={fieldId:string;when:Condition};
export type RouteRule={routeId:string;when:Condition};
export type ConditionConfig={visibility:VisibilityRule[];routes:RouteRule[];fallbackRouteIds:string[]};
type Truth=true|false|'unknown';
// Bounded declarative AST; no executable expression or coercion. A shared
// budget across all rules limits depth and total processing work.
export function parseConditionConfig(raw:unknown,formInput:unknown,routeIds:readonly string[]):ConditionConfig{
 const form=parseUnifiedForm(formInput),p=obj(raw);keys(p,'fallbackRouteIds,routes,visibility');
 if(!Array.isArray(routeIds)||!routeIds.every(id)||new Set(routeIds).size!==routeIds.length||!Array.isArray(p.visibility)||!Array.isArray(p.routes)||!Array.isArray(p.fallbackRouteIds)||p.visibility.length>form.fields.length||p.routes.length>routeIds.length||p.fallbackRouteIds.length>routeIds.length)return fail();
 const fields=new Map(form.fields.map((f,i)=>[f.id,{f,i}]));let budget=256;
 function condition(raw:unknown,before:number,depth=0):Condition{
  if(depth>8||--budget<0)return fail();const r=obj(raw);
  if(r.kind==='all'||r.kind==='any'){
   keys(r,'kind,rules');if(!Array.isArray(r.rules)||r.rules.length<2||r.rules.length>32)return fail();
   return {kind:r.kind,rules:r.rules.map(x=>condition(x,before,depth+1))};
  }
  keys(r,'fieldId,kind,op,value');if(r.kind!=='compare'||!id(r.fieldId)||typeof r.op!=='string')return fail();
  const entry=fields.get(r.fieldId);if(!entry||entry.i>=before)return fail();const f=entry.f;
  if(f.type==='number'){
   if(!num(r.value)||!['eq','ne','lt','lte','gt','gte'].includes(r.op))return fail();
  }else if(f.type==='select'||f.type==='checkboxes'){
   if(!f.options.some(o=>o.id===r.value)||!(f.type==='select'?['eq','ne']:['contains','not_contains']).includes(r.op))return fail();
  }else return fail();
  return {kind:'compare',fieldId:r.fieldId,op:r.op as Operator,value:r.value as string|number};
 }
 const seen=new Set<string>();
 const visibility=p.visibility.map(raw=>{const r=obj(raw);keys(r,'fieldId,when');if(!id(r.fieldId)||seen.has(r.fieldId))return fail();const target=fields.get(r.fieldId);if(!target)return fail();seen.add(r.fieldId);return {fieldId:r.fieldId,when:condition(r.when,target.i)};});
 const used=new Set<string>();
 const routes=p.routes.map(raw=>{const r=obj(raw);keys(r,'routeId,when');if(!id(r.routeId)||!routeIds.includes(r.routeId)||used.has(r.routeId))return fail();used.add(r.routeId);return {routeId:r.routeId,when:condition(r.when,form.fields.length)};});
 const fallbackRouteIds=p.fallbackRouteIds.map(v=>{if(!id(v)||!routeIds.includes(v)||used.has(v))return fail();used.add(v);return v;});
 // No silent unconditional route or implicit fallback. A form-only config
 // has no route IDs; an unconditional step explicitly lists all as fallback.
 if(used.size!==routeIds.length)return fail();
 return {visibility,routes,fallbackRouteIds};
}
// Internal typed evaluator; callers must validate the rule and operand domain.
export function evaluateValidatedCondition(c:Condition,answers:Readonly<Record<string,unknown>>):Truth{
 if(c.kind==='all'||c.kind==='any'){
  const results=c.rules.map(r=>evaluateValidatedCondition(r,answers));
  if(c.kind==='all')return results.includes(false)?false:results.includes('unknown')?'unknown':true;
  return results.includes(true)?true:results.includes('unknown')?'unknown':false;
 }
 if(c.kind!=='compare')return fail();
 const x=Object.hasOwn(answers,c.fieldId)?answers[c.fieldId]:undefined;
 if(x===null||x===undefined)return 'unknown';
 switch(c.op){
  case 'eq':return x===c.value;case 'ne':return x!==c.value;
  case 'lt':case 'lte':case 'gt':case 'gte':
   if(!num(x)||!num(c.value))return fail();
   return c.op==='lt'?x<c.value:c.op==='lte'?x<=c.value:c.op==='gt'?x>c.value:x>=c.value;
  case 'contains':case 'not_contains':if(!Array.isArray(x))return fail();return c.op==='contains'?x.includes(c.value):!x.includes(c.value);
 }
}
function project(form:UnifiedForm,config:ConditionConfig,rawAnswers:unknown){
 const {answers}=validateUnifiedSubmission(form,rawAnswers,[],false),visible:UnifiedField[]=[],effective:Record<string,unknown>={},hiddenFieldIds:string[]=[];
 const rules=new Map(config.visibility.map(v=>[v.fieldId,v.when]));
 for(const f of form.fields){const rule=rules.get(f.id);if(rule&&evaluateValidatedCondition(rule,effective)!==true){hiddenFieldIds.push(f.id);continue;}visible.push(f);if(Object.hasOwn(answers,f.id))effective[f.id]=answers[f.id];}
 return {form:{...form,fields:visible},answers:effective,hiddenFieldIds};
}
export function previewConditionalForm(formInput:unknown,rawConfig:unknown,routeIds:readonly string[],answers:unknown){
 const form=parseUnifiedForm(formInput),config=parseConditionConfig(rawConfig,form,routeIds),p=project(form,config,answers);
 return {visibleFieldIds:p.form.fields.map(f=>f.id),hiddenFieldIds:p.hiddenFieldIds,answers:p.answers};
}
// Caller must supply the sealed template and complete, authorized canonical
// storage snapshot under lock. Hidden files are never silently dropped/released.
export function validateConditionalSubmission(scope:WorkflowAttachmentScope,formInput:unknown,rawConfig:unknown,routeIds:readonly string[],answers:unknown,snapshot:unknown,complete:boolean){
 if(typeof complete!=='boolean')return fail();
 const form=parseUnifiedForm(formInput),config=parseConditionConfig(rawConfig,form,routeIds),p=project(form,config,answers);
 if(p.hiddenFieldIds.some(k=>Object.hasOwn(obj(answers),k)))return fail();
 const full=validateWorkflowAttachmentSubmission(scope,form,answers,snapshot,false),hidden=new Set(p.hiddenFieldIds);
 const cleanupRequired=full.fields.filter(f=>hidden.has(f.fieldId)&&(f.committed+f.pending)>0).map(f=>f.fieldId);
 if(complete&&(cleanupRequired.length||full.pendingCount))return fail();
 const attachments=full.attachments.filter(a=>!hidden.has(a.fieldId));
 const result=validateUnifiedSubmission(p.form,p.answers,attachments,complete);
 return {...result,attachments,visibleFieldIds:p.form.fields.map(f=>f.id),hiddenFieldIds:p.hiddenFieldIds,cleanupRequired,pendingCount:full.pendingCount};
}
// Only after canonical acceptance. A hidden/missing operand is unknown, not
// false. A fallback is eligible only if EVERY explicit rule is false.
export function conditionalRouteIds(formInput:unknown,rawConfig:unknown,routeIds:readonly string[],acceptedAnswers:unknown):string[]{
 const form=parseUnifiedForm(formInput),config=parseConditionConfig(rawConfig,form,routeIds),p=project(form,config,acceptedAnswers);
 if(p.hiddenFieldIds.some(k=>Object.hasOwn(obj(acceptedAnswers),k)))return fail();
 return matchingValidatedConditionRouteIds(config,routeIds,p.answers);
}
// Shared evaluation for the bounded static analysis of validated configurations.
export function matchingValidatedConditionRouteIds(config:ConditionConfig,routeIds:readonly string[],answers:Readonly<Record<string,unknown>>):string[]{
 const results=config.routes.map(r=>({id:r.routeId,truth:evaluateValidatedCondition(r.when,answers)}));
 const matched=new Set(results.filter(r=>r.truth===true).map(r=>r.id));
 if(matched.size)return routeIds.filter(r=>matched.has(r));
 if(results.some(r=>r.truth==='unknown'))return [];
 return routeIds.filter(r=>config.fallbackRouteIds.includes(r));
}
