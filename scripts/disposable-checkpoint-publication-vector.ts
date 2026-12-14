// Disposable synthetic fixture vector/replay only. No database or network I/O.
// No private key, authentic signature, real issuer, or publication permission.
import {createHash} from 'node:crypto';
import {checkpointSigningMessage,checkpointRecordDigest} from '../src/storage/workflow-checkpoint-lifecycle-review.ts';
import {prepareCheckpointPublicationAttempt,reviewCheckpointPublicationRecovery} from '../src/storage/workflow-checkpoint-publication-attempt-review.ts';

const fail=():never=>{throw Error('INVALID_DISPOSABLE_PUBLICATION_VECTOR');};
const hash=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{64}$/.test(v);
const number=(v:unknown,min:number,max:number):number=>{
 if(typeof v!=='string'||!/^(0|[1-9][0-9]*)$/.test(v))return fail();
 const n=Number(v);if(!Number.isSafeInteger(n)||n<min||n>max)return fail();return n;
};
const id=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const hex=(v:string)=>Buffer.from(v,'utf8').toString('hex');
const sha=(v:string)=>createHash('sha256').update(v,'utf8').digest('hex');
function vector(attempt:unknown,revision:unknown,previous:unknown,tag:unknown,snapshot:unknown){
 const attemptId=id(number(attempt,1,999999)),rev=number(revision,3,128);
 if(!hash(previous)||typeof tag!=='string'||! /^[a-f0-9]$/.test(tag)||typeof snapshot!=='string')return fail();
 const parts=snapshot.split('|');
 if(parts.length!==3||!hash(parts[2]))return fail();
 const snapshotGeneration=number(parts[0],0,4096),registryCount=number(parts[1],0,4096),snapshotDigest=parts[2];
 // The fixture intentionally uses an empty manifest and its synthetic snapshot
 // digest in place of the true registry head. No full signed review is claimed.
 const body={streamId:id(900),issuerId:id(901),revision:rev,previousDigest:previous,registryCount,registryHead:snapshotDigest,namespaces:[],issuedAt:100000,expiresAt:120000};
 const signature=tag.repeat(128),candidateSigningMessage=checkpointSigningMessage(body),candidateDigest=checkpointRecordDigest({body,signature});
 const envelope={attemptId,signature,snapshotGeneration,snapshotDigest,candidate:{status:'publication-candidate-references-only',execution:'disabled',streamId:body.streamId,expectedRevision:rev-1,expectedCheckpointDigest:previous,candidateRevision:rev,candidateDigest,candidateSigningMessage,registryCount,registryHead:snapshotDigest,expiresAt:body.expiresAt}};
 const prepared=prepareCheckpointPublicationAttempt(envelope);
 const proposalBytes=JSON.stringify(['checkpoint-publication-attempt-v1',prepared.request]);
 if(sha(proposalBytes)!==prepared.proposalDigest||sha(prepared.canonicalRecord)!==candidateDigest||prepared.execution!=='disabled')return fail();
 return {envelope,prepared,encoded:[hex(proposalBytes),hex(prepared.canonicalRecord),prepared.proposalDigest,candidateDigest].join('|')};
}
function main(args:readonly string[]){
 const [mode,attempt,revision,previous,tag,snapshot,...extra]=args;
 const v=vector(attempt,revision,previous,tag,snapshot);
 if(mode==='vector'&&extra.length===0){
  console.log(v.encoded);
 }else if(mode==='recover'&&extra.length===1&&(extra[0]==='unknown'||hash(extra[0]))){
  const p=v.prepared,proposalDigest=p.proposalDigest;
  const result=extra[0]==='unknown'?null:{attemptId:p.request.attemptId,proposalDigest,kind:'committed',recordId:p.request.attemptId,evidenceDigest:extra[0]};
  // Simulate a lost acknowledgement followed by actual fixture lookup. The
  // lookup digest is a synthetic reference, not proof of authenticated commit.
  const review=reviewCheckpointPublicationRecovery(v.envelope,[
   {kind:'submitted',proposalDigest,result:null},
   {kind:'response',proposalDigest,result:null},
   {kind:'reconciliation',proposalDigest,result}
  ]);
  if(review.execution!=='disabled'||review.candidateDigest!==p.request.candidateDigest||review.proposalDigest!==proposalDigest)return fail();
  console.log(review.status);
 }else fail();
}
main(process.argv.slice(2));
