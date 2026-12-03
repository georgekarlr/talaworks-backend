import test from 'node:test';
import assert from 'node:assert/strict';
import {parseTransitionReceipt,type TransitionScope} from '../src/workflow/workflow-transition.ts';
const id=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const source={applicationId:id(1),visitId:id(2),stepInstanceId:id(3),routeId:id(4),visitRevision:8,stepRevision:7};
const scope:TransitionScope={...source,outcome:'next_step'};
const next={applicationId:id(1),visitId:id(2),stepInstanceId:id(5),submissionId:id(6),visitRevision:9,stepRevision:1,submissionRevision:1,kind:'primary',required:true,stepState:'awaiting_submission',submissionState:'awaiting_submission'};
const receipt={...scope,visitRevision:9,stepRevision:8,visitState:'active',stepState:'completed',optionalClosed:2,next};
test('same-group transition creates a fresh scoped primary unit and increments revisions once',()=>{
 assert.deepEqual(parseTransitionReceipt(receipt,scope),receipt);
 for(const bad of [{...receipt,visitRevision:10},{...receipt,stepRevision:7},{...receipt,next:{...next,visitId:id(99)}},{...receipt,next:{...next,stepInstanceId:source.stepInstanceId}},{...receipt,next:{...next,submissionRevision:2}},{...receipt,next:{...next,kind:'additional'}}])assert.throws(()=>parseTransitionReceipt(bad,scope));
});
test('terminal and cross-group receipts disclose only source state',()=>{
 for(const [outcome,visitState,stepState] of [['approve','approved','completed'],['reject','rejected','rejected'],['next_group','transferred','completed']] as const){
  const expected={...scope,outcome};
  const r={...receipt,outcome,visitState,stepState,next:null};
  assert.deepEqual(parseTransitionReceipt(r,expected),r);
  assert.throws(()=>parseTransitionReceipt({...r,next},expected));
  assert.throws(()=>parseTransitionReceipt({...r,destinationVisitId:id(99)},expected));
 }
});
test('scope, route, status and optional disposition count fail closed',()=>{
 for(const bad of [{...receipt,applicationId:id(99)},{...receipt,routeId:id(99)},{...receipt,stepState:'rejected'},{...receipt,visitState:'approved'},{...receipt,optionalClosed:-1},{...receipt,optionalClosed:1.5},{...receipt,optionalClosed:'2'}])assert.throws(()=>parseTransitionReceipt(bad,scope));
});

test('next step may be redacted for staff assigned only to the source step',()=>{
 const redacted={...receipt,next:null};assert.deepEqual(parseTransitionReceipt(redacted,scope),redacted);
});
