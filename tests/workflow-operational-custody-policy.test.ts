import test from 'node:test';
import assert from 'node:assert/strict';
import {operationalCustodyPolicyVersion as version,operationalCustodyPolicyDigest as digest,operationalCustodyRequirements as rules,reviewOperationalCustodyPolicy as review} from '../src/storage/workflow-operational-custody-policy.ts';
const streamId='10000000-0000-4000-8000-000000000900';
const input=(evidence:unknown=[])=>({policyVersion:version,policyDigest:digest,streamId,evidence});
const entry=(i:number,classification='synthetic')=>({controlId:rules[i].controlId,classification,referenceDigest:(i+1).toString(16).padStart(64,'0')});
test('missing evidence leaves all ten required controls blocked',()=>{
 const r=review(input());assert.equal(r.requiredCount,10);assert.equal(r.missingCount,10);assert.equal(r.acceptedCount,0);assert.equal(r.execution,'disabled');
 assert.equal(r.status,'operational-custody-no-go');assert.ok(r.controls.every(c=>!c.accepted));
});
test('complete synthetic coverage never satisfies operational policy',()=>{
 const r=review(input(rules.map((_,i)=>entry(i))));
 assert.equal(r.syntheticCount,10);assert.equal(r.missingCount,0);assert.equal(r.acceptedCount,0);
});
test('complete external claims still require independent verification',()=>{
 const r=review(input(rules.map((_,i)=>entry(i,'external-claimed'))));
 assert.equal(r.externalReviewRequiredCount,10);assert.equal(r.acceptedCount,0);assert.equal(r.status,'operational-custody-no-go');
});
test('mixed evidence produces deterministic ordered report bound to stream and policy',()=>{
 const a=entry(0),b=entry(4,'external-claimed'),r=review(input([a,b]));
 assert.equal(r.reportDigest,review(input([b,a])).reportDigest);
 assert.notEqual(r.reportDigest,review({...input([a,b]),streamId:'10000000-0000-4000-8000-000000000901'}).reportDigest);
 assert.equal(r.syntheticCount,1);assert.equal(r.externalReviewRequiredCount,1);assert.equal(r.missingCount,8);
 assert.ok(Object.isFrozen(r)&&Object.isFrozen(r.controls)&&Object.isFrozen(r.controls[0]));
});
test('unknown controls, duplicate evidence and self-approval fail closed',()=>{
 for(const evidence of [[{...entry(0),controlId:'unknown'}],[entry(0),entry(0)],[entry(0),{...entry(1),referenceDigest:entry(0).referenceDigest}],[entry(0,'verified')],[{...entry(0),accepted:true}],[{...entry(0),referenceDigest:'bad'}]])assert.throws(()=>review(input(evidence)));
});
test('wrong policy identity, stream and malformed input are rejected',()=>{
 for(const raw of [null,{...input(),policyVersion:'future'},{...input(),policyDigest:'f'.repeat(64)},{...input(),streamId:'invalid'},{...input(),execution:'enabled'},input(null)])assert.throws(()=>review(raw));
});
