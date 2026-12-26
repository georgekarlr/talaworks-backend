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
const baseline=new Map();
for(const [name,entry,alias,storage] of [
 ['compatibility','compatibility-entry',false,false],
 ['canonical-review','canonical-production-entry',false,true],
 ['annual','annual-compatibility-entry',true,false],
 ['annual-storage','annual-storage-entry',true,true]
]){
 const path='src/workers/'+entry+'.ts';
 const {meta,output}=profile(name,path);
 for(const module of ['user-storage-worker','user-storage-serving','user-storage-candidate']){
  const source='src/workers/'+module+'.ts';
  if(storage)assert.ok(output.inputs[source]?.bytesInOutput>0,name+' missing '+source);
  else assert.ok(!Object.hasOwn(meta.inputs,source),name+' includes '+source);
 }
 assert.ok(!output.exports.includes('AnnualCheckoutReader'));
 if(!alias){
  assertInactiveBillingBundle(meta,path);
  baseline.set(storage,Object.keys(meta.inputs).sort());
  continue;
 }
 // Review aliases may add their entry module and nothing else.
 assert.deepEqual(output.exports,['default']);
 assert.deepEqual(Object.keys(meta.inputs).filter(input=>input!==path).sort(),baseline.get(storage));
}
console.log('PASS all Worker profiles exclude payment implementations and preserve storage boundaries.');
