// Pure reconciliation of independently observed journal and database history.
// Never creates a journal, authorizes a retry, or changes an accepted head.
import {storageId} from './user-storage-repository-scope.ts';
import {reviewWriterCheckpointHistory,reviewWriterCheckpointAcceptance,WRITER_CHECKPOINT_HISTORY_LIMIT,type WriterCheckpointAcceptanceContext} from './workflow-writer-checkpoint-acceptance-review.ts';
import type {WriterCheckpointHead} from './workflow-writer-collector-checkpoint.ts';
const fail=():never=>{throw Error('WORKFLOW_WRITER_CHECKPOINT_RECONCILIATION_UNVERIFIED');};
const headKeys=['acceptedAt','digest','previousDigest','revision'] as const;
const rowKeys=['acceptedAt','canonicalSnapshot','digest','payload','previousDigest','revision','signature'] as const;
function exact(raw:unknown,keys:readonly string[]){
 if(!raw||typeof raw!=='object'||Array.isArray(raw))return fail();
 const found=Object.keys(raw).sort();
 if(found.length!==keys.length||found.some((k,i)=>k!==keys[i]))return fail();
 return raw as Record<string,unknown>;
}
function sameHead(raw:unknown,head:WriterCheckpointHead){
 const h=exact(raw,headKeys);return headKeys.every(k=>h[k]===head[k]);
}
function sameRow(a:unknown,b:unknown){
 const x=exact(a,rowKeys),y=exact(b,rowKeys);return rowKeys.every(k=>x[k]===y[k]);
}
// The journal must be a coherent, independently authenticated durable read,
// not inferred from the DB tail, a signed proposal, or an old process cache.
// No pending record may be silently discarded, even if the DB append is absent.
export function reviewWriterCheckpointReconciliation(context:WriterCheckpointAcceptanceContext,rawJournal:unknown,rawRows:unknown,now=Date.now()){
 try{
  const journal=exact(rawJournal,['acceptedHead','pending']);
  if(!Array.isArray(rawRows)||rawRows.length<1||rawRows.length>WRITER_CHECKPOINT_HISTORY_LIMIT)return fail();
  const revision=context.expectedHead.revision;
  if(!Number.isSafeInteger(revision)||revision<1||revision>WRITER_CHECKPOINT_HISTORY_LIMIT||!sameHead(journal.acceptedHead,context.expectedHead))return fail();
  if(journal.pending===null){
   const verified=reviewWriterCheckpointHistory(context,rawRows,now);
   return Object.freeze({status:'review-only' as const,state:'consistent-history' as const,acceptedHead:verified.head,pendingHead:null,transitionId:null,
    databaseRevision:verified.verifiedRevisionCount,automaticRetry:false as const,acceptanceAuthorized:false as const,physicalDrain:'unverified' as const,externalWriters:'unverified' as const});
  }
  const p=exact(journal.pending,['fromHead','proposedRow','transitionId']);
  if(!storageId(p.transitionId)||!sameHead(p.fromHead,context.expectedHead)||
   (rawRows.length!==revision&&rawRows.length!==revision+1))return fail();
  // Reverify the accepted prefix against independent pins, then validate the
  // exact root-signed proposed transition; existing exact replay is not pending.
  const plan=reviewWriterCheckpointAcceptance(context,rawRows.slice(0,revision),p.proposedRow,now);
  if(plan.change!=='proposed-append'||!plan.candidate)return fail();
  const appended=rawRows.length===revision+1;
  if(appended&&!sameRow(rawRows[revision],p.proposedRow))return fail();
  // A missing row is not proof the old transaction cannot still commit. A
  // present row is not proof of independent head finalization or quota integrity.
  return Object.freeze({status:'review-only' as const,state:appended?'held-pending-finalization' as const:'held-pending-append' as const,
   acceptedHead:plan.expectedHead,pendingHead:plan.proposedHead,transitionId:p.transitionId,databaseRevision:rawRows.length,
   automaticRetry:false as const,acceptanceAuthorized:false as const,physicalDrain:'unverified' as const,externalWriters:'unverified' as const});
 }catch{return fail();}
}
