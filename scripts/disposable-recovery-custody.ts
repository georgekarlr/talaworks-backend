// Public-only custody bundle split and offline restore verification.
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync} from 'node:fs';
import {reviewRecoveryCustody,reviewCustodiedPublicationRestore} from '../src/storage/workflow-recovery-custody-review.ts';
const [mode,...args]=process.argv.slice(2);
const json=(p:string)=>JSON.parse(readFileSync(p,'utf8'));
if(mode==='split'){
 assert.equal(args.length,4);
 const bundle=json(args[0]);assert.deepEqual(Object.keys(bundle).sort(),['pin','records']);
 const checked=reviewRecoveryCustody(bundle.pin,bundle.records);
 assert.equal(checked.revision,2);
 writeFileSync(args[1],JSON.stringify(bundle.pin),{mode:0o400,flag:'wx'});
 writeFileSync(args[2],JSON.stringify(bundle.records),{mode:0o400,flag:'wx'});
 writeFileSync(args[3],JSON.stringify(bundle.records.slice(0,1)),{mode:0o400,flag:'wx'});
}else if(mode==='review'){
 assert.equal(args.length,5);
 const [streamId,issuerId,publicKeySpkiHex,revision,expectedCheckpointDigest,count,headDigest,witnessId,witnessKey,...extra]=args[0].split('|');
 assert.equal(extra.length,0);
 const r=reviewCustodiedPublicationRestore(json(args[3]),json(args[4]),{witnessId,publicKeySpkiHex:witnessKey},
 {checkpoint:{streamId,issuerId,publicKeySpkiHex,expectedRevision:Number(revision),expectedCheckpointDigest},inventory:{count:Number(count),headDigest}},json(args[1]),json(args[2]));
 console.log([r.revision,r.inventoryCount,r.unresolved,r.freshness,r.execution].join('|'));
}else throw Error('INVALID_CUSTODY_COMMAND');
