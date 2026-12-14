import test from 'node:test';
import assert from 'node:assert/strict';
import {reviewCredentialLineage as review} from '../src/storage/workflow-credential-lineage-model.ts';
const id=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const h=(c:string)=>c.repeat(64),ns=h('a'),req=h('b'),proof=h('c');
const e=(sequence:number,kind:string,data:Record<string,unknown>,epoch=1)=>({namespaceDigest:ns,sequence,epoch,kind,...data});
const key=e(1,'register-key',{keyRef:id(1),role:'transfer'});
const admit=(sequence:number,recordId:number,parentId:number,operation:string,objectId:string|null=null,physicalDigest:string|null=null,sessionDigest:string|null=null)=>e(sequence,'admit',{recordId:id(recordId),parentId:id(parentId),operation,requestDigest:req,objectId,physicalDigest,sessionDigest});
const step=(sequence:number,kind:string,recordId:number,data:Record<string,unknown>={},epoch=1)=>e(sequence,kind,{recordId:id(recordId),requestDigest:req,...data},epoch);
const account=[key,admit(2,2,1,'b2_authorize_account'),step(3,'dispatch',2),step(4,'issued',2,{outcomeDigest:proof})];
const bucket=[...account,admit(5,3,2,'b2_get_upload_url'),step(6,'dispatch',3),step(7,'issued',3,{outcomeDigest:proof})];
const close=(sequence:number,recordId:number,token:boolean,epoch=1)=>step(sequence,'close',recordId,{outcomeDigest:proof,drainDigest:proof,unusableDigest:token?proof:null,inventoryDigest:token?proof:null},epoch);
const deny=(events:readonly unknown[])=>assert.throws(()=>review(ns,events),/CREDENTIAL_LINEAGE_INVALID/);
test('namespace records immutable and exact sequence/epoch required',()=>{
 const r=review(ns,bucket);assert.equal(r.outstanding,2);assert.ok(Object.isFrozen(r)&&Object.isFrozen(r.records)&&Object.isFrozen(r.records[0]));
 assert.deepEqual(review(ns,JSON.parse(JSON.stringify(bucket))),r);deny([{...key,namespaceDigest:h('d')}]);deny([{...key,sequence:2}]);deny([{...key,secret:'not-accepted'}]);
});
test('namespace bucket token may span objects; close must wait for descendants',()=>{
 const a=admit(8,4,3,'b2_upload_file',id(10),h('d')),b=admit(9,5,3,'b2_upload_file',id(11),h('e'));
 const history=[...bucket,a,b,step(10,'dispatch',4),step(11,'dispatch',5)];
 deny([...history,close(12,3,true)]);deny([...history,close(12,2,true)]);
 const done=[...history,close(12,4,false),close(13,5,false),close(14,3,true),close(15,2,true)];
 assert.equal(review(ns,done).outstanding,0);assert.equal(review(ns,done).activeKeys,1);
});
test('rotation retains old root and unknown issuance; no new use after retirement',()=>{
 const history=[key,admit(2,2,1,'b2_authorize_account'),step(3,'dispatch',2),step(4,'uncertain',2),e(5,'retire-key',{keyRef:id(1),evidenceDigest:proof}),e(6,'register-key',{keyRef:id(9),role:'transfer'})];
 const r=review(ns,history);assert.equal(r.activeKeys,1);assert.equal(r.outstanding,1);assert.equal(r.keys[0].state,'retired');
 deny([...history,admit(7,8,1,'b2_authorize_account')]);deny([...history,e(7,'register-key',{keyRef:id(1),role:'transfer'})]);
 deny([...history,step(7,'never-dispatched',2,{revocationDigest:proof,exclusionDigest:proof})]);
 assert.equal(review(ns,[...history,close(7,2,true)]).outstanding,0);
});
test('barrier blocks new roots/admissions and dispatch but accepts late issuance',()=>{
 const history=[key,admit(2,2,1,'b2_authorize_account'),step(3,'dispatch',2),e(4,'begin-barrier',{barrierId:id(20)})];
 deny([...history,e(5,'register-key',{keyRef:id(9),role:'transfer'},2)]);deny([...history,{...admit(5,8,1,'b2_authorize_account'),epoch:2}]);
 const late=[...history,step(5,'issued',2,{outcomeDigest:proof},2)];assert.equal(review(ns,late).outstanding,1);
 deny([...late,{...admit(6,3,2,'b2_get_upload_url'),epoch:2}]);deny([...late,close(6,2,false,2)]);
 const closed=[...late,close(6,2,true,2),e(7,'retire-key',{keyRef:id(1),evidenceDigest:proof},2)];assert.equal(review(ns,closed).outstanding,0);assert.equal(review(ns,closed).status,'review-only');
});
test('admitted but never dispatched requires explicit revocation and exclusion',()=>{
 const history=[key,admit(2,2,1,'b2_authorize_account'),e(3,'begin-barrier',{barrierId:id(20)})];
 deny([...history,step(4,'dispatch',2,{},2)]);deny([...history,step(4,'never-dispatched',2,{revocationDigest:proof,exclusionDigest:''},2)]);
 assert.equal(review(ns,[...history,step(4,'never-dispatched',2,{revocationDigest:proof,exclusionDigest:proof},2)]).outstanding,0);
});
test('multipart token exact object/session and alias checks',()=>{
 const a=[{...key,role:'multipart-transfer'},...account.slice(1)];
 const part=[...a,admit(5,3,2,'b2_get_upload_part_url',id(10),h('d'),h('e')),step(6,'dispatch',3),step(7,'issued',3,{outcomeDigest:proof})];
 deny([...part,admit(8,4,3,'b2_upload_part',id(11),h('f'),h('e'))]);deny([...part,admit(8,4,3,'b2_upload_part',id(10),h('d'),h('f'))]);
 deny([...part,admit(8,4,2,'b2_upload_part',id(10),h('d'),h('e'))]);
 const child=admit(8,4,3,'b2_upload_part',id(10),h('d'),h('e'));assert.equal(review(ns,[...part,child]).outstanding,3);
 deny([...bucket,admit(8,4,3,'b2_upload_file',id(10),h('d')),admit(9,5,3,'b2_upload_file',id(11),h('d'))]);
});
test('inspection and cleanup credential roles cannot mint upload tokens',()=>{
 for(const role of ['inspection','cleanup','multipart-cleanup'])deny([{...key,role},...account.slice(1),admit(5,3,2,'b2_get_upload_url')]);
 deny([...bucket,admit(8,4,2,'b2_upload_file',id(10),h('d'))]);deny([...bucket,admit(8,3,2,'b2_get_upload_url')]);
});
test('dispatch duplication and incomplete closure references denied',()=>{
 const a=[...bucket,admit(8,4,3,'b2_upload_file',id(10),h('d')),step(9,'dispatch',4)];
 deny([...a,step(10,'dispatch',4)]);deny([...a,step(10,'issued',4,{outcomeDigest:proof})]);deny([...a,{...close(10,4,false),drainDigest:null}]);
 deny([...bucket,{...close(8,3,true),inventoryDigest:null}]);deny([...bucket,{...close(8,3,true),unusableDigest:null}]);
});
