import test from 'node:test';
import assert from 'node:assert/strict';
import {destinationFingerprint} from '../src/storage/destination-manifest.ts';
import {resolveFencingIdentity,checkFencingIdentityClaims,fencingReviewHead,planFencingAppend} from '../src/storage/workflow-writer-fencing-transaction.ts';
const id=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const binding={destinationId:id(2),accountId:'account-fixture',bucketId:'bucket-fixture',prefix:'fixture/'};
const scope={organizationId:id(1),objectId:id(3),destinationId:id(2),mode:'byos' as const,fingerprint:destinationFingerprint('byos',binding)};
const registry={objectId:id(3),destinationId:id(2),reservationKind:'workflow',reservationId:id(4),slotId:id(5)};
const dest={organizationId:id(1),groupId:id(6),destinationId:id(2),mode:scope.mode,fingerprint:scope.fingerprint};
const i=resolveFencingIdentity(scope,registry,dest,binding);
const claim={...i.scope,physicalKeyDigest:i.physicalKeyDigest,groupId:i.groupId,reservationKind:i.reservationKind,reservationId:i.reservationId,slotId:i.slotId};
const admit={kind:'admit',operationId:id(7),requestDigest:'a'.repeat(64),role:'d3-workflow',operationClass:'upload-token'};
const fence={kind:'begin-fence',fenceId:id(8),jobId:id(9),actorId:id(10),sessionId:id(11)};
const head=fencingReviewHead(i,[]);
test('canonical identity and credential-independent digest',()=>{
 assert.match(i.physicalKeyDigest,/^[a-f0-9]{64}$/);assert.ok(Object.isFrozen(i)&&Object.isFrozen(i.scope));
 assert.equal(resolveFencingIdentity(scope,registry,dest,binding).physicalKeyDigest,i.physicalKeyDigest);
 const managed={...scope,mode:'talaworks_managed' as const,fingerprint:destinationFingerprint('talaworks_managed',binding)};
 assert.equal(resolveFencingIdentity(managed,registry,{...dest,mode:managed.mode,fingerprint:managed.fingerprint},binding).physicalKeyDigest,i.physicalKeyDigest);
 assert.throws(()=>resolveFencingIdentity(scope,registry,dest,{...binding,keyId:'not-allowed'}));
});
test('cross-tenant, registry or binding mismatch denied',()=>{
 assert.throws(()=>resolveFencingIdentity(scope,{...registry,objectId:id(99)},dest,binding));
 assert.throws(()=>resolveFencingIdentity(scope,registry,{...dest,organizationId:id(99)},binding));
 assert.throws(()=>resolveFencingIdentity(scope,registry,dest,{...binding,bucketId:'other'}));
});
test('both canonical uniqueness claims required',()=>{
 assert.equal(checkFencingIdentityClaims(i,null,null),'new');
 assert.equal(checkFencingIdentityClaims(i,claim,{...claim}),'existing');
 assert.throws(()=>checkFencingIdentityClaims(i,claim,null));
 assert.throws(()=>checkFencingIdentityClaims(i,null,claim));
 assert.throws(()=>checkFencingIdentityClaims(i,claim,{...claim,objectId:id(99)}));
});
test('compare-and-append rejects stale, divergent and client-controlled heads',()=>{
 const a=planFencingAppend(i,[],head,admit);
 assert.equal(a.nextHead.sequence,1);
 assert.throws(()=>planFencingAppend(i,[a.event],head,fence));
 assert.throws(()=>planFencingAppend(i,[],{...head,journalDigest:'b'.repeat(64)},admit));
 assert.throws(()=>planFencingAppend(i,[],head,{...admit,epoch:1}));
 assert.deepEqual(fencingReviewHead(i,[Object.fromEntries(Object.entries(a.event).reverse())]),a.nextHead);
});
test('fence winner denies stale admission and new dispatch; unresolved permit holds',()=>{
 const a=planFencingAppend(i,[],head,admit),f=planFencingAppend(i,[a.event],a.nextHead,fence);
 assert.equal(f.nextHead.epoch,2);
 assert.throws(()=>planFencingAppend(i,[a.event,f.event],f.nextHead,{kind:'dispatch',operationId:admit.operationId,requestDigest:admit.requestDigest}));
 assert.throws(()=>planFencingAppend(i,[a.event,f.event],f.nextHead,{...fence,kind:'confirm-fenced',coverageDigest:'b'.repeat(64)}));
 assert.throws(()=>planFencingAppend(i,[a.event,f.event],a.nextHead,admit));
});
test('role and D3 fence scope cannot be substituted',()=>{
 assert.throws(()=>planFencingAppend(i,[],head,{...admit,role:'d2-output'}));
 const d2=resolveFencingIdentity(scope,{...registry,reservationKind:'output'},dest,binding);
 assert.throws(()=>planFencingAppend(d2,[],fencingReviewHead(d2,[]),fence));
 assert.throws(()=>planFencingAppend(d2,[],head,{...admit,role:'d2-output'}));
 const other=resolveFencingIdentity(scope,{...registry,reservationId:id(99)},dest,binding);
 assert.throws(()=>planFencingAppend(other,[],head,admit));
});
