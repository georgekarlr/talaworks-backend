import {transferTransaction} from './transfer-transaction.ts';
import type {TransferPool,TransactionConnection,VerifiedActor} from './transfer-repository.ts';
import type {RuntimeDestination} from './destination-manifest.ts';
import {parseMultipartWork,validateMultipartScope,type MultipartRepository,type MultipartScope,type MultipartWork,type MultipartEvidence} from './multipart-orchestrator.ts';
import {parseMultipartProgress,parsePartIntent,type PartIntent} from './multipart-contract.ts';
const fail=():never=>{throw Error('MULTIPART_REPOSITORY_UNAVAILABLE');};
const id=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(x);
const opaque=(x:unknown):x is string=>typeof x==='string'&&/^[A-Za-z0-9._-]{1,512}$/.test(x);
// Candidate only: all SQL entry points remain owner-private. This repository
// must not be registered in the runtime until restricted wrappers are granted.
export function createMultipartRepository(pool:TransferPool,verify:()=>Promise<VerifiedActor>,manifest:readonly RuntimeDestination[]):MultipartRepository{
 if(!manifest.length||new Set(manifest.map(m=>m.destinationId)).size!==manifest.length)return fail();
 const bound=manifest.map(m=>({...m}));
 let actor:VerifiedActor|undefined;
 const boundVerify=async()=>{
  const current=await verify();
  if(!id(current?.principalId)||!id(current?.sessionId)||actor&&(actor.principalId!==current.principalId||actor.sessionId!==current.sessionId))return fail();
  actor={...current};return actor;
 };
 const tx=<T>(required:boolean,work:(c:TransactionConnection)=>Promise<T>)=>transferTransaction(pool,boundVerify,required,work,bound);
 async function value(c:TransactionConnection,sql:string,args:readonly unknown[]){
  const q=await c.query(sql,args);if(q.rows.length!==1)return fail();return q.rows[0].value;
 }
 function scoped(w:MultipartWork){
  if(!bound.some(m=>m.destinationId===w.target.destinationId&&m.mode===w.mode&&m.fingerprint===w.fingerprint))return fail();
  return w;
 }
 function args(input:MultipartScope){const s=validateMultipartScope(input);return [s.submissionId,s.draftId,s.reservationId,s.caseRevision,s.revision];}
 async function work(input:MultipartScope,sessionId:string,kind:'status'|'part'|'finish',intent?:PartIntent){
  if(!id(sessionId))return fail();
  const scope=args(input);
  const i=intent?{...intent}:undefined;
  return tx(true,async c=>{
   const w=scoped(parseMultipartWork(await value(c,'SELECT tw_identity.multipart_scoped_work($1::uuid,$2::uuid,$3::uuid,$4::integer,$5::integer,$6::uuid,$7::text,$8::integer,$9::bigint,$10::bigint,$11::text,$12::text) AS value',[...scope,sessionId,kind,i?.partNumber??null,i?.offset??null,i?.bytes??null,i?.sha1??null,i?.sha256??null])));
   if(w.target.sessionId!==sessionId)return fail();
   if(kind==='status'&&w.action!=='status'||kind==='finish'&&!['finish','reconcile_finish','finished'].includes(w.action)||kind==='part'&&!['write','reconcile','confirmed'].includes(w.action))return fail();
   if(i){
    const parsed=parsePartIntent(i,w.target);
    if(w.action==='confirmed'?w.progress.confirmedParts<parsed.partNumber:w.progress.pendingPart!==parsed.partNumber)return fail();
   }
   return w;
  });
 }
 return {
  begin:input=>tx(true,async c=>{
   const w=scoped(parseMultipartWork(await value(c,'SELECT tw_identity.multipart_begin_work($1::uuid,$2::uuid,$3::uuid,$4::integer,$5::integer) AS value',args(input))));
   if(!['start','reconcile_start','status'].includes(w.action))return fail();
   return w;
  }),
  status:(input,sessionId)=>work(input,sessionId,'status'),
  claimPart:(input,sessionId,intent)=>work(input,sessionId,'part',intent),
  beginFinish:(input,sessionId)=>work(input,sessionId,'finish'),
  record:(raw,evidence:MultipartEvidence)=>{
   const w=scoped(parseMultipartWork(raw));
   const t=w.target;
   if(!opaque(evidence.providerId))return fail();
   let partAttempt:string|null=null,n:number|null=null,bytes:number|null=null,sha1:string|null=null,sha256:string|null=null;
   if(evidence.kind==='start'){
    if(!['start','reconcile_start'].includes(w.action)||w.providerId!==null)return fail();
   }else if(evidence.kind==='part'){
    if(!['write','reconcile'].includes(w.action)||w.providerId!==evidence.providerId||w.partAttemptId!==evidence.partAttemptId)return fail();
    const i=parsePartIntent(evidence.intent,t);
    if(i.partNumber!==w.progress.pendingPart)return fail();
    partAttempt=evidence.partAttemptId;n=i.partNumber;bytes=i.bytes;sha1=i.sha1;sha256=i.sha256;
   }else if(evidence.kind==='finish'){
    if(!['finish','reconcile_finish'].includes(w.action)||w.providerId!==evidence.providerId)return fail();
    bytes=t.bytes;sha256=t.sha256;
   }else return fail();
   return tx(false,async c=>{
    const p=parseMultipartProgress(await value(c,'SELECT tw_identity.multipart_record_evidence($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::text,$6::text,$7::text,$8::text,$9::uuid,$10::integer,$11::bigint,$12::text,$13::text) AS value',[t.sessionId,w.transferAttemptId,t.objectId,t.destinationId,w.fingerprint,w.mode,evidence.kind,evidence.providerId,partAttempt,n,bytes,sha1,sha256]));
    if(p.sessionId!==t.sessionId||p.bytes!==t.bytes||p.partBytes!==t.partBytes||p.partCount!==t.partCount||p.confirmedParts<w.progress.confirmedParts||
     evidence.kind==='start'&&p.state==='start_pending'||evidence.kind==='part'&&p.confirmedParts<(n??0)||evidence.kind==='finish'&&p.state!=='finalize_pending')return fail();
    return p;
   });
  }
 };
}
