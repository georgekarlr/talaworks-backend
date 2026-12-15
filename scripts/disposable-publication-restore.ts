// Disposable restore seal/review; no database access or authority.
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {derivePublicationRestoreSeal,reviewPublicationRestore} from '../src/storage/workflow-publication-restore-review.ts';
const [mode,pin,rowsPath,evidencePath,sealPath]=process.argv.slice(2);
assert.equal(process.argv.length,mode==='seal'?6:7);
const [streamId,issuerId,publicKeySpkiHex,revision,expectedCheckpointDigest,count,headDigest,witnessId,witnessKey,...extra]=pin.split('|');
assert.equal(extra.length,0);
const witness={witnessId,publicKeySpkiHex:witnessKey},checkpoint={streamId,issuerId,publicKeySpkiHex,expectedRevision:Number(revision),expectedCheckpointDigest},inventory={count:Number(count),headDigest};
const rows=JSON.parse(readFileSync(rowsPath,'utf8')),evidence=JSON.parse(readFileSync(evidencePath,'utf8'));
if(mode==='seal')console.log(derivePublicationRestoreSeal(witness,{checkpoint,inventory},rows,evidence).seal);
else if(mode==='review'){
 const seal=readFileSync(sealPath,'utf8').trim();
 const r=reviewPublicationRestore(seal,witness,{checkpoint,inventory},rows,evidence);
 console.log([r.revision,r.inventoryCount,r.unresolved,r.freshness,r.execution].join('|'));
}else throw Error('INVALID_RESTORE_COMMAND');
