// Candidate, not wired into the public Worker or production runtime.
import type {createAttachmentMachineClient} from './attachment-http-identity.ts';
import {fileLifecycleProjection,type FileLifecycleCall} from './file-lifecycle-repository.ts';
import type {VerifiedActor} from './transfer-repository.ts';
import type {RuntimeDestination} from './destination-manifest.ts';
const id=(v:unknown):v is string=>typeof v==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(v);
const integer=(v:unknown):v is number=>typeof v==='number'&&Number.isSafeInteger(v)&&v>0&&v<2147483647;
const fail=():never=>{throw Error('FILE_LIFECYCLE_UNAVAILABLE');};
type Client=Pick<ReturnType<typeof createAttachmentMachineClient>,'lifecycle'>;
export function createHttpFileLifecycle(client:Client,manifest:readonly RuntimeDestination[]){
 if(!Array.isArray(manifest)||manifest.length<1||manifest.length>32)return fail();
 const bound=manifest.map(x=>{
  if(!x||!id(x.destinationId)||!['talaworks_managed','byos'].includes(x.mode)||typeof x.fingerprint!=='string'||!/^[0-9a-f]{64}$/.test(x.fingerprint))return fail();
  return {destinationId:x.destinationId,mode:x.mode,fingerprint:x.fingerprint};
 });
 if(new Set(bound.map(x=>x.destinationId)).size!==bound.length)return fail();
 return async(verify:()=>Promise<VerifiedActor>,call:FileLifecycleCall)=>{
  if(!call||typeof call!=='object')return fail();
  let args:Record<string,unknown>;
  if(call.kind==='command'){
   if(!id(call.submissionId)||!integer(call.revision)||!['save','submit'].includes(call.command)||(call.command==='submit'?call.values!==null:!call.values||typeof call.values!=='object'||Array.isArray(call.values)))return fail();
   args={p_submission:call.submissionId,p_revision:call.revision,p_command:call.command,p_values:call.values};
  }else{
   if(!id(call.orgId)||!id(call.groupId))return fail();
   args={p_org:call.orgId,p_group:call.groupId};
   switch(call.kind){
    case 'control':case 'form':break;
    case 'open':if(!integer(call.revision))return fail();args.p_revision=call.revision;break;
    case 'create':if(!integer(call.version)||!id(call.key))return fail();args.p_version=call.version;args.p_key=call.key;break;
    default:return fail();
   }
  }
  const actor=await verify();
  if(!actor||!id(actor.principalId)||!id(actor.sessionId))return fail();
  const result=await client.lifecycle(call.kind,{p_actor:actor.principalId,p_session:actor.sessionId,p_manifest:bound,...args});
  return fileLifecycleProjection(result,call);
 };
}
