import {parseUnifiedForm,type UnifiedField} from './unified-form.ts';
import {parseConditionConfig,evaluateValidatedCondition,matchingValidatedConditionRouteIds,type Condition,type ConditionConfig} from './workflow-conditions.ts';
import {parseConditionalPreparationGuide,type GuideScope} from './workflow-conditional-guide.ts';
const LIMIT=1e12,STEP_NODES=8192,WORKFLOW_NODES=32768;
const fail=():never=>{throw Error('WORKFLOW_CONDITION_COVERAGE_INVALID');};
type Operand=number|string|string[]|undefined;
type Budget={remaining:number};
export type StepCoverage={status:'covered'|'gap_found'|'inconclusive';exhaustive:boolean;examinedNodes:number;assignments:number;matchedRouteIds:string[];unmatchedRouteIds:string[]|null;gap:{answers:Record<string,unknown>;missingFieldIds:string[]}|null};
// These are synthetic operand assignments, not actual or necessarily complete
// submissions. Ignoring unrelated fields and answer-envelope size overapproximates
// feasible submissions: a gap requires review, never an automatic rejection.
function nextUp(x:number){
 if(x===0)return Number.MIN_VALUE;
 const b=new DataView(new ArrayBuffer(8));b.setFloat64(0,x);
 b.setBigUint64(0,b.getBigUint64(0)+(x>0?1n:-1n));return b.getFloat64(0);
}
function numericRepresentatives(constants:readonly number[]){
 const points=[...new Set([-LIMIT,...constants,LIMIT])].sort((a,b)=>a-b),values:number[]=[];
 for(let i=0;i<points.length;i++){
  const x=points[i];values.push(x);
  if(i+1<points.length){const y=points[i+1],mid=x+(y-x)/2,z=mid>x&&mid<y?mid:nextUp(x);if(z>x&&z<y)values.push(z);}
 }
 return values;
}
function* subsets(options:readonly string[],i=0,selected:string[]=[]):Generator<string[]>{
 if(i===options.length){yield [...selected];return;}
 yield* subsets(options,i+1,selected);selected.push(options[i]);yield* subsets(options,i+1,selected);selected.pop();
}
function* operands(field:UnifiedField,constants:ReadonlySet<string|number>):Generator<Operand>{
 if(!field.required)yield undefined; // null and absent have identical truth
 if(field.type==='number'){yield* numericRepresentatives([...constants] as number[]);return;}
 if(field.type==='select'){yield* field.options.map(o=>o.id);return;}
 if(field.type==='checkboxes'){
  const mentioned=field.options.filter(o=>constants.has(o.id)).map(o=>o.id),other=field.options.find(o=>!constants.has(o.id));
  // All subsets of mentioned choices. Unmentioned choices cannot change
  // truth; one is sufficient to represent a required nonempty selection.
  for(const set of subsets(mentioned)){
   if(set.length||!field.required)yield set;
   else if(other)yield [other.id];
  }
  return;
 }
 return fail();
}
function analyze(formInput:unknown,rawConfig:unknown,routeIds:readonly string[],budget:Budget):StepCoverage{
 const form=parseUnifiedForm(formInput),config=parseConditionConfig(rawConfig,form,routeIds);
 if(!routeIds.length)return fail();
 const visibility=new Map(config.visibility.map(r=>[r.fieldId,r.when])),constants=new Map<string,Set<string|number>>();
 function collect(rule:Condition){
  if(rule.kind!=='compare'){rule.rules.forEach(collect);return;}
  let values=constants.get(rule.fieldId);
  if(!values){values=new Set();constants.set(rule.fieldId,values);const v=visibility.get(rule.fieldId);if(v)collect(v);}
  values.add(rule.value);
 }
 config.routes.forEach(r=>collect(r.when));
 // Only route operands and their transitive visibility dependencies matter.
 // The published order guarantees each visibility rule has earlier operands.
 const fields=form.fields.filter(f=>constants.has(f.id));
 const answers:Record<string,unknown>={},matched=new Set<string>();
 let examinedNodes=0,assignments=0,exhaustive=true,gap:StepCoverage['gap']=null;
 function walk(i:number){
  if(budget.remaining<=0||examinedNodes>=STEP_NODES){exhaustive=false;return;}
  budget.remaining--;examinedNodes++;
  if(i===fields.length){
   assignments++;
   const routes=matchingValidatedConditionRouteIds(config,routeIds,answers);
   routes.forEach(r=>matched.add(r));
   if(!routes.length&&gap===null)gap={answers:{...answers},missingFieldIds:fields.filter(f=>!Object.hasOwn(answers,f.id)).map(f=>f.id)};
   return;
  }
  const f=fields[i],when=visibility.get(f.id);
  if(when&&evaluateValidatedCondition(when,answers)!==true){walk(i+1);return;}
  for(const value of operands(f,constants.get(f.id)!)){
   if(value===undefined)delete answers[f.id];else answers[f.id]=value;
   walk(i+1);delete answers[f.id];
   if(!exhaustive)break;
  }
 }
 walk(0);
 return {status:gap!==null?'gap_found':exhaustive?'covered':'inconclusive',exhaustive,examinedNodes,assignments,matchedRouteIds:routeIds.filter(r=>matched.has(r)),unmatchedRouteIds:exhaustive?routeIds.filter(r=>!matched.has(r)):null,gap};
}
export function analyzeConditionalStepCoverage(formInput:unknown,config:unknown,routeIds:readonly string[]):StepCoverage{
 return analyze(formInput,config,routeIds,{remaining:STEP_NODES});
}
// Pure private review helper. Never use this as admission authorization, a
// cross-group availability check, or a replacement for authoritative SQL.
export function analyzeConditionalWorkflowCoverage(raw:unknown,scope:GuideScope){
 const guide=parseConditionalPreparationGuide(raw,scope),budget={remaining:WORKFLOW_NODES};
 const reachable=new Set([guide.steps[0].stepId]);
 const steps=guide.steps.map(s=>{
  const config:ConditionConfig={visibility:s.primary.fields.flatMap(f=>f.when?[{fieldId:f.field.id,when:f.when}]:[]),routes:s.routes.flatMap(r=>r.condition?[{routeId:r.id,when:r.condition}]:[]),fallbackRouteIds:s.routes.filter(r=>r.condition===null).map(r=>r.id)};
  const result=analyze({title:s.primary.title,instructions:s.primary.instructions,fields:s.primary.fields.map(f=>f.field)},config,s.routes.map(r=>r.id),budget);
  if(reachable.has(s.stepId))for(const r of s.routes)if(r.kind==='next_step'&&(!result.exhaustive||result.matchedRouteIds.includes(r.id)))reachable.add(r.targetStepId);
  return {stepId:s.stepId,...result};
 });
 const unreachableStepIds=guide.steps.filter(s=>!reachable.has(s.stepId)).map(s=>s.stepId);
 return {steps,unreachableStepIds,reviewRequired:unreachableStepIds.length>0||steps.some(s=>s.status!=='covered'||!!s.unmatchedRouteIds?.length)};
}
