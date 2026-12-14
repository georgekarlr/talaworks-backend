import test from 'node:test';
import assert from 'node:assert/strict';
import {generateKeyPairSync,sign} from 'node:crypto';
import {reviewGlobalIdentityRegistry as registry} from '../src/storage/workflow-global-identity-review.ts';
import {checkpointGenesis,checkpointSigningMessage,checkpointRecordDigest,reviewCheckpointLifecycle as review} from '../src/storage/workflow-checkpoint-lifecycle-review.ts';
const id=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const h=(x:string)=>x.repeat(64),ns=h('a'),other=h('b'),streamId=id(90),issuerId=id(91),now=1800000000000;
const claim=(ordinal:number,kind:string,n:number,namespaceDigest:string,ownerId:string|null,bindingDigest:string)=>({ordinal,id:id(n),kind,namespaceDigest,ownerId,bindingDigest});
const claims=[claim(1,'namespace',1,ns,null,ns),claim(2,'object',2,ns,null,h('c')),claim(3,'credential-root',3,ns,null,h('d')),
 claim(4,'account-token',4,ns,id(3),h('e')),claim(5,'bucket-token',5,ns,id(4),h('e')),claim(6,'writer-operation',6,ns,id(5),h('f')),
 claim(7,'attempt-commit',7,ns,id(6),h('1')),claim(8,'handoff',8,ns,id(7),h('2')),claim(9,'provider-outcome',9,ns,id(8),h('3')),
 claim(10,'namespace',10,other,null,other),claim(11,'object',11,other,null,h('4'))];
const {privateKey,publicKey}=generateKeyPairSync('ed25519');
const publicKeySpkiHex=publicKey.export({format:'der',type:'spki'}).toString('hex');
const m={namespaceDigest:ns,membershipRevision:1,membershipDigest:h('5'),commitCount:3,chronologyHead:h('6'),joinedDigest:h('7'),pairedCount:1,namespaceCount:2,inventoryDigest:h('8')};
const m2={...m,commitCount:4,chronologyHead:h('9'),joinedDigest:h('0'),pairedCount:2,inventoryDigest:h('a')};
const second={...m,namespaceDigest:other,membershipDigest:h('b'),commitCount:0,chronologyHead:h('c'),joinedDigest:h('d'),pairedCount:0,namespaceCount:0,inventoryDigest:h('e')};
const ledger=registry(streamId,claims);
function signed(body:Record<string,unknown>,key=privateKey){return {body,signature:sign(null,Buffer.from(checkpointSigningMessage(body)),key).toString('hex')};}
const firstBody={streamId,issuerId,revision:1,previousDigest:checkpointGenesis(streamId,issuerId,publicKeySpkiHex),registryCount:6,registryHead:ledger.prefixHeads[6],namespaces:[m],issuedAt:now-60000,expiresAt:now-30000};
const first=signed(firstBody);
const lastBody={...firstBody,revision:2,previousDigest:checkpointRecordDigest(first),registryCount:claims.length,registryHead:ledger.headDigest,namespaces:[m2,second],issuedAt:now-1000,expiresAt:now+10000};
const last=signed(lastBody);
const trust={streamId,issuerId,publicKeySpkiHex,expectedRevision:2,expectedCheckpointDigest:checkpointRecordDigest(last)};
const verifyLast=(patch:Record<string,unknown>,current:unknown=lastBody.namespaces,rawRegistry:unknown=claims)=>{const latest=signed({...lastBody,...patch});return review({...trust,expectedCheckpointDigest:checkpointRecordDigest(latest)},rawRegistry,[first,latest],current,now);};
test('registry pins immutable global claims, parent domains and exact prefix heads',()=>{
 assert.equal(ledger.count,11);assert.equal(ledger.prefixHeads[6],registry(streamId,claims.slice(0,6)).headDigest);assert.equal(ledger.namespaces.length,2);
 assert.equal(ledger.execution,'disabled');assert.ok(Object.isFrozen(ledger.claims[0]));assert.notEqual(registry(id(99),claims).headDigest,ledger.headDigest);
});
test('global UUID and physical-object aliases cannot cross namespaces or domains',()=>{
 for(const extra of [claim(12,'object',2,other,null,h('5')),claim(12,'object',12,other,null,h('c')),claim(12,'namespace',12,other,null,other),claim(12,'credential-root',12,h('9'),null,h('5'))])assert.throws(()=>registry(streamId,[...claims,extra]));
});
test('registry owner must precede allocation and match namespace and domain',()=>{
 for(const extra of [claim(12,'account-token',12,other,id(3),h('5')),claim(12,'receipt',12,ns,id(6),h('5')),claim(12,'handoff',12,ns,id(7),h('5')),claim(12,'provider-outcome',12,ns,id(13),h('5')),claim(12,'object',12,ns,id(1),h('5'))])assert.throws(()=>registry(streamId,[...claims,extra]));
 assert.throws(()=>registry(streamId,[claims[1],claims[0]]));
});
test('signed linked revisions verify with independently pinned latest reference',()=>{
 const result=review(trust,claims,[first,last],[second,m2],now);assert.equal(result.revision,2);assert.equal(result.registryHead,ledger.headDigest);assert.equal(result.execution,'disabled');assert.ok(Object.isFrozen(result.namespaces));
});
test('bad signature, wrong key, tampering and independently pinned fork rejected',()=>{
 const wrong=generateKeyPairSync('ed25519');
 const foreign=signed(lastBody,wrong.privateKey);assert.throws(()=>review({...trust,expectedCheckpointDigest:checkpointRecordDigest(foreign)},claims,[first,foreign],lastBody.namespaces,now));
 assert.throws(()=>review({...trust,publicKeySpkiHex:wrong.publicKey.export({format:'der',type:'spki'}).toString('hex')},claims,[first,last],lastBody.namespaces,now));
 assert.throws(()=>review(trust,claims,[first,{...last,body:{...lastBody,expiresAt:now+20000}}],lastBody.namespaces,now));
 const fork=signed({...lastBody,namespaces:[{...m2,inventoryDigest:h('f')},second]});assert.throws(()=>review(trust,claims,[first,fork],fork.body.namespaces,now));
});
test('truncation, replay, broken predecessor and stale latest checkpoint denied',()=>{
 assert.throws(()=>review(trust,claims,[first],firstBody.namespaces,now));assert.throws(()=>review(trust,claims,[last,first],lastBody.namespaces,now));
 assert.throws(()=>review(trust,claims,[first,last],lastBody.namespaces,now+11000));
 assert.throws(()=>verifyLast({previousDigest:h('a')}));assert.throws(()=>verifyLast({issuedAt:now+1}));
 // Even authentic historical signatures are not current against this pin.
 assert.throws(()=>review(trust,claims.slice(0,6),[first],firstBody.namespaces,now));
});
test('registry rollback, mutated allocation, wrong prefix and extra unseen allocation denied',()=>{
 assert.throws(()=>verifyLast({registryCount:5,registryHead:ledger.prefixHeads[5],namespaces:[m]},[m]));
 assert.throws(()=>verifyLast({registryHead:h('f')}));assert.throws(()=>review(trust,claims.map((c,i)=>i===2?{...c,bindingDigest:h('9')}:c),[first,last],lastBody.namespaces,now));
 assert.throws(()=>review(trust,[...claims,claim(12,'barrier',12,other,null,h('f'))],[first,last],lastBody.namespaces,now));
});
test('checkpoint cannot omit allocated namespaces or replace the supplied current manifest',()=>{
 assert.throws(()=>verifyLast({namespaces:[m2]},[m2]));assert.throws(()=>verifyLast({namespaces:[m2,m2,second]}));
 assert.throws(()=>review(trust,claims,[first,last],[m2],now));assert.throws(()=>review(trust,claims,[first,last],[{...m2,inventoryDigest:h('f')},second],now));
});
test('membership changes, counter rollback and same-count journal substitution denied',()=>{
 for(const patch of [{membershipRevision:2},{membershipDigest:h('f')},{commitCount:2},{pairedCount:0},{namespaceCount:1},{commitCount:m.commitCount,chronologyHead:h('f')},{commitCount:m.commitCount,chronologyHead:m.chronologyHead,joinedDigest:h('f')},{chronologyHead:m.chronologyHead},{inventoryDigest:m.inventoryDigest}]){
  const next=[{...m2,...patch},second];assert.throws(()=>verifyLast({namespaces:next},next),JSON.stringify(patch));
 }
});
test('observation-only inventory advance allowed, but not inferred authentication of inventory',()=>{
 const next=[{...m,inventoryDigest:h('f')},second];assert.equal(verifyLast({namespaces:next},next).revision,2);
});
test('malformed decoded inputs rejected without reading accessors',()=>{
 const bad={...trust};Object.defineProperty(bad,'expectedRevision',{enumerable:true,get(){throw Error('getter');}});
 assert.throws(()=>review(bad,claims,[first,last],lastBody.namespaces,now),/COMMIT_CHRONOLOGY_INVALID/);
 assert.throws(()=>checkpointSigningMessage({...lastBody,'extra,key':1}));assert.throws(()=>registry(streamId,[...claims,{...claims[0],ordinal:12,id:id(12),kind:'__proto__'}]));
});
