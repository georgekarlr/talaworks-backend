import test from 'node:test';
import assert from 'node:assert/strict';
import {chronologyGenesis,chronologyCommitDigest,reviewCommitChronology as review} from '../src/storage/workflow-commit-chronology-review.ts';
const id=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const h=(x:string)=>x.repeat(64),ns=h('a'),req=h('b'),obj=id(1),empty=id(2);
const members=[{objectId:obj,identityDigest:h('c')},{objectId:empty,identityDigest:h('d')}];
const n=(sequence:number,kind:string,fields:Record<string,unknown>,epoch=1)=>({namespaceDigest:ns,sequence,kind,epoch,...fields});
const node=(sequence:number,kind:string,record:number,extra:Record<string,unknown>={},epoch=1)=>n(sequence,kind,{recordId:id(record),requestDigest:req,...extra},epoch);
const o=(sequence:number,kind:string,record:number)=>({sequence,kind,operationId:id(record),requestDigest:req});
const namespaceEvents=[n(1,'register-key',{keyRef:id(3)}),node(2,'admit',4,{operation:'b2_authorize_account',objectId:null}),node(3,'dispatch',4),node(4,'issued',4),node(5,'admit',5,{operation:'b2_get_upload_url',objectId:null}),node(6,'dispatch',5),node(7,'issued',5),node(8,'admit',6,{operation:'b2_upload_file',objectId:obj}),node(9,'dispatch',6),n(10,'retire-key',{keyRef:id(3)}),n(11,'register-key',{keyRef:id(7)}),n(12,'begin-barrier',{barrierId:id(8)}),node(13,'uncertain',6,{},2),node(14,'close',6,{},2)];
const objectEvents=[o(1,'admit',6),o(2,'dispatch',6),{sequence:3,kind:'begin-fence',fenceId:id(9)},o(4,'uncertain',6),o(5,'conclude',6)];
type Pair=[unknown,unknown];
const pairs:Pair[]=namespaceEvents.flatMap((v,i):Pair[]=>i===7?[[v,objectEvents[0]]]:i===8?[[v,objectEvents[1]]]:i===11?[[v,null],[null,objectEvents[2]]]:i===12?[[v,objectEvents[3]]]:i===13?[[v,objectEvents[4]]]:[[v,null]]);
function fixture(p:Pair[]=pairs,nsEvents:readonly unknown[]=namespaceEvents,obEvents:readonly unknown[]=objectEvents){
 let previousDigest=chronologyGenesis(ns,1,members);
 const commits=p.map(([namespaceEvent,objectEvent],i)=>{const c={commitId:id(100+i),ordinal:i+1,previousDigest,namespaceEvent,objectId:objectEvent===null?null:obj,objectEvent};previousDigest=chronologyCommitDigest(c);return c;});
 return {namespaceDigest:ns,membershipRevision:1,members,namespaceEvents:nsEvents,objects:[{...members[0],events:obEvents},{...members[1],events:[]}],commits,checkpoint:{commitCount:commits.length,headDigest:previousDigest}};
}
test('full supplied transcript covers namespace-only issuance, rotation, barrier and paired operations',()=>{
 const r=review(fixture());assert.deepEqual([r.paired,r.namespaceOnly,r.objectOnly,r.commitCount],[4,10,1,15]);assert.equal(r.execution,'disabled');assert.ok(Object.isFrozen(r));
});
test('empty membership journal remains bound and order independent',()=>{
 const f=fixture();assert.equal(review({...f,members:[...members].reverse(),objects:[...f.objects].reverse()}).headDigest,review(f).headDigest);
 assert.throws(()=>review({...f,members:[members[0]],objects:[f.objects[0]]}));
 assert.throws(()=>review({...f,membershipRevision:2}));
});
test('missing, duplicate and reordered commits or mismatched checkpoint rejected',()=>{
 const f=fixture();assert.throws(()=>review({...f,commits:f.commits.slice(0,-1)}));
 assert.throws(()=>review({...f,commits:[...f.commits.slice(0,1),f.commits[0],...f.commits.slice(2)]}));
 assert.throws(()=>review({...f,commits:[f.commits[1],f.commits[0],...f.commits.slice(2)]}));
 assert.throws(()=>review({...f,checkpoint:{...f.checkpoint,headDigest:h('e')}}));
 assert.throws(()=>review(fixture(pairs.slice(0,-1))));
});
test('namespace-only tokens cannot fabricate object projections and paired writes cannot omit them',()=>{
 const bad=pairs.map(([a,b],i):Pair=>i===1?[a,objectEvents[0]]:i===7?[a,null]:[a,b]);assert.throws(()=>review(fixture(bad)));
 const missing=pairs.map(([a,b],i):Pair=>i===7?[a,null]:[a,b]);assert.throws(()=>review(fixture(missing)));
});
test('object fence must follow namespace barrier and late dispatch cannot pass it',()=>{
 const earlier=[...pairs];[earlier[11],earlier[12]]=[earlier[12],earlier[11]];assert.throws(()=>review(fixture(earlier)));
 const changed=namespaceEvents.map((e,i)=>i===12?{...e,kind:'dispatch'}:e);const oe=objectEvents.map((e,i)=>i===3?{...e,kind:'dispatch'}:e);
 const p=pairs.map(([a,b],i):Pair=>i===13?[changed[12],oe[3]]:[a,b]);assert.throws(()=>review(fixture(p,changed,oe)));
});
test('part-token issued observation is namespace-only but its other transitions are paired',()=>{
 const ne=namespaceEvents.map((v,i)=>i===7?{...v,operation:'b2_get_upload_part_url'}:v);
 const extra=node(14,'issued',6,{},2);const later=[...ne.slice(0,13),extra,{...ne[13],sequence:15}];
 const p:Pair[]=[...pairs.slice(0,7),[later[7],objectEvents[0]],...pairs.slice(8,-1),[extra,null],[later[14],objectEvents[4]]];
 assert.equal(review(fixture(p,later)).namespaceOnly,11);
});
test('exact projection changes and reused logical IDs fail',()=>{
 const f=fixture();const changed=objectEvents.map((v,i)=>i===1?{...v,requestDigest:h('e')}:v);assert.throws(()=>review({...f,objects:[{...f.objects[0],events:changed},f.objects[1]]}));
 const bad=namespaceEvents.map((v,i)=>i===10?{...v,keyRef:id(3)}:v);const p=pairs.map(([a,b],i):Pair=>i===10?[bad[10],b]:[a,b]);assert.throws(()=>review(fixture(p,bad)));
});
test('malformed decoded records fail closed',()=>{
 const f=fixture(),getter={...f};Object.defineProperty(getter,'commits',{enumerable:true,get(){throw Error('getter invoked');}});assert.throws(()=>review(getter),/COMMIT_CHRONOLOGY_INVALID/);
 const sparse=[...f.commits];delete sparse[1];assert.throws(()=>review({...f,commits:sparse}));
 assert.throws(()=>review({...f,checkpoint:{...f.checkpoint,'x,y':0}}));
});
