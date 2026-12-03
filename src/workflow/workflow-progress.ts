import {parseUnifiedForm,validateUnifiedSubmission,type UnifiedForm} from './unified-form.ts';
const fail=():never=>{throw Error('WORKFLOW_PROGRESS_INVALID');};
const id=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(x);
const rev=(x:unknown):x is number=>typeof x==='number'&&Number.isInteger(x)&&x>=1&&x<=2147483647;
const stepStates=['awaiting_submission','in_review','completed','rejected'] as const;
const unitStates=['awaiting_submission','draft','submitted','accepted','cancelled'] as const;
function obj(x:unknown,keys:string):Record<string,unknown>{if(!x||typeof x!=='object'||Array.isArray(x)||Object.keys(x).sort().join(',')!==keys)return fail();return x as Record<string,unknown>;}
export type WorkflowProgress={applicationId:string;visitId:string;visitRevision:number;stepInstanceId:string;stepRevision:number;stepState:typeof stepStates[number];submissionId:string;submissionRevision:number;submissionState:typeof unitStates[number];kind:'primary'|'additional';required:boolean};
export type WorkflowUnitScope=Pick<WorkflowProgress,'applicationId'|'visitId'|'stepInstanceId'|'submissionId'>;
export function parseWorkflowProgress(raw:unknown,expected?:WorkflowUnitScope):WorkflowProgress{
 const p=obj(raw,'applicationId,kind,required,stepInstanceId,stepRevision,stepState,submissionId,submissionRevision,submissionState,visitId,visitRevision');
 if(!id(p.applicationId)||!id(p.visitId)||!id(p.stepInstanceId)||!id(p.submissionId)||!rev(p.visitRevision)||!rev(p.stepRevision)||!rev(p.submissionRevision)||
 !stepStates.includes(p.stepState as typeof stepStates[number])||!unitStates.includes(p.submissionState as typeof unitStates[number])||!(p.kind==='primary'||p.kind==='additional')||typeof p.required!=='boolean'||p.kind==='primary'&&!p.required)return fail();
 const stepState=p.stepState as WorkflowProgress['stepState'],submissionState=p.submissionState as WorkflowProgress['submissionState'];
 if(p.kind==='primary'&&(submissionState==='cancelled'||stepState==='awaiting_submission'&&!(submissionState==='awaiting_submission'||submissionState==='draft')||stepState==='in_review'&&!(submissionState==='submitted'||submissionState==='accepted'))||p.kind==='additional'&&stepState==='awaiting_submission')return fail();
 const result:WorkflowProgress={applicationId:p.applicationId,visitId:p.visitId,visitRevision:p.visitRevision,stepInstanceId:p.stepInstanceId,stepRevision:p.stepRevision,stepState,submissionId:p.submissionId,submissionRevision:p.submissionRevision,submissionState,kind:p.kind,required:p.required};
 if(expected&&(result.applicationId!==expected.applicationId||result.visitId!==expected.visitId||result.stepInstanceId!==expected.stepInstanceId||result.submissionId!==expected.submissionId))return fail();
 return result;
}
export type WorkflowUnitDetail={progress:WorkflowProgress;form:UnifiedForm;answers:Record<string,unknown>|null;requestInstructions:string;readyToProceed:boolean};
// Only metadata-only completed submissions are supported in this candidate.
// Verified attachment-bearing responses need the future storage-bound contract.
export function parseWorkflowUnitDetail(raw:unknown,access:'applicant'|'staff',expected:WorkflowUnitScope):WorkflowUnitDetail{
 const p=obj(raw,'answers,form,progress,readyToProceed,requestInstructions'),progress=parseWorkflowProgress(p.progress,expected),form=parseUnifiedForm(p.form);
 if(access!=='applicant'&&access!=='staff'||typeof p.requestInstructions!=='string'||[...p.requestInstructions].length>2000||p.requestInstructions.includes('\0')||progress.kind==='primary'&&p.requestInstructions!==''||typeof p.readyToProceed!=='boolean'||p.readyToProceed&&progress.stepState!=='in_review')return fail();
 const completed=progress.submissionState==='submitted'||progress.submissionState==='accepted';
 const hidden=access==='staff'&&!completed;
 if(hidden){if(p.answers!==null)return fail();return {progress,form,answers:null,requestInstructions:p.requestInstructions,readyToProceed:p.readyToProceed};}
 if(completed&&form.fields.some(f=>f.type==='attachment'))return fail();
 const validated=validateUnifiedSubmission(form,p.answers,[],completed);
 return {progress,form,answers:validated.answers,requestInstructions:p.requestInstructions,readyToProceed:p.readyToProceed};
}
