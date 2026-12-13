import test from 'node:test';
import assert from 'node:assert/strict';
import {generateKeyPairSync,sign} from 'node:crypto';
import {createWorkflowQuiescenceVerifier,type WorkflowQuiescenceAuthority} from '../src/storage/workflow-attachment-quiescence.ts';
const id=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const actor={principalId:id(1),sessionId:id(2)};
const {privateKey,publicKey}=generateKeyPairSync('ed25519');
const publicKeyDer=new Uint8Array(publicKey.export({type:'spki',format:'der'}));
function target(){return {jobId:id(3),attemptId:id(4),reservationId:id(5),destinationId:id(6),objectId:id(7),mode:'byos' as const,fingerprint:'a'.repeat(64),generation:'synthetic-generation',kind:'final' as const,sha256:'b'.repeat(64),expiresAt:Date.now()+60000};}
type Challenge=Parameters<WorkflowQuiescenceAuthority['requestAttestation']>[0];
function signed(q:Challenge,overrides:Record<string,unknown>={}){
 const now=Date.now(),payload=JSON.stringify({version:1,issuerId:q.issuerId,challengeId:q.challengeId,targetDigest:q.targetDigest,actorId:q.actorId,sessionId:q.sessionId,fenceId:id(8),writerFenceDurable:true,priorWritesDrained:true,noExternalWriters:true,issuedAt:now,expiresAt:now+20000,fencedThrough:q.requiredUntil,...overrides});
 return {payload,signature:sign(null,Buffer.from('talaworks-workflow-quiescence-v1\n'+payload),privateKey).toString('base64url')};
}
const authority=(requestAttestation:WorkflowQuiescenceAuthority['requestAttestation']):WorkflowQuiescenceAuthority=>({issuerId:id(9),publicKeyDer,requestAttestation});
const never=()=>new Promise<never>(()=>{});
test('valid fresh signed proof; same fence, unique challenge',async()=>{
 const v=createWorkflowQuiescenceVerifier(authority(async q=>signed(q)),actor,async()=>actor),t=target(),signal=new AbortController().signal;
 const a=await v(t,signal),b=await v(t,signal);assert.match(a,/^[a-f0-9]{64}$/);assert.notEqual(a,b);
});
test('reject wrong session, missing drained proof, or expired proof',async()=>{
 for(const bad of [{sessionId:id(20)},{priorWritesDrained:false},{expiresAt:0}]){
  const v=createWorkflowQuiescenceVerifier(authority(async q=>signed(q,bad)),actor,async()=>actor);
  await assert.rejects(v(target(),new AbortController().signal),/QUIESCENCE_UNVERIFIED/);
 }
});
test('reject fence change and replayed signed challenge',async()=>{
 let first:ReturnType<typeof signed>|undefined,calls=0;
 const t=target(),signal=new AbortController().signal;
 const v=createWorkflowQuiescenceVerifier(authority(async q=>signed(q,{fenceId:++calls===1?id(8):id(10)})),actor,async()=>actor);
 await v(t,signal);await assert.rejects(v(t,signal),/QUIESCENCE_UNVERIFIED/);
 const replay=createWorkflowQuiescenceVerifier(authority(async q=>first??=signed(q)),actor,async()=>actor);
 await replay(t,signal);await assert.rejects(replay(t,signal),/QUIESCENCE_UNVERIFIED/);
});
test('abort bounds an authority callback that never observes its signal',async()=>{
 const c=new AbortController();
 const v=createWorkflowQuiescenceVerifier(authority(async()=>{queueMicrotask(()=>c.abort());return never();}),actor,async()=>actor);
 await assert.rejects(v(target(),c.signal),/QUIESCENCE_UNVERIFIED/);
});
test('abort bounds an actor verifier that never observes its signal',async()=>{
 const c=new AbortController();let requests=0;
 const v=createWorkflowQuiescenceVerifier(authority(async q=>{requests++;return signed(q);}),actor,async()=>{queueMicrotask(()=>c.abort());return never();});
 await assert.rejects(v(target(),c.signal),/QUIESCENCE_UNVERIFIED/);assert.equal(requests,0);
});
test('late authority result cannot return a proof after cancellation',async()=>{
 const c=new AbortController();let release:(value:unknown)=>void=()=>{};
 const pending=new Promise<unknown>(resolve=>{release=resolve;});
 const v=createWorkflowQuiescenceVerifier(authority(async q=>{queueMicrotask(()=>{c.abort();release(signed(q));});return pending;}),actor,async()=>actor);
 await assert.rejects(v(target(),c.signal),/QUIESCENCE_UNVERIFIED/);
});
