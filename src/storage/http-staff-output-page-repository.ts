// Candidate only: no live SQL wrappers, API registration or production wiring.
import type {createAttachmentMachineClient} from './attachment-http-identity.ts';
import type {VerifiedActor} from './transfer-repository.ts';
import type {RuntimeDestination} from './destination-manifest.ts';
import type {OutputCommand} from './output-management-repository.ts';
import {staffPageRequest,staffPageProjection,staffCommandInput,staffCommandReceipt,type StaffPageRequest} from '../http/staff-output-page.ts';
import {ATTACHMENT_PAGE_MAX} from '../http/attachment-page.ts';
const id=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(x);
const fail=():never=>{throw Error('OUTPUT_MANAGEMENT_UNAVAILABLE');};
type Client=Pick<ReturnType<typeof createAttachmentMachineClient>,'staffOutput'>;
export function createHttpStaffOutputPageRepository(client:Client,verify:()=>Promise<VerifiedActor>,manifest:readonly RuntimeDestination[]){
 if(!Array.isArray(manifest)||manifest.length<1||manifest.length>32)return fail();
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
 return {
  async page(r:StaffPageRequest){
   if(!r||!id(r.submissionId)||!Number.isSafeInteger(r.caseRevision)||!Number.isSafeInteger(r.limit)||r.limit<1||r.limit>ATTACHMENT_PAGE_MAX||!(r.revision===null||Number.isSafeInteger(r.revision))||!(r.after===null||id(r.after))||typeof r.discover!=='boolean'||r.discover!==(r.revision===null))return fail();
   const params=new URLSearchParams({caseRevision:String(r.caseRevision),limit:String(r.limit)});
   if(r.revision!==null)params.set('revision',String(r.revision));
   if(r.after!==null)params.set('after',r.after);
   const request=staffPageRequest(r.submissionId,params);
   const result=await client.staffOutput('page',{...await scope(),p_submission:request.submissionId,p_case_revision:request.caseRevision,p_revision:request.revision,p_discover:request.discover,p_after:request.after,p_limit:request.limit});
   return staffPageProjection(result,request);
  },
  async command(submissionId:string,caseRevision:number,command:OutputCommand){
   if(!id(submissionId))return fail();
   const input=staffCommandInput({caseRevision,command});
   // Do not retry uncertain mutations; rediscover authoritative state.
   const result=await client.staffOutput('command',{...await scope(),p_submission:submissionId,p_case_revision:input.caseRevision,p_command:input.command});
   return staffCommandReceipt(result,submissionId,input);
  },
 };
}
