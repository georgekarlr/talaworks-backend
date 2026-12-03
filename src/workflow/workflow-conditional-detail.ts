import {parseWorkflowProgress,parseWorkflowUnitDetail,type WorkflowUnitDetail,type WorkflowUnitScope} from './workflow-progress.ts';
import {parseUnifiedForm} from './unified-form.ts';
import {parseConditionConfig,previewConditionalForm,type VisibilityRule} from './workflow-conditions.ts';
const fail=():never=>{throw Error('WORKFLOW_CONDITIONAL_DETAIL_INVALID');};
function record(v:unknown):Record<string,unknown>{if(!v||typeof v!=='object'||Array.isArray(v))return fail();return v as Record<string,unknown>;}
function keys(v:Record<string,unknown>,k:string){if(Object.keys(v).sort().join(',')!==k)return fail();}
function sameIds(raw:unknown,ids:readonly string[]){return Array.isArray(raw)&&raw.length===ids.length&&raw.every((x,i)=>x===ids[i]);}
export type FieldVisibility={visibleFieldIds:string[];hiddenFieldIds:string[]};
export type ConditionalWorkflowUnitDetail=WorkflowUnitDetail&{conditional:null|{visibilityRules:VisibilityRule[];fieldVisibility:FieldVisibility|null}};
// Private response parser. Full sealed form for editing; the visibility IDs
// select the rendered fields. Staff drafts carry neither answers nor derived IDs.
// Route definitions and conditions are intentionally absent from this response.
export function parseConditionalWorkflowUnitDetail(raw:unknown,access:'applicant'|'staff',expected:WorkflowUnitScope):ConditionalWorkflowUnitDetail{
 const p=record(raw);
 if(!Object.hasOwn(p,'conditional'))return {...parseWorkflowUnitDetail(p,access,expected),conditional:null};
 keys(p,'answers,conditional,form,progress,readyToProceed,requestInstructions');
 const {conditional,...base}=p,progress=parseWorkflowProgress(base.progress,expected),form=parseUnifiedForm(base.form),c=record(conditional);
 keys(c,'fieldVisibility,visibilityRules');
 const config=parseConditionConfig({visibility:c.visibilityRules,routes:[],fallbackRouteIds:[]},form,[]);
 const completed=progress.submissionState==='submitted'||progress.submissionState==='accepted';
 if(access==='staff'&&!completed){
  if(c.fieldVisibility!==null)return fail();
  return {...parseWorkflowUnitDetail(base,access,expected),conditional:{visibilityRules:config.visibility,fieldVisibility:null}};
 }
 // Match current SQL restriction even if all original attachment fields hide.
 if(completed&&form.fields.some(f=>f.type==='attachment'))return fail();
 const computed=previewConditionalForm(form,config,[],base.answers),snapshot=record(c.fieldVisibility);
 keys(snapshot,'hiddenFieldIds,visibleFieldIds');
 if(!sameIds(snapshot.visibleFieldIds,computed.visibleFieldIds)||!sameIds(snapshot.hiddenFieldIds,computed.hiddenFieldIds)||computed.hiddenFieldIds.some(k=>Object.hasOwn(record(base.answers),k)))return fail();
 const visible=new Set(computed.visibleFieldIds),projected={...form,fields:form.fields.filter(f=>visible.has(f.id))};
 const parsed=parseWorkflowUnitDetail({...base,form:projected},access,expected);
 return {...parsed,form,conditional:{visibilityRules:config.visibility,fieldVisibility:{visibleFieldIds:computed.visibleFieldIds,hiddenFieldIds:computed.hiddenFieldIds}}};
}
