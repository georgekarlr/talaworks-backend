import {test} from 'node:test';
import assert from 'node:assert/strict';
import {generateKeyPairSync,sign} from 'node:crypto';
import {createWorkflowQuiescenceVerifier,type WorkflowQuiescenceAuthority} from '../src/storage/workflow-attachment-quiescence.ts';
const id=(n:number)=>'12345678-1234-4234-8234-'+String(n).padStart(12,'0');
const actor={principalId:id(1),sessionId:id(2)};
const signal=()=>new AbortController().signal;
const target=()=>({jobId:id(3),attemptId:id(4),reservationId:id(5),destinationId:id(6),mode:'byos' as const,fingerprint:'a'.repeat(64),objectId:id(7),generation:'synthetic-generation',kind:'final' as const,sha256:'b'.repeat(64),expiresAt:Date.now()+60000});
type Challenge=Parameters<WorkflowQuiescenceAuthority['requestAttestation']>[0];
function fixture(){
 const {publicKey,privateKey}=generateKeyPairSync('ed25519');
 const publicKeyDer=publicKey.export({format:'der',type:'spki'});
 function receipt(c:Challenge,changes:Record<string,unknown>={}){
  const now=Date.now();
  const payload=JSON.stringify({version:1,issuerId:c.issuerId,challengeId:c.challengeId,targetDigest:c.targetDigest,actorId:c.actorId,sessionId:c.sessionId,fenceId:id(8),issuedAt:now,expiresAt:now+20000,fencedThrough:c.requiredUntil,writerFenceDurable:true,priorWritesDrained:true,noExternalWriters:true,...changes});
  return {payload,signature:sign(null,Buffer.from('talaworks-workflow-quiescence-v1\n'+payload),privateKey).toString('base64url')};
 }
 function authority(requestAttestation:WorkflowQuiescenceAuthority['requestAttestation'] = async c=>receipt(c)):WorkflowQuiescenceAuthority{return {issuerId:id(9),publicKeyDer,requestAttestation};}
 return {receipt,authority};
}
const denied=/WORKFLOW_QUIESCENCE_UNVERIFIED/;
test('valid fresh proofs bind one target and one fence across required checks',async()=>{
 const f=fixture(),v=createWorkflowQuiescenceVerifier(f.authority(),actor,async()=>actor),t=target();
 const hashes=await Promise.all([] as Promise<string>[]);
 for(let i=0;i<4;i++)hashes.push(await v(t,signal()));
 assert.ok(hashes.every(x=>/^[a-f0-9]{64}$/.test(x)));assert.equal(new Set(hashes).size,4);
});
test('all three durable exclusion and drain claims must be positive',async()=>{
 for(const key of ['writerFenceDurable','priorWritesDrained','noExternalWriters']){
  const f=fixture(),v=createWorkflowQuiescenceVerifier(f.authority(async c=>f.receipt(c,{[key]:false})),actor,async()=>actor);
  await assert.rejects(v(target(),signal()),denied);
 }
});
test('signed wrong issuer, challenge, target, actor and session are rejected',async()=>{
 for(const changes of [{issuerId:id(10)},{challengeId:id(10)},{targetDigest:'c'.repeat(64)},{actorId:id(10)},{sessionId:id(10)},{extra:true}]){
  const f=fixture(),v=createWorkflowQuiescenceVerifier(f.authority(async c=>f.receipt(c,changes)),actor,async()=>actor);
  await assert.rejects(v(target(),signal()),denied);
 }
});
test('expired proof, short fence and future-issued proof are rejected',async()=>{
 for(const changes of [{expiresAt:Date.now()-1000},{fencedThrough:Date.now()+1000},{issuedAt:Date.now()+60000}]){
  const f=fixture(),v=createWorkflowQuiescenceVerifier(f.authority(async c=>f.receipt(c,changes)),actor,async()=>actor);
  await assert.rejects(v(target(),signal()),denied);
 }
});
test('an untrusted signing key cannot authorize a fence',async()=>{
 const f=fixture(),other=fixture(),v=createWorkflowQuiescenceVerifier(f.authority(async c=>other.receipt(c)),actor,async()=>actor);
 await assert.rejects(v(target(),signal()),denied);
});
test('a prior valid response cannot satisfy a fresh challenge',async()=>{
 const f=fixture();let previous:ReturnType<typeof f.receipt>|undefined;
 const v=createWorkflowQuiescenceVerifier(f.authority(async c=>previous??(previous=f.receipt(c))),actor,async()=>actor),t=target();
 await v(t,signal());await assert.rejects(v(t,signal()),denied);
});
test('changing the target or fence within one verifier is denied',async()=>{
 const f=fixture(),t=target();let calls=0;
 const v=createWorkflowQuiescenceVerifier(f.authority(async c=>f.receipt(c,{fenceId:++calls===1?id(8):id(10)})),actor,async()=>actor);
 await v(t,signal());await assert.rejects(v({...t,objectId:id(10)},signal()),denied);assert.equal(calls,1);
 await assert.rejects(v(t,signal()),denied);
});
test('actor changes before or after proof are denied',async()=>{
 const f=fixture();let requests=0;
 const a=f.authority(async c=>{requests++;return f.receipt(c);});
 const wrong={...actor,sessionId:id(10)};
 await assert.rejects(createWorkflowQuiescenceVerifier(a,actor,async()=>wrong)(target(),signal()),denied);assert.equal(requests,0);
 let checks=0;
 await assert.rejects(createWorkflowQuiescenceVerifier(a,actor,async()=>++checks===1?actor:wrong)(target(),signal()),denied);assert.equal(requests,1);
});
test('abort and expired removal target deny before authority requests',async()=>{
 const f=fixture();let calls=0;const a=f.authority(async c=>{calls++;return f.receipt(c);});
 const c=new AbortController();c.abort();
 await assert.rejects(createWorkflowQuiescenceVerifier(a,actor,async()=>actor)(target(),c.signal),denied);
 await assert.rejects(createWorkflowQuiescenceVerifier(a,actor,async()=>actor)({...target(),expiresAt:Date.now()-1},signal()),denied);assert.equal(calls,0);
});
test('concurrent and excessive proof requests do not increase authority allowance',async()=>{
 const f=fixture(),t=target();let calls=0;
 const v=createWorkflowQuiescenceVerifier(f.authority(async c=>{calls++;return f.receipt(c);}),actor,async()=>actor);
 const first=v(t,signal());await assert.rejects(v(t,signal()),denied);await first;
 for(let i=1;i<5;i++)await v(t,signal());await assert.rejects(v(t,signal()),denied);assert.equal(calls,5);
});
test('unavailable authority does not manufacture positive evidence',async()=>{
 const f=fixture(),v=createWorkflowQuiescenceVerifier(f.authority(async()=>{throw Error('fixture authority unavailable');}),actor,async()=>actor);
 await assert.rejects(v(target(),signal()),/fixture authority unavailable/);
});

test('aborted authority ignoring its signal cannot return a late positive proof',async()=>{
 const f=fixture(),c=new AbortController();let late:(value:unknown)=>void=()=>{};let reply:unknown;
 const v=createWorkflowQuiescenceVerifier(f.authority(async q=>{reply=f.receipt(q);return new Promise(resolve=>{late=resolve;});}),actor,async()=>actor);
 const result=v(target(),c.signal);await new Promise(resolve=>setImmediate(resolve));c.abort();
 await assert.rejects(result,denied);late(reply);await assert.rejects(v(target(),signal()),denied);
});
test('aborted actor check that ignores cancellation cannot reach authority',async()=>{
 const f=fixture(),c=new AbortController();let calls=0,finish:()=>void=()=>{};
 const v=createWorkflowQuiescenceVerifier(f.authority(async q=>{calls++;return f.receipt(q);}),actor,()=>new Promise(resolve=>{finish=()=>resolve(actor);}));
 const result=v(target(),c.signal);await new Promise(resolve=>setImmediate(resolve));c.abort();
 await assert.rejects(result,denied);finish();assert.equal(calls,0);
});
test('abort during final actor revalidation cannot produce a positive digest',async()=>{
 const f=fixture(),c=new AbortController();let checks=0,finish:()=>void=()=>{};
 const v=createWorkflowQuiescenceVerifier(f.authority(),actor,()=>++checks===1?Promise.resolve(actor):new Promise(resolve=>{finish=()=>resolve(actor);}));
 const result=v(target(),c.signal);await new Promise(resolve=>setImmediate(resolve));assert.equal(checks,2);c.abort();
 await assert.rejects(result,denied);finish();
});
test('an invalid signed proof poisons the verifier for the rest of the action',async()=>{
 const f=fixture(),t=target();let calls=0;
 const v=createWorkflowQuiescenceVerifier(f.authority(async q=>f.receipt(q,{priorWritesDrained:++calls>1})),actor,async()=>actor);
 await assert.rejects(v(t,signal()),denied);await assert.rejects(v(t,signal()),denied);assert.equal(calls,1);
});
test('a changed fence is rejected even for the same target',async()=>{
 const f=fixture(),t=target();let calls=0;
 const v=createWorkflowQuiescenceVerifier(f.authority(async q=>f.receipt(q,{fenceId:++calls===1?id(8):id(10)})),actor,async()=>actor);
 await v(t,signal());await assert.rejects(v(t,signal()),denied);assert.equal(calls,2);
});
test('target expiry bounds a stalled authority even when cancellation is ignored',async()=>{
 const f=fixture(),t={...target(),expiresAt:Date.now()+60};
 const v=createWorkflowQuiescenceVerifier(f.authority(async()=>new Promise(()=>{})),actor,async()=>actor);
 // Keep the isolated Node test process alive while AbortSignal.timeout fires.
 const keepAlive=setTimeout(()=>{},250);
 try{await assert.rejects(v(t,signal()),denied);}finally{clearTimeout(keepAlive);}
});

{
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
}
