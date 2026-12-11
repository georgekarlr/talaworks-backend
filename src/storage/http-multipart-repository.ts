// Candidate only: no production registration. Provider writes remain outside RPCs.
import type {createAttachmentMachineClient} from './attachment-http-identity.ts';
import type {VerifiedActor} from './transfer-repository.ts';
import type {RuntimeDestination} from './destination-manifest.ts';
import {parseMultipartWork,validateMultipartScope,type MultipartScope,type MultipartRepository,type MultipartWork,type MultipartEvidence} from './multipart-orchestrator.ts';
import {parseMultipartProgress,parsePartIntent,type PartIntent} from './multipart-contract.ts';
const fail=():never=>{throw Error('MULTIPART_REPOSITORY_UNAVAILABLE');};
const id=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(x);
const opaque=(x:unknown):x is string=>typeof x==='string'&&/^[A-Za-z0-9._-]{1,512}$/.test(x);
export type MultipartMachineClient=Pick<ReturnType<typeof createAttachmentMachineClient>,'multipart'>;
export type StaffMultipartMachineClient=Pick<ReturnType<typeof createAttachmentMachineClient>,'staffMultipart'>;
export type MultipartHttpKind='applicant'|'staff';
export function multipartScopeArgs(input:MultipartScope,kind:MultipartHttpKind='applicant'){
 const s=validateMultipartScope(input);
 // Separate paths; neither accepts the other domain's scope.
 if(kind==='applicant'?s.draftId!==null:kind==='staff'?s.draftId===null:true)return fail();
 return {p_submission:s.submissionId,p_draft:s.draftId,p_res:s.reservationId,p_case_revision:s.caseRevision,p_revision:s.revision};
}
export function bindHttpMultipart(verify:()=>Promise<VerifiedActor>,manifest:readonly RuntimeDestination[]){
 if(!Array.isArray(manifest)||!manifest.length||manifest.length>32)return fail();
 const bound=manifest.map(m=>{
  if(!m||!id(m.destinationId)||!['talaworks_managed','byos'].includes(m.mode)||typeof m.fingerprint!=='string'||!/^[a-f0-9]{64}$/.test(m.fingerprint))return fail();
  return {destinationId:m.destinationId,mode:m.mode,fingerprint:m.fingerprint};
 });
 if(new Set(bound.map(m=>m.destinationId)).size!==bound.length)return fail();
 let actor:VerifiedActor|undefined;
 async function actorArgs(){
  const a=await verify();
  if(!id(a?.principalId)||!id(a?.sessionId)||actor&&(actor.principalId!==a.principalId||actor.sessionId!==a.sessionId))return fail();
  actor={principalId:a.principalId,sessionId:a.sessionId};
  return {p_actor:actor.principalId,p_actor_session:actor.sessionId,p_manifest:bound};
 }
 return {bound,actorArgs,scoped(w:MultipartWork){
  if(!bound.some(m=>m.destinationId===w.target.destinationId&&m.mode===w.mode&&m.fingerprint===w.fingerprint))return fail();
  return w;
 }};
}
function createScopedHttpMultipartRepository(client:MultipartMachineClient,context:ReturnType<typeof bindHttpMultipart>,domain:MultipartHttpKind):MultipartRepository{
 const {bound,actorArgs,scoped}=context;
 async function work(input:MultipartScope,sessionId:string,kind:'status'|'part'|'finish',intent?:PartIntent){
  if(!id(sessionId))return fail();
  const scope=multipartScopeArgs(input,domain),i=intent?{...intent}:undefined;
  const w=scoped(parseMultipartWork(await client.multipart('work',{...await actorArgs(),...scope,p_session:sessionId,p_kind:kind,p_part:i?.partNumber??null,p_offset:i?.offset??null,p_bytes:i?.bytes??null,p_sha1:i?.sha1??null,p_sha256:i?.sha256??null})));
  if(w.target.sessionId!==sessionId||kind==='status'&&w.action!=='status'||kind==='finish'&&!['finish','reconcile_finish','finished'].includes(w.action)||kind==='part'&&!['write','reconcile','confirmed'].includes(w.action))return fail();
  if(i){const p=parsePartIntent(i,w.target);if(w.action==='confirmed'?w.progress.confirmedParts<p.partNumber:w.progress.pendingPart!==p.partNumber)return fail();}
  return w;
 }
 return {
  async begin(input){
   const scope=multipartScopeArgs(input,domain);
   const w=scoped(parseMultipartWork(await client.multipart('begin',{...await actorArgs(),...scope})));
   if(!['start','reconcile_start','status'].includes(w.action))return fail();
   return w;
  },
  status:(input,sessionId)=>work(input,sessionId,'status'),
  claimPart:(input,sessionId,intent)=>work(input,sessionId,'part',intent),
  beginFinish:(input,sessionId)=>work(input,sessionId,'finish'),
  async record(raw,evidence:MultipartEvidence){
   const w=scoped(parseMultipartWork(raw)),t=w.target;
   if(!opaque(evidence.providerId))return fail();
   let partAttempt:string|null=null,n:number|null=null,bytes:number|null=null,sha1:string|null=null,sha256:string|null=null;
   if(evidence.kind==='start'){
    if(!['start','reconcile_start'].includes(w.action)||w.providerId!==null)return fail();
   }else if(evidence.kind==='part'){
    if(!['write','reconcile'].includes(w.action)||w.providerId!==evidence.providerId||w.partAttemptId!==evidence.partAttemptId)return fail();
    const i=parsePartIntent(evidence.intent,t);if(i.partNumber!==w.progress.pendingPart)return fail();
    partAttempt=evidence.partAttemptId;n=i.partNumber;bytes=i.bytes;sha1=i.sha1;sha256=i.sha256;
   }else if(evidence.kind==='finish'){
    if(!['finish','reconcile_finish'].includes(w.action)||w.providerId!==evidence.providerId)return fail();
    bytes=t.bytes;sha256=t.sha256;
   }else return fail();
   // Known provider fact can be retained after caller revocation. Machine
   // guard and exact ledger/physical binding are mandatory on the SQL side.
   const p=parseMultipartProgress(await client.multipart('record',{p_manifest:bound,p_session:t.sessionId,p_attempt:w.transferAttemptId,p_object:t.objectId,p_destination:t.destinationId,p_fingerprint:w.fingerprint,p_mode:w.mode,p_kind:evidence.kind,p_provider:evidence.providerId,p_part_attempt:partAttempt,p_number:n,p_bytes:bytes,p_sha1:sha1,p_sha256:sha256}));
   if(p.sessionId!==t.sessionId||p.bytes!==t.bytes||p.partBytes!==t.partBytes||p.partCount!==t.partCount||p.confirmedParts<w.progress.confirmedParts||evidence.kind==='start'&&p.state==='start_pending'||evidence.kind==='part'&&p.confirmedParts<(n??0)||evidence.kind==='finish'&&p.state!=='finalize_pending')return fail();
   return p;
  }
 };
}

export function createHttpMultipartRepository(client:MultipartMachineClient,context:ReturnType<typeof bindHttpMultipart>):MultipartRepository{
 return createScopedHttpMultipartRepository(client,context,'applicant');
}
export function createHttpStaffMultipartRepository(client:StaffMultipartMachineClient,context:ReturnType<typeof bindHttpMultipart>):MultipartRepository{
 return createScopedHttpMultipartRepository({multipart:(operation,args)=>client.staffMultipart(operation,args)},context,'staff');
}
