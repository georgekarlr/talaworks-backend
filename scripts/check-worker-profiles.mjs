// Offline checks on the artifacts built by the Workers review workflow.
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {join} from 'node:path';
import {assertInactiveBillingBundle} from './check-inactive-billing-bundle.mjs';

const dir=process.argv[2];
function profile(name,entry){
 const meta=JSON.parse(readFileSync(join(dir,name+'-meta.json'),'utf8'));
 const outputs=Object.values(meta.outputs).filter(o=>o.entryPoint);
 assert.equal(outputs.length,1);
 const [output]=outputs;
 assert.equal(output.entryPoint,entry);
 return {meta,output};
}
for(const [name,entry] of [['compatibility','src/workers/compatibility-entry.ts'],['canonical-review','src/workers/canonical-production-entry.ts']]){
 const {meta,output}=profile(name,entry);
 assertInactiveBillingBundle(meta,entry);
 assert.ok(!output.exports.includes('AnnualCheckoutReader'));
}
const {output}=profile('annual','src/workers/annual-compatibility-entry.ts');
assert.deepEqual([...output.exports].sort(),['AnnualCheckoutReader','default']);
for(const path of ['src/workers/annual-checkout-reader.mjs','src/workers/paymongo-webhook.mjs',
 'src/workers/annual-owner-edge.ts','src/http/annual-checkout.ts','src/billing/qrph.ts']){
 assert.ok(output.inputs[path]?.bytesInOutput>0,'Missing annual implementation '+path);
}
console.log('PASS separate annual Worker, checkout, webhook and reader. Both inactive graphs remain closed.');
