import test from 'node:test';
import assert from 'node:assert/strict';
import {destinationFingerprint} from '../src/storage/destination-manifest.ts';
import {resolveFencingIdentity,fencingReviewHead,planFencingAppend} from '../src/storage/workflow-writer-fencing-transaction.ts';
import {WRITER_COVERAGE_DOMAINS,writerClosureReference,reviewClosingEvidence} from '../src/storage/workflow-writer-fencing-evidence.ts';
const id=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const h=(n:number)=>n.toString(16).repeat(64),now=1700000000000,until=now+60000;
const b={destinationId:id(2),accountId:'fixture-account',bucketId:'fixture-bucket',prefix:'fixture/'};
const scope={organizationId:id(1),objectId:id(3),destinationId:id(2),mode:'byos' as const,fingerprint:destinationFingerprint('byos',b)};
const i=resolveFencingIdentity(scope,{objectId:id(3),destinationId:id(2),reservationKind:'workflow',reservationId:id(4),slotId:id(5)},{organizationId:id(1),groupId:id(6),destinationId:id(2),mode:scope.mode,fingerprint:scope.fingerprint},b);
const identityDigest=fencingReviewHead(i,[]).journalDigest;
const writer={operationId:id(7),requestDigest:h(1)},fence={fenceId:id(8),jobId:id(9),actorId:id(10),sessionId:id(11)};
const admit={kind:'admit',...writer,role:'d3-workflow',operationClass:'upload-token'};
const tokenProof={providerOutcomeDigest:h(2),inflightDrainDigest:h(3),tokenInventoryDigest:h(4),tokenUnusableDigest:h(5),descendantDrainDigest:h(6)};
function push(events:readonly unknown[],command:unknown){return [...events,planFencingAppend(i,events,fencingReviewHead(i,events),command).event];}
function closing(dispatched=true){
 let e=push([],admit);
 if(dispatched)e=push(e,{kind:'dispatch',...writer});
 e=push(e,{kind:'begin-fence',...fence});
 if(dispatched)e=push(e,{kind:'uncertain',...writer});
 const r={identityDigest,...writer,role:admit.role,operationClass:admit.operationClass,admittedSequence:1,dispatchSequence:dispatched?2:null,closureSequence:e.length+1,kind:dispatched?'conclude':'never-dispatched',proof:dispatched?tokenProof:{admissionRevocationDigest:h(7),dispatchExclusionDigest:h(8)}};
 const events=push(e,{kind:r.kind,...writer,evidenceDigest:writerClosureReference(r)});
 return {events,open:e,r};
}
function coverage(events:readonly unknown[]){return {identityDigest,journalDigest:fencingReviewHead(i,events).journalDigest,...fence,reviewedAt:now,validThrough:until,inventoryDigest:h(9),domains:Object.fromEntries(WRITER_COVERAGE_DOMAINS.map(k=>[k,h(10)]))};}
const check=(e:readonly unknown[],r:readonly unknown[],c:unknown=coverage(e))=>reviewClosingEvidence(i,e,r,c,now,until);
test('token closure and full coverage references are consistent, never permission',()=>{
 const {events,r}=closing(),v=check(events,[r]);assert.equal(v.status,'references-consistent-only');assert.match(v.coverageDigest,/^[a-f0-9]{64}$/);assert.ok(Object.isFrozen(v));assert.deepEqual(Object.keys(v).sort(),['coverageDigest','head','status']);
});
test('token issuance acknowledgement, expiry or absent lineage alone cannot close',()=>{
 const {r}=closing();for(const proof of [{providerOutcomeDigest:h(2),inflightDrainDigest:h(3)},{...tokenProof,tokenUnusableDigest:''},{...tokenProof,expiresAt:now},{...tokenProof,descendantDrainDigest:null}])assert.throws(()=>writerClosureReference({...r,proof}));
});
test('never-dispatched reference requires revocation and dispatch exclusion',()=>{
 const {events,r}=closing(false);assert.equal(check(events,[r]).status,'references-consistent-only');assert.throws(()=>writerClosureReference({...r,dispatchSequence:2}));assert.throws(()=>writerClosureReference({...r,proof:{admissionRevocationDigest:h(7)}}));
});
test('non-token conclusion requires outcome and drain, not a listing or timeout',()=>{
 const {r}=closing();const regular={...r,operationClass:'single-upload',proof:{providerOutcomeDigest:h(2),inflightDrainDigest:h(3)}};assert.match(writerClosureReference(regular),/^[a-f0-9]{64}$/);assert.throws(()=>writerClosureReference({...regular,proof:{absenceDigest:h(2)}}));
});
test('outstanding, missing, duplicate or mismatched closure references deny',()=>{
 const {events,open,r}=closing();assert.throws(()=>check(open,[r]));assert.throws(()=>check(events,[]));assert.throws(()=>check(events,[r,r]));for(const change of [{operationId:id(99)},{identityDigest:h(11)},{requestDigest:h(12)},{closureSequence:r.closureSequence+1},{role:'maintenance'},{proof:{...tokenProof,tokenUnusableDigest:h(13)}}])assert.throws(()=>check(events,[{...r,...change}]));
});
test('coverage must enumerate every required domain with exact digest refs',()=>{
 const {events,r}=closing(),c=coverage(events);for(const k of WRITER_COVERAGE_DOMAINS){const domains={...c.domains};delete domains[k];assert.throws(()=>check(events,[r],{...c,domains}));}assert.throws(()=>check(events,[r],{...c,domains:{...c.domains,'external-writers':true}}));assert.throws(()=>check(events,[r],{...c,domains:{...c.domains,extra:h(1)}}));
});
test('coverage must bind exact journal, identity, fence and operator session',()=>{
 const {events,r}=closing(),c=coverage(events);for(const change of [{journalDigest:h(12)},{identityDigest:h(13)},{fenceId:id(99)},{jobId:id(99)},{actorId:id(99)},{sessionId:id(99)}])assert.throws(()=>check(events,[r],{...c,...change}));
});
test('stale or short coverage rejected; clock alone never supplies a reference',()=>{
 const {events,r}=closing(),c=coverage(events);for(const change of [{reviewedAt:now-30001},{reviewedAt:now+1},{validThrough:until-1},{inventoryDigest:null}])assert.throws(()=>check(events,[r],{...c,...change}));assert.throws(()=>reviewClosingEvidence(i,events,[r],c,now,now));
});
