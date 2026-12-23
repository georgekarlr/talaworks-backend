import test from 'node:test';
import assert from 'node:assert/strict';
import {newAdmissionState,transitionAdmission,type AdmissionCommand,type AdmissionLease,type AdmissionState} from '../src/workers/distributed-storage-admission.ts';
const uid=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const policy={storageLimit:2,cleanupLimit:1,leaseMs:1000};
const acquire=(n:number,kind:'read'|'write'|'cleanup'='write',lease=n,session=n+100):AdmissionCommand=>({type:'acquire',principalId:uid(n),sessionId:uid(session),leaseId:uid(1000+lease),kind});
const cmd=(type:'begin'|'renew'|'uncertain'|'release_unused'|'settled'|'reconciled',l:AdmissionLease):AdmissionCommand=>({type,leaseId:l.leaseId,fence:l.fence,principalId:l.principalId,sessionId:l.sessionId,kind:l.kind});
function fixture(){let state=newAdmissionState(policy,100);return {get state(){return state;},step(c:AdmissionCommand,now=state.clock){const r=transitionAdmission(state,c,now);state=r.state;return r;}};}
test('shared capacity, principal limit across sessions and separate cleanup lane',()=>{
 const f=fixture(),a=f.step(acquire(1)),b=f.step(acquire(2,'read'));
 assert.equal(a.code,'granted');assert.equal(b.code,'granted');assert.equal(f.step(acquire(1,'read',10,999)).code,'denied');assert.equal(f.step(acquire(3)).code,'denied');
 assert.equal(f.step(acquire(4,'cleanup')).code,'granted');assert.equal(f.step(acquire(5,'cleanup')).code,'denied');
 assert.equal(f.step(cmd('begin',a.lease!)).code,'begun');assert.equal(f.step(cmd('settled',a.lease!)).code,'released');
 assert.equal(f.step(acquire(2,'write',20,999)).code,'denied');assert.equal(f.step(acquire(3)).code,'granted');assert.equal(f.state.leases.length,3);
});
test('lost grant or begin cannot be used twice; uncertain operations require reconciliation',()=>{
 const f=fixture(),a=f.step(acquire(1)).lease!;
 assert.equal(f.step(acquire(1)).code,'conflict');assert.equal(f.step(cmd('begin',a)).code,'begun');assert.equal(f.step(cmd('begin',a)).code,'invalid_phase');
 assert.equal(f.step(cmd('release_unused',a)).code,'invalid_phase');assert.equal(f.step(cmd('uncertain',a)).code,'quarantined');assert.equal(f.step(cmd('renew',a)).code,'invalid_phase');
 assert.equal(f.step(cmd('settled',a)).code,'invalid_phase');assert.equal(f.step(acquire(1,'write',10)).code,'denied');assert.equal(f.step(cmd('reconciled',a)).code,'released');assert.equal(f.step(cmd('reconciled',a)).code,'absent');
});
test('expired reserved and active leases remain charged, renewal only before expiry',()=>{
 const f=fixture(),a=f.step(acquire(1)).lease!,b=f.step(acquire(2)).lease!;
 assert.equal(f.step(cmd('begin',a)).code,'begun');assert.equal(f.step(cmd('renew',a),600).lease!.expiresAt,1600);
 assert.equal(f.step({type:'inspect'},1100).state.leases.find(l=>l.leaseId===b.leaseId)!.phase,'quarantined');
 assert.equal(f.step(cmd('begin',b)).code,'invalid_phase');assert.equal(f.step(cmd('release_unused',b)).code,'invalid_phase');
 assert.equal(f.step(cmd('renew',a),1600).code,'invalid_phase');assert.equal(f.step(acquire(3)).code,'denied');
 assert.equal(f.step(cmd('reconciled',b)).code,'released');assert.equal(f.step(acquire(3)).code,'granted');
});
test('scope and monotonic fence reject stale commands; duplicate release is a no-op',()=>{
 const f=fixture(),a=f.step(acquire(1)).lease!;
 for(const patch of [{fence:a.fence+1},{principalId:uid(8)},{sessionId:uid(8)},{kind:'read' as const}]){
  assert.equal(f.step({...cmd('begin',a),...patch} as AdmissionCommand).code,'conflict');assert.equal(f.step({...cmd('release_unused',a),...patch} as AdmissionCommand).code,'conflict');
 }
 assert.equal(f.step(cmd('release_unused',a)).code,'released');const b=f.step(acquire(1)).lease!;
 assert.ok(b.fence>a.fence);assert.equal(f.step(cmd('release_unused',a)).code,'conflict');assert.equal(f.step(cmd('release_unused',b)).code,'released');assert.equal(f.step(cmd('release_unused',b)).code,'absent');
});
test('snapshot restoration preserves quarantine and fencing without input mutation',()=>{
 const f=fixture(),a=f.step(acquire(1)).lease!;f.step(cmd('begin',a));f.step(cmd('uncertain',a));
 const s=JSON.parse(JSON.stringify(f.state)) as AdmissionState,before=JSON.stringify(s),r=transitionAdmission(s,acquire(2),s.clock);
 assert.equal(r.code,'granted');assert.equal(r.lease!.fence,a.fence+1);assert.equal(JSON.stringify(s),before);assert.ok(Object.isFrozen(r.state.leases[0]));
 assert.equal(transitionAdmission(r.state,acquire(1,'read',99),s.clock).code,'denied');
});
test('corrupt or missing snapshots, malformed commands, policy and backward clock fail closed',()=>{
 const f=fixture(),a=f.step(acquire(1)).lease!,s=f.state;
 for(const bad of [null,{...s,version:2},{...s,nextFence:a.fence},{...s,leases:[a,a]},{...s,leases:[{...a,phase:'unknown'}]},{...s,policy:{...policy,storageLimit:0}},{...s,leases:[{...a,secret:'fixture'}]}])assert.throws(()=>transitionAdmission(bad as AdmissionState,{type:'inspect'},100));
 assert.throws(()=>transitionAdmission(s,{type:'inspect'},99));assert.throws(()=>transitionAdmission(s,{...acquire(2),principalId:'bad'} as AdmissionCommand,100));assert.throws(()=>transitionAdmission(s,{...acquire(2),extra:'fixture'} as AdmissionCommand,100));
 assert.throws(()=>newAdmissionState({...policy,storageLimit:33},100));assert.throws(()=>newAdmissionState({...policy,leaseMs:0},100));
});
