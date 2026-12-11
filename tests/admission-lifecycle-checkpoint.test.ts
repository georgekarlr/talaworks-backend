import test from 'node:test';
import assert from 'node:assert/strict';
import {createAdmissionAuthority,initialAdmissionRecord,type AdmissionPersistence,type AdmissionTransaction} from '../src/workers/distributed-admission-authority.ts';
import {createAdmissionLifecycle,AdmissionBusy} from '../src/workers/admission-lifecycle.ts';
import {admissionCheckpoint,checkpointedAdmissionPersistence,type AdmissionCheckpointJournal} from '../src/workers/admission-checkpoint.ts';
const uid=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const config={authorityId:uid(100),policy:{storageLimit:1,cleanupLimit:1,leaseMs:1000}};
const identity={principalId:uid(1),sessionId:uid(2)};
const request={type:'acquire' as const,leaseId:uid(3),kind:'write' as const,...identity};
function fixture(){
 let raw=initialAdmissionRecord(config,100),now=100,proof=true,fault:'before'|'after'|null=null;
 const store:AdmissionPersistence={async transaction(work){
  let next=raw;work({read:()=>raw,write:v=>{next=v;}});
  if(fault==='before'){fault=null;throw Error('fixture');}
  raw=next;if(fault==='after'){fault=null;throw Error('fixture');}
 }};
 const initial=raw;
 return {store,initial,raw:()=>raw,restore:(v:string)=>{raw=v;},time:(n:number)=>{now=n;},clock:()=>now,proof:(p:boolean)=>{proof=p;},verify:async()=>proof,fault:(f:'before'|'after')=>{fault=f;}};
}
test('server-owned lease is scoped, begun once, and only independently settled releases work result',async()=>{
 const f=fixture(),authority=createAdmissionAuthority(config,f.store,f.clock,f.verify);
 let calls=0,checks=0;const run=createAdmissionLifecycle(authority,async()=>{checks++;return identity;},f.clock,()=>uid(3));
 const value=await run('write',new AbortController().signal,async(l,s)=>{calls++;assert.equal(l.phase,'active');assert.equal(l.leaseId,uid(3));assert.equal(s.aborted,false);return 'receipt';});
 assert.equal(value,'receipt');assert.equal(calls,1);assert.equal(checks,3);assert.deepEqual(await authority.inspect(),{storage:0,cleanup:0,quarantined:0});
});
test('changed actor before begin releases unused capacity; changed actor after begin quarantines',async()=>{
 for(const changedAt of [2,3]){
  const f=fixture(),authority=createAdmissionAuthority(config,f.store,f.clock,f.verify);let checks=0,calls=0;
  const run=createAdmissionLifecycle(authority,async()=>++checks===changedAt?{...identity,sessionId:uid(9)}:identity,f.clock,()=>uid(3));
  await assert.rejects(run('write',new AbortController().signal,async()=>{calls++;}));assert.equal(calls,0);
  assert.deepEqual(await authority.inspect(),{storage:changedAt===2?0:1,cleanup:0,quarantined:changedAt===2?0:1});
 }
});
test('unknown work outcome, denied settlement and expired execution retain capacity and do not retry',async()=>{
 for(const mode of ['throw','proof','expired']){
  const f=fixture(),authority=createAdmissionAuthority(config,f.store,f.clock,f.verify);
  const run=createAdmissionLifecycle(authority,async()=>identity,f.clock,()=>uid(3));let calls=0;
  if(mode==='proof')f.proof(false);
  await assert.rejects(run('read',new AbortController().signal,async()=>{calls++;if(mode==='throw')throw Error('unknown');if(mode==='expired')f.time(1100);return 1;}));
  assert.equal(calls,1);assert.deepEqual(await authority.inspect(),{storage:1,cleanup:0,quarantined:1});
  const other=createAdmissionLifecycle(authority,async()=>({...identity,principalId:uid(8)}),f.clock,()=>uid(9));
  await assert.rejects(other('write',new AbortController().signal,async()=>{calls++;}),AdmissionBusy);assert.equal(calls,1);
 }
});
test('lost begin acknowledgment quarantines; lost acquisition leaves reserved capacity without dispatch',async()=>{
 for(const lost of ['acquire','begin']){
  const f=fixture(),authority=createAdmissionAuthority(config,f.store,f.clock,f.verify);
  const proxy={apply:async(c:Parameters<typeof authority.apply>[0])=>{if(c.type===lost)f.fault('after');return authority.apply(c);},settle:authority.settle};
  let calls=0;const run=createAdmissionLifecycle(proxy,async()=>identity,f.clock,()=>uid(3));
  await assert.rejects(run('write',new AbortController().signal,async()=>{calls++;}));assert.equal(calls,0);
  assert.deepEqual(await authority.inspect(),{storage:1,cleanup:0,quarantined:lost==='begin'?1:0});
 }
});
function checkpointFixture(){
 const f=fixture();let head=admissionCheckpoint(f.initial,config.authorityId),pending:ReturnType<typeof uid>|null=null,seq=10,failAdvance=false;
 const journal:AdmissionCheckpointJournal={async claim(authorityId){assert.equal(authorityId,config.authorityId);if(pending)throw Error('pending');pending=uid(seq++);return {ticketId:pending,head};},async advance(t,next){if(failAdvance)return false;assert.equal(t.ticketId,pending);assert.deepEqual(t.head,head);assert.equal(next.revision,head.revision+1);head=next;pending=null;return true;}};
 const store=checkpointedAdmissionPersistence(config.authorityId,f.store,journal);
 return {...f,journal,store,head:()=>head,pending:()=>pending,denyAdvance:()=>{failAdvance=true;}};
}
test('independent checkpoint advances on commit and detects restored or altered snapshots',async()=>{
 for(const mode of ['rollback','same revision tampering']){
  const f=checkpointFixture(),a=createAdmissionAuthority(config,f.store,f.clock,f.verify);
  assert.equal((await a.apply(request)).code,'granted');assert.equal(f.head().revision,1);assert.equal(f.pending(),null);
  if(mode==='rollback')f.restore(f.initial);else{const tampered=JSON.parse(f.raw());tampered.state.leases=[];f.restore(JSON.stringify(tampered));}
  const restarted=createAdmissionAuthority(config,f.store,f.clock,f.verify);
  await assert.rejects(restarted.apply({...request,leaseId:uid(4)}));assert.ok(f.pending());assert.equal(f.head().revision,1);
 }
});
test('uncertain database commit or independent checkpoint advance blocks all later grants',async()=>{
 for(const mode of ['before','after','advance']){
  const f=checkpointFixture(),a=createAdmissionAuthority(config,f.store,f.clock,f.verify);
  if(mode==='advance')f.denyAdvance();else f.fault(mode);
  await assert.rejects(a.apply(request));assert.ok(f.pending());assert.equal(f.head().revision,0);
  const restarted=createAdmissionAuthority(config,f.store,f.clock,f.verify);
  await assert.rejects(restarted.apply({...request,leaseId:uid(5)}));
  assert.equal(f.head().revision,0);
 }
});
