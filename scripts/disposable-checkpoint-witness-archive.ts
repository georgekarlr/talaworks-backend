// Disposable offline archive recovery; supplied final pin retained separately.
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {reviewCheckpointWitnessArchive} from '../src/storage/workflow-checkpoint-witness-archive-review.ts';
const [pin,path]=process.argv.slice(2);
assert.equal(process.argv.length,4);
const [streamId,issuerId,publicKeySpkiHex,revision,expectedCheckpointDigest,count,headDigest,witnessId,witnessKey,...extra]=pin.split('|');
assert.equal(extra.length,0);
const result=reviewCheckpointWitnessArchive({witnessId,publicKeySpkiHex:witnessKey},
 {checkpoint:{streamId,issuerId,publicKeySpkiHex,expectedRevision:Number(revision),expectedCheckpointDigest},inventory:{count:Number(count),headDigest}},
 JSON.parse(readFileSync(path,'utf8')));
console.log([result.revision,result.inventoryCount,result.freshness,result.execution].join('|'));
