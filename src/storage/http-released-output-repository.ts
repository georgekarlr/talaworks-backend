// Candidate only: released pages and server-only download targets, no live registration.
import type {createAttachmentMachineClient} from './attachment-http-identity.ts';
import type {VerifiedActor} from './transfer-repository.ts';
import type {RuntimeDestination} from './destination-manifest.ts';
import type {PrivateObjectStore} from './private-object-store.ts';
import {ATTACHMENT_PAGE_MAX} from '../http/attachment-page.ts';
import {parseReleasedOutputPage} from './released-output-repository.ts';
import {parseDownloadTarget,readCommittedAttachment} from './attachment-download.ts';
const id=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(x);
const fail=():never=>{throw Error('OUTPUT_READ_UNAVAILABLE');};
type Client=Pick<ReturnType<typeof createAttachmentMachineClient>,'releasedOutput'>;
export function createHttpReleasedOutputRepository(client:Client,verify:()=>Promise<VerifiedActor>,submissionId:string,manifest:readonly RuntimeDestination[]){
 if(!id(submissionId)||!Array.isArray(manifest)||manifest.length<1||manifest.length>32)return fail();
 const bound=manifest.map(x=>{
  if(!x||!id(x.destinationId)||!['talaworks_managed','byos'].includes(x.mode)||typeof x.fingerprint!=='string'||!/^[a-f0-9]{64}$/.test(x.fingerprint))return fail();
  return Object.freeze({destinationId:x.destinationId,mode:x.mode,fingerprint:x.fingerprint});
 });
 if(new Set(bound.map(x=>x.destinationId)).size!==bound.length)return fail();
 Object.freeze(bound);
 let pinned:VerifiedActor|undefined;
 async function scope(){
  const actor=await verify();
  if(!actor||!id(actor.principalId)||!id(actor.sessionId)||pinned&&(pinned.principalId!==actor.principalId||pinned.sessionId!==actor.sessionId))return fail();
  pinned={principalId:actor.principalId,sessionId:actor.sessionId};
  return {p_actor:pinned.principalId,p_session:pinned.sessionId,p_manifest:bound};
 }

 async function downloadTarget(attachmentId:string){
  if(!id(attachmentId))return fail();
  const raw=await client.releasedOutput('target',{...await scope(),p_submission:submissionId,p_attachment:attachmentId});
  if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.keys(raw).sort().join(',')!=='attachmentId,bytes,destinationId,generation,mime,objectId,sha256,submissionId')return fail();
  const target=parseDownloadTarget(raw,submissionId,attachmentId);
  if(!bound.some(x=>x.destinationId===target.destinationId))return fail();
  return target;
 }
 return {
  async page(after:string|null,limit:number){
   if(!(after===null||id(after))||!Number.isSafeInteger(limit)||limit<1||limit>ATTACHMENT_PAGE_MAX)return fail();
   const result=await client.releasedOutput('page',{...await scope(),p_submission:submissionId,p_after:after,p_limit:limit});
   return parseReleasedOutputPage(result,{submissionId,after,limit});
  },
  downloadTarget,
  read:(attachmentId:string,resolve:(id:string)=>PrivateObjectStore|undefined,signal:AbortSignal)=>readCommittedAttachment(()=>downloadTarget(attachmentId),resolve,signal)
 };
}
