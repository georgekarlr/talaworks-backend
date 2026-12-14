import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash,generateKeyPairSync,sign} from 'node:crypto';
import {prepareCheckpointPublicationAttempt as prepare,reviewCheckpointPublicationBoundary as boundary,reviewCheckpointPublicationRecovery as recover} from '../src/storage/workflow-checkpoint-publication-attempt-review.ts';
const id=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const h=(x:string)=>x.repeat(64),now=1800000000000;
const {privateKey}=generateKeyPairSync('ed25519');
const body={streamId:id(1),issuerId:id(2),revision:2,previousDigest:h('a'),registryCount:4,registryHead:h('b'),namespaces:[],issuedAt:now-1000,expiresAt:now+1000};
function envelope(b=body){
 const candidateSigningMessage=JSON.stringify(['checkpoint-signing-v1',b]),signature=sign(null,Buffer.from(candidateSigningMessage),privateKey).toString('hex');
 const candidateDigest=createHash('sha256').update(JSON.stringify(['checkpoint-record-v1',candidateSigningMessage,signature])).digest('hex');
 return {attemptId:id(3),signature,snapshotGeneration:9,snapshotDigest:h('c'),candidate:{status:'publication-candidate-references-only',execution:'disabled',streamId:b.streamId,expectedRevision:b.revision-1,expectedCheckpointDigest:b.previousDigest,candidateRevision:b.revision,candidateDigest,candidateSigningMessage,registryCount:b.registryCount,registryHead:b.registryHead,expiresAt:b.expiresAt}};
}
const f=envelope(),p=prepare(f);
const current={streamId:body.streamId,revision:1,checkpointDigest:body.previousDigest,registryCount:body.registryCount,registryHead:body.registryHead,snapshotGeneration:f.snapshotGeneration,snapshotDigest:f.snapshotDigest};
const submit={kind:'submitted',proposalDigest:p.proposalDigest,result:null};
const receipt={attemptId:f.attemptId,proposalDigest:p.proposalDigest,kind:'committed',recordId:f.attemptId,evidenceDigest:p.committedEvidenceDigest};
const response={kind:'response',proposalDigest:p.proposalDigest,result:receipt},missing={...response,result:null};
const lookup={...response,kind:'reconciliation'};
test('exact canonical record digest and immutable attempt bound to snapshot',()=>{
 assert.equal(createHash('sha256').update(p.canonicalRecord).digest('hex'),f.candidate.candidateDigest);assert.equal(p.execution,'disabled');assert.ok(Object.isFrozen(p.request));
 for(const patch of [{attemptId:id(4)},{snapshotGeneration:10},{snapshotDigest:h('d')}])assert.notEqual(prepare({...f,...patch}).proposalDigest,p.proposalDigest);
});
test('canonical bytes, signature and candidate metadata substitution rejected',()=>{
 assert.throws(()=>prepare({...f,signature:'0'.repeat(128)}));
 for(const patch of [{candidateDigest:h('f')},{expectedRevision:0},{registryHead:h('f')},{streamId:id(5)},{expiresAt:now+2},{candidateSigningMessage:f.candidate.candidateSigningMessage+' '}])assert.throws(()=>prepare({...f,candidate:{...f.candidate,...patch}}));
});
test('exact publication boundary checks snapshot, predecessor, registry and validity window',()=>{
 assert.equal(boundary(f,current,now).status,'snapshot-matches-only');
 for(const patch of [{streamId:id(5)},{revision:2},{checkpointDigest:h('f')},{registryCount:5},{registryHead:h('f')},{snapshotGeneration:10},{snapshotDigest:h('f')}])assert.equal(boundary(f,{...current,...patch},now).status,'held');
 assert.equal(boundary(f,current,body.expiresAt).status,'held');assert.equal(boundary(f,current,body.issuedAt-1).status,'held');
});
test('missing response and lookup stay unknown, no final rejection protocol',()=>{
 assert.equal(recover(f,[]).status,'not-submitted');assert.equal(recover(f,[submit,missing,{...lookup,result:null}]).status,'unknown');
 assert.equal(recover(f,[submit,{...response,result:{...receipt,kind:'rejected-final'}}]).status,'unknown');
});
test('exact response or lookup can reference a historical commit, never grant a retry',()=>{
 assert.equal(recover(f,[submit,response]).status,'committed-reference');assert.equal(recover(f,[submit,missing,lookup]).status,'committed-reference');
 assert.equal(boundary(f,current,body.expiresAt).status,'held');assert.equal(recover(f,[submit,lookup]).execution,'disabled');
});
test('delayed response cannot resolve unknown without exact reconciliation',()=>{
 assert.equal(recover(f,[submit,missing,response]).status,'unknown');assert.equal(recover(f,[submit,missing,response,lookup]).status,'committed-reference');
});
test('wrong evidence or record identity cannot prove commit; contradiction remains sticky',()=>{
 for(const patch of [{evidenceDigest:h('f')},{recordId:id(9)}]){
  const wrong={...response,result:{...receipt,...patch}};assert.equal(recover(f,[submit,wrong]).status,'unknown');
  const r=recover(f,[submit,response,wrong,lookup]);assert.equal(r.status,'unknown');assert.equal(r.conflict,true);
 }
});
test('exact submission binding and malformed inputs fail closed',()=>{
 assert.throws(()=>recover(f,[response]));assert.throws(()=>recover(f,[submit,submit]));assert.throws(()=>recover({...f,snapshotGeneration:10},[submit,response]));
 const bad={...f};Object.defineProperty(bad,'signature',{enumerable:true,get(){throw Error('getter');}});assert.throws(()=>prepare(bad),/CHECKPOINT_PUBLICATION_ATTEMPT_INVALID/);
});
