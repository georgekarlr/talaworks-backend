import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtempSync,writeFileSync,readFileSync,rmSync} from 'node:fs';
import {join,resolve} from 'node:path';
import {tmpdir} from 'node:os';
import {createPublicKey,verify} from 'node:crypto';
import {publicationFixture,successorPublicationFixture} from './fixtures/joined-checkpoint-publication-fixture.ts';
import {checkpointWitnessSigningMessage} from '../src/storage/workflow-checkpoint-witness-review.ts';
import {runDisposableCheckpointWitness} from '../scripts/disposable-checkpoint-witness-launcher.ts';
function withProbe(run:(probe:string)=>void){
 const dir=mkdtempSync(resolve(tmpdir(),'tw-witness-')),probe=join(dir,'probe');
 try{writeFileSync(probe,'unchanged');run(probe);assert.equal(readFileSync(probe,'utf8'),'unchanged');}
 finally{rmSync(dir,{recursive:true,force:true});}
}
test('separate restricted witness process returns public signatures only',()=>withProbe(probe=>{
 const f=publicationFixture(),next=successorPublicationFixture(f),plan={first:f.input,next};
 const a=runDisposableCheckpointWitness(plan,probe),b=runDisposableCheckpointWitness(plan,probe);
 assert.notEqual(a.witnessPin.publicKeySpkiHex,b.witnessPin.publicKeySpkiHex);
 assert.notEqual(a.witnessPin.publicKeySpkiHex,f.input.trust.publicKeySpkiHex);
 const pub=createPublicKey({key:Buffer.from(a.witnessPin.publicKeySpkiHex,'hex'),format:'der',type:'spki'});
 for(const row of a.attestations)assert.equal(verify(null,Buffer.from(checkpointWitnessSigningMessage(row.body)),pub,Buffer.from(row.signature,'hex')),true);
 assert.equal(a.attestations[1].body.previousSnapshotDigest,a.attestations[0].body.snapshotDigest);
}));
test('restricted witness rejects malformed or cross-stream plan',()=>withProbe(probe=>{
 const f=publicationFixture(),next=successorPublicationFixture(f);
 assert.throws(()=>runDisposableCheckpointWitness({first:f.input},probe),/DISPOSABLE_WITNESS_PROCESS_FAILED/);
 assert.throws(()=>runDisposableCheckpointWitness({first:f.input,next:{...next,trust:{...next.trust,streamId:'10000000-0000-4000-8000-000000000999'}}},probe),/DISPOSABLE_WITNESS_PROCESS_FAILED/);
}));
