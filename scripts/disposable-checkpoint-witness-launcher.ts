// Test-only public-plan handoff. No private keys in this parent process.
import assert from 'node:assert/strict';
import {spawnSync} from 'node:child_process';
import {resolve} from 'node:path';
import {fileURLToPath} from 'node:url';
const root=fileURLToPath(new URL('../',import.meta.url));
const worker=resolve(root,'scripts/disposable-checkpoint-witness-worker.ts');
const maxBytes=16*1024*1024;
export function runDisposableCheckpointWitness(plan:unknown,probe:string){
 const input=JSON.stringify(plan);
 assert.ok(typeof input==='string'&&Buffer.byteLength(input)<=maxBytes);
 const result=spawnSync(process.execPath,[
  '--experimental-strip-types','--permission',
  '--allow-fs-read='+resolve(root,'package.json'),
  '--allow-fs-read='+resolve(root,'src'),
  '--allow-fs-read='+resolve(root,'tests/fixtures/checkpoint-witness-fixture.ts'),
  '--allow-fs-read='+worker,worker,probe
 ],{cwd:root,env:{PATH:process.env.PATH??'',LANG:'C'},input,encoding:'utf8',timeout:20000,maxBuffer:1024*1024});
 if(result.error||result.status!==0||result.signal!==null)throw Error('DISPOSABLE_WITNESS_PROCESS_FAILED',{cause:result.error??result.stderr});
 const bundle=JSON.parse(result.stdout);
 assert.deepEqual(Object.keys(bundle).sort(),['attestations','witnessPin']);
 assert.deepEqual(Object.keys(bundle.witnessPin).sort(),['publicKeySpkiHex','witnessId']);
 assert.match(bundle.witnessPin.publicKeySpkiHex,/^302a300506032b6570032100[a-f0-9]{64}$/);
 assert.equal(bundle.witnessPin.witnessId,'10000000-0000-4000-8000-000000000903');
 assert.equal(bundle.attestations.length,2);
 for(const a of bundle.attestations){
  assert.deepEqual(Object.keys(a).sort(),['body','signature']);
  assert.match(a.signature,/^[a-f0-9]{128}$/);
  assert.equal(a.body.witnessId,bundle.witnessPin.witnessId);
 }
 return bundle;
}
