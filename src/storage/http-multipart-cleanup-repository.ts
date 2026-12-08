// Candidate only: separate cleanup machine, no provider mutation inside RPCs.
import type {createAttachmentMachineClient} from './attachment-http-identity.ts';
import type {CleanupBinding} from './byos-cleanup-config.ts';
import {parseCleanupWork,sameCleanupWork,type CleanupWork,type MultipartCleanupRepository} from './multipart-cleanup.ts';
import {parseRecoveryWork,parseReleaseReceipt,checkRecoveredProgress,type MultipartRecoveryRepository} from './multipart-recovery.ts';
const fail=():never=>{throw Error('MULTIPART_CLEANUP_REPOSITORY_UNAVAILABLE');};
const id=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(x);
const opaque=(x:unknown):x is string=>typeof x==='string'&&/^[A-Za-z0-9._-]{1,512}$/.test(x);
type Client=Pick<ReturnType<typeof createAttachmentMachineClient>,'multipartCleanup'>;
function bind(client:Client,binding:CleanupBinding){
 if(!binding||!id(binding.destinationId)||typeof binding.fingerprint!=='string'||!/^[0-9a-f]{64}$/.test(binding.fingerprint)||!['byos','talaworks_managed'].includes(binding.mode))return fail();
 const {destinationId,fingerprint,mode}=binding;
 const scope={p_destination:destinationId,p_fingerprint:fingerprint,p_mode:mode};
 function args(sessionId:string){if(!id(sessionId))return fail();return {...scope,p_session:sessionId};}
 function scoped(w:CleanupWork,sessionId:string){
  if(w.target.sessionId!==sessionId||w.target.destinationId!==destinationId||w.mode!==mode||w.fingerprint!==fingerprint)return fail();
  return w;
 }
 function evidence(w:CleanupWork){
  scoped(w,w.target.sessionId);
  if(!w.cleanupKey||!w.cleanupKind||!w.providerId)return fail();
  return {...args(w.target.sessionId),p_key:w.cleanupKey,p_attempt:w.transferAttemptId,p_object:w.target.objectId,p_provider:w.providerId,p_kind:w.cleanupKind};
 }
 return {args,scoped,evidence,client};
}
export function createHttpMultipartCleanupRepository(client:Client,binding:CleanupBinding):MultipartCleanupRepository{
 const b=bind(client,binding);
 return {
  async begin(sessionId){return b.scoped(parseCleanupWork(await client.multipartCleanup('begin',b.args(sessionId))),sessionId);},
  async recordAbsent(raw){
   const w=parseCleanupWork(raw);
   if(!['cancel','delete','verify_absence'].includes(w.action))return fail();
   const saved=b.scoped(parseCleanupWork(await client.multipartCleanup('absent',b.evidence(w))),w.target.sessionId);
   if(saved.action!=='confirmed'||!sameCleanupWork(w,saved))return fail();
   return saved;
  }
 };
}
export function createHttpMultipartRecoveryRepository(client:Client,binding:CleanupBinding):MultipartRecoveryRepository{
 const b=bind(client,binding);
 return {
  async target(sessionId){
   const r=parseRecoveryWork(await client.multipartCleanup('recoveryTarget',b.args(sessionId)));b.scoped(r.work,sessionId);return r;
  },
  async record(raw,providerId){
   const r=parseRecoveryWork(raw),w=r.work,t=w.target;
   b.scoped(w,t.sessionId);
   if(r.kind==='none'||!opaque(providerId)||w.providerId!==null&&w.providerId!==providerId)return fail();
   const i=r.intent;
   return checkRecoveredProgress(await client.multipartCleanup('recordRecovered',{...b.args(t.sessionId),p_attempt:w.transferAttemptId,p_object:t.objectId,p_kind:r.kind,p_provider:providerId,p_part_attempt:r.partAttemptId,p_number:i?.partNumber??null,p_bytes:r.kind==='finish'?t.bytes:i?.bytes??null,p_sha1:i?.sha1??null,p_sha256:r.kind==='finish'?t.sha256:i?.sha256??null}),r);
  },
  async release(raw){
   const w=parseCleanupWork(raw);
   if(w.action!=='confirmed')return fail();
   return parseReleaseReceipt(await client.multipartCleanup('release',b.evidence(w)),w);
  }
 };
}
