import test from 'node:test';
import assert from 'node:assert/strict';
import {derivePublicationInventory,reviewPublicationInventory} from '../src/storage/workflow-publication-inventory-review.ts';
const id=(n:number)=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
const hash=(s:string)=>s.repeat(64);
const stream=id(9);
const a={attemptId:id(1),proposalDigest:hash('a'),recordDigest:hash('b'),revision:1};
const b={attemptId:id(2),proposalDigest:hash('c'),recordDigest:hash('d'),revision:2};
const c={attemptId:id(3),proposalDigest:hash('e'),recordDigest:hash('d'),revision:2};
const events=[{kind:'submitted',...a},{kind:'committed',...a},{kind:'submitted',...b},{kind:'submitted',...c},{kind:'committed',...b}];
const baseline=derivePublicationInventory(stream,events);
const pin={count:baseline.count,headDigest:baseline.headDigest};
const review=(rows:unknown=baseline.events,attempts:unknown=baseline.attempts,records:unknown=baseline.records)=>reviewPublicationInventory(stream,pin,rows,attempts,records);
test('inventory retains the unresolved competitor even when record bytes match',()=>{
 const r=review();assert.equal(r.count,5);assert.equal(r.committedRevision,2);assert.deepEqual(r.unresolved,[c]);assert.equal(r.records.length,2);
});
test('inventory rejects coherent omission under independent pin',()=>{
 const shortened=derivePublicationInventory(stream,events.filter(e=>e.attemptId!==c.attemptId));
 assert.throws(()=>review(shortened.events,shortened.attempts,shortened.records));
});
test('inventory rejects altered ordinals, digest links, or row order',()=>{
 for(const rows of [[...baseline.events].reverse(),baseline.events.map((e,i)=>i===1?{...e,ordinal:3}:e),baseline.events.map((e,i)=>i===1?{...e,previousDigest:hash('0')}:e)])assert.throws(()=>review(rows));
});
test('inventory rejects absent or fabricated attempt and commit projections',()=>{
 assert.throws(()=>review(baseline.events,[a,b],[a,b]));
 assert.throws(()=>review(baseline.events,[a,b,c],[a,b,c]));
 assert.throws(()=>review(baseline.events,[a,b,c],[a]));
});
test('inventory rejects commit without submission, skipped revisions and duplicate proposals',()=>{
 for(const bad of [[events[1]],[events[2]],[events[0],events[0]],[events[0],events[1],events[2],{kind:'committed',...c}],[events[0],{kind:'submitted',...a,attemptId:id(4)}]])assert.throws(()=>derivePublicationInventory(stream,bad));
});
