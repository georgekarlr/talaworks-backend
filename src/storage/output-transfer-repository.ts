import {transferTransaction} from './transfer-transaction.ts';
import {claimProjection,receipt} from './transfer-projections.ts';
import type {TransferClaim,AttachmentReceipt,TransferRepository} from './attachment-transfer.ts';
import type {TransferPool,TransactionConnection,VerifiedActor} from './transfer-repository.ts';
import type {RuntimeDestination} from './destination-manifest.ts';
export type OutputReceipt=AttachmentReceipt&{draftId:string};
const id=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(x);
const fail=():never=>{throw Error('OUTPUT_TRANSFER_UNAVAILABLE');};
// Not wired to HTTP or granted database access. A separate output cleanup/release
// lifecycle is required before this can be used for real transfers.
export function createOutputTransferRepository(pool:TransferPool,verify:()=>Promise<VerifiedActor>,submissionId:string,draftId:string,manifest:readonly RuntimeDestination[]):TransferRepository<OutputReceipt>{
 if(!id(submissionId)||!id(draftId)||manifest.length===0)return fail();
 const bound=manifest.map(v=>({...v}));
 const tx=<T>(actor:boolean,work:(c:TransactionConnection)=>Promise<T>)=>transferTransaction(pool,verify,actor,work,bound);
 async function row(c:TransactionConnection,sql:string,args:readonly unknown[]){
  const r=await c.query(sql,args);const v=r.rows[0]?.value;
  if(r.rows.length!==1||!v||typeof v!=='object'||Array.isArray(v))return fail();
  return v as Record<string,unknown>;
 }
 // Pin the scope and slot from the trusted claim; no browser-supplied evidence.
 let claimed:{claim:TransferClaim;slotId:string}|undefined;
 return {
  claim:(res,rev)=>tx(true,async c=>{
   if(!id(res)||claimed)return fail();
   const v=await row(c,'SELECT tw_identity.claim_output_attachment($1::uuid,$2::uuid,$3::integer) AS value',[draftId,res,rev]);
   const p=claimProjection(v,res,rev);
   if(v.draftId!==draftId||!id(v.slotId)||!bound.some(x=>x.destinationId===p.destinationId))return fail();
   claimed={claim:p,slotId:v.slotId};
   return p;
  }),
  recordStored:(p,ref)=>tx(false,async c=>{
   if(!claimed||p!==claimed.claim||ref.objectId!==p.objectId||typeof ref.generation!=='string'||!/^[A-Za-z0-9._-]{1,512}$/.test(ref.generation))return fail();
   await c.query('SELECT tw_identity.record_output_stored($1::uuid,$2::uuid,$3::uuid,$4::text)',[p.reservationId,p.attemptId,ref.objectId,ref.generation]);
  }),
  commitVerified:(p,ref,e)=>tx(true,async c=>{
   if(!claimed||p!==claimed.claim||ref.objectId!==p.objectId||e.objectId!==p.objectId||e.bytes!==p.expectedBytes||e.sha256!==p.expectedSha256||e.mime!==p.expectedMime)return fail();
   const v=await row(c,'SELECT tw_identity.commit_verified_output($1::uuid,$2::uuid,$3::uuid,$4::integer,$5::uuid,$6::text,$7::bigint,$8::text,$9::text) AS value',[draftId,p.reservationId,p.attemptId,p.draftRevision,ref.objectId,ref.generation,e.bytes,e.sha256,e.mime]);
   const result=receipt(v,submissionId,p.draftRevision);
   if(v.draftId!==draftId||result.slotId!==claimed.slotId||result.bytes!==p.expectedBytes||result.mime!==p.expectedMime)return fail();
   return {...result,draftId};
  })
 };
}
