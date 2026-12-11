// Candidate only. No scheduler, live provider registration or runtime activation.
import type {createAttachmentMachineClient} from './attachment-http-identity.ts';
import type {CleanupBinding} from './byos-cleanup-config.ts';
import type {CleanupRepository,CleanupTarget} from './attachment-cleanup.ts';
const fail=():never=>{throw Error('CLEANUP_REPOSITORY_UNAVAILABLE');};
const id=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(x);
const generation=(x:unknown):x is string=>typeof x==='string'&&/^[A-Za-z0-9._-]{1,512}$/.test(x);
type Client=Pick<ReturnType<typeof createAttachmentMachineClient>,'cleanup'>;
export function createHttpCleanupRepository(client:Client,binding:CleanupBinding,kind:'applicant'|'output'='applicant'):CleanupRepository{
 if(!binding||!id(binding.destinationId)||typeof binding.fingerprint!=='string'||!/^[a-f0-9]{64}$/.test(binding.fingerprint)||!['byos','talaworks_managed'].includes(binding.mode)||!['applicant','output'].includes(kind))return fail();
 const {destinationId,fingerprint,mode}=binding;
 const scope={p_destination:destinationId,p_fingerprint:fingerprint,p_mode:mode};
 let pinned:CleanupTarget|undefined;
 function parse(raw:unknown,reservationId:string):CleanupTarget{
  if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.keys(raw).sort().join(',')!=='cleanupKey,destinationId,generation,objectId,reservationId')return fail();
  const p=raw as Partial<CleanupTarget>;
  if(p.reservationId!==reservationId||p.destinationId!==destinationId||!id(p.cleanupKey)||!id(p.objectId)||!generation(p.generation))return fail();
  return Object.freeze({reservationId,destinationId,cleanupKey:p.cleanupKey,objectId:p.objectId,generation:p.generation});
 }
 return {
  async target(reservationId){
   if(!id(reservationId))return fail();
   pinned=undefined;
   const t=parse(await client.cleanup(kind==='applicant'?'applicantTarget':'outputTarget',{...scope,p_res:reservationId}),reservationId);
   pinned=t;return t;
  },
  async finish(raw){
   if(!raw||!pinned)return fail();
   const t=parse(raw,pinned.reservationId);
   if(t.cleanupKey!==pinned.cleanupKey||t.objectId!==pinned.objectId||t.generation!==pinned.generation)return fail();
   pinned=undefined;
   if(await client.cleanup(kind==='applicant'?'applicantFinish':'outputFinish',{...scope,p_res:t.reservationId,p_key:t.cleanupKey,p_object:t.objectId,p_generation:t.generation})!==true)return fail();
  }
 };
}
