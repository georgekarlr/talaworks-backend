// Candidate consolidated route selector. Production compatibility-entry is
// intentionally unchanged. The base application has no storage service;
// capability discovery combines its authenticated contract with exact edge gates.
import {dispatchDirectApi,API_ORIGIN} from './direct-api-policy.ts';
import {storageRoute} from './storage-routes.ts';
import {workerStorageFeatures,type StorageCapabilities} from './storage-features.ts';
import {groupReview} from './group-routes.ts';
import {dataReview} from './data-routes.ts';
import {attachmentPlanningReviewed} from './attachment-planning-routes.ts';
import {collectStorageResponse} from './storage-response.ts';
type Dispatch=(request:Request)=>Promise<Response>;
const version='2026-11-30.v1';
const baseKeys=['acceptedInvitationFlow','organizationProfileEditing','organizationOwnershipTransfer','organizationMultiGroupAssignment','groupInvitationAcceptance','groupDirectory','groupIntakeSettings','dataIntake','dataProcessing','attachmentPlanning'] as const;
const storageKeys=['attachmentDownload','fileLifecycle','attachmentPages','draftAttachmentPages','approvalOutputManagement','staffOutputPages','staffOutputTransfers','attachmentMultipart','staffOutputMultipart','approvalOutputDownloads','releasedOutputPages','attachmentTransfer'] as const;
const allKeys=[...baseKeys,...storageKeys].sort().join(',');
function record(x:unknown):x is Record<string,unknown>{return !!x&&typeof x==='object'&&!Array.isArray(x);}
export function projectWorkerCapabilities(raw:unknown,env:Record<string,unknown>,caps:StorageCapabilities){
 if(!record(raw)||Object.keys(raw).sort().join(',')!=='capabilities,contractVersion'||raw.contractVersion!==version||!record(raw.capabilities)||Object.keys(raw.capabilities).sort().join(',')!==allKeys||Object.values(raw.capabilities).some(v=>typeof v!=='boolean'))throw Error('CAPABILITY_CONTRACT_UNAVAILABLE');
 const b=raw.capabilities;
 // Base server is deliberately storage-free. Detect accidental dual wiring.
 if(storageKeys.some(k=>b[k]!==false))throw Error('CAPABILITY_CONTRACT_UNAVAILABLE');
 const group=groupReview(env),data=dataReview(env);
 const directory=b.groupDirectory===true&&group.directory,intake=directory&&b.groupIntakeSettings===true&&group.intake;
 const dataIntake=intake&&b.dataIntake===true&&data.data,processing=dataIntake&&b.dataProcessing===true&&data.processing,planning=processing&&b.attachmentPlanning===true&&attachmentPlanningReviewed(env);
 const f=workerStorageFeatures(env,caps),base=planning&&f.base;
 return {contractVersion:version,capabilities:{
  acceptedInvitationFlow:b.acceptedInvitationFlow===true&&env.TALAWORKS_WORKER_ORGANIZATION_REVIEWED==='true',
  organizationProfileEditing:false,organizationOwnershipTransfer:false,organizationMultiGroupAssignment:false,groupInvitationAcceptance:false,
  groupDirectory:directory,groupIntakeSettings:intake,dataIntake,dataProcessing:processing,attachmentPlanning:planning,
  attachmentDownload:base,fileLifecycle:base,attachmentPages:base,draftAttachmentPages:base,attachmentTransfer:base,
  approvalOutputManagement:false,staffOutputPages:base&&f.staffPages,staffOutputTransfers:base&&f.staffTransfers,
  attachmentMultipart:base&&f.multipart,staffOutputMultipart:base&&f.staffMultipart,
  // Legacy approvalOutputDownloads promises the unbounded list as well as
  // download. The existing paginated flow uses releasedOutputPages instead.
  approvalOutputDownloads:false,releasedOutputPages:base&&f.releasedPages
 }};
}
export async function dispatchCandidateApi(request:Request,env:Record<string,unknown>,frontend:string,caps:StorageCapabilities,base:Dispatch,storage:Dispatch){
 const url=new URL(request.url),headers=new Headers({'cache-control':'no-store','x-content-type-options':'nosniff'});
 if(request.headers.get('origin')===frontend){headers.set('access-control-allow-origin',frontend);headers.set('vary','Origin');}
 const unavailable=()=>Response.json({error:'SERVICE_UNAVAILABLE'},{status:503,headers});
 if(url.origin!==API_ORIGIN||env.TALAWORKS_WORKER_API_REVIEWED!=='true')return unavailable();
 if(storageRoute(url.pathname))return storage(request);
 // Delegate ordinary API admission to the existing policy, preserving its
 // exact allowlist. Never fall back from a disabled storage route to base.
 return dispatchDirectApi(request,env,frontend,async r=>{
  const response=await base(r);
  if(url.pathname!=='/api/v1/capabilities'||r.method!=='GET'||response.status!==200)return response;
  try{
   if(response.headers.get('content-type')?.split(';')[0].trim().toLowerCase()!=='application/json'||response.headers.has('content-encoding')){void response.body?.cancel().catch(()=>{});return unavailable();}
   const bytes=await collectStorageResponse(response,8192,null,AbortSignal.any([r.signal,AbortSignal.timeout(10000)]));
   return Response.json(projectWorkerCapabilities(JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(bytes)),env,caps),{headers});
  }catch{return unavailable();}
 });
}
