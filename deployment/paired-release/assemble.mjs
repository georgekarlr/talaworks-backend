// Rehearse locally. The trusted manifest and private export stay outside this
// repository. Neither the input directory nor its files are ever modified.
import {createHash} from 'node:crypto';
import {readFileSync,readdirSync,lstatSync} from 'node:fs';
import {resolve} from 'node:path';
import {build} from 'esbuild';
import assert from 'node:assert/strict';

const root=resolve(import.meta.dirname,'../..');
const replacements=['checkout-status.mjs','intake-core.mjs','renewal.mjs','tala.mjs'];
const digest=bytes=>createHash('sha256').update(bytes).digest('hex');
const sorted=object=>Object.keys(object).sort();

export function inventory(files){
  return Object.fromEntries(sorted(files).map(name=>[name,digest(files[name])]));
}

export function readBaseline(dir,manifest,version){
  assert.equal(manifest.schema,1);
  assert.equal(manifest.entry,'worker.mjs');
  assert.match(version,/^[a-f0-9-]{36}$/);
  assert.deepEqual(manifest.runtime.versions,[{version_id:version,percentage:100}]);
  assert.deepEqual(sorted(manifest.overlay),replacements);
  const names=sorted(manifest.baseline);
  assert.equal(names.length,25);
  assert.ok(names.includes(manifest.entry));
  assert.deepEqual(readdirSync(dir).sort(),names,'Unexpected or missing baseline module');
  const files=Object.fromEntries(names.map(name=>{
    assert.match(name,/^[a-z][a-z0-9-]*\.mjs$/);
    const path=resolve(dir,name);
    assert.ok(lstatSync(path).isFile(),'Expected a regular module');
    return [name,readFileSync(path)];
  }));
  assert.deepEqual(inventory(files),manifest.baseline,'Baseline checksum mismatch');
  return files;
}

export async function assemble(baseline,manifest){
  assert.deepEqual(inventory(baseline),manifest.baseline);
  const candidate={...baseline};
  // The outer document handler and storage entry come from the reviewed export.
  // Only replace the inner policy. Preserve the external subscription adapter.
  const core=await build({
    absWorkingDir:root,entryPoints:['deployment/stage-activity/intake-entry.mjs'],
    bundle:true,platform:'node',format:'esm',external:['./subscriptions-entry.mjs'],write:false
  });
  assert.equal(core.outputFiles.length,1);
  for(const name of replacements){
    assert.ok(Object.hasOwn(baseline,name));
    candidate[name]=name==='intake-core.mjs'?Buffer.from(core.outputFiles[0].contents):
      readFileSync(resolve(root,'deployment/ceintelly',name));
  }
  const actual=inventory(candidate);
  assert.deepEqual(sorted(actual).filter(n=>actual[n]!==manifest.baseline[n]),replacements);
  assert.deepEqual(actual,{...manifest.baseline,...manifest.overlay},'Unexpected candidate bytes');
  return candidate;
}
