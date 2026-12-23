// Disposable test-only witness process. One bounded public-plan input on stdin,
// one public attestation bundle on stdout. No long-lived signing interface.
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync} from 'node:fs';
import {isAbsolute,normalize} from 'node:path';
import {spawnSync} from 'node:child_process';
import {snapshotChronologyData} from '../src/storage/workflow-commit-chronology-review.ts';
import {syntheticCheckpointWitness} from '../tests/fixtures/checkpoint-witness-fixture.ts';
const maxBytes=16*1024*1024;
// The caller supplies an existing disposable file outside the read allowlist.
// Exercise actual denied read/write/spawn, not just flags.
const [probe]=process.argv.slice(2);
assert.equal(process.argv.length,3);
// Test runners may place the disposable directory under a workspace.
assert.ok(typeof probe==='string'&&isAbsolute(probe)&&normalize(probe)===probe&&
 (probe.startsWith('/tmp/tw-')||/[/]tw-witness-[A-Za-z0-9]{6}[/]probe$/.test(probe)));
assert.ok(process.permission);
assert.equal(process.permission.has('fs.read',probe),false);
assert.equal(process.permission.has('fs.write',probe),false);
assert.equal(process.permission.has('child'),false);
assert.equal(process.permission.has('worker'),false);
const denied=(e:unknown)=>typeof e==='object'&&e!==null&&'code' in e&&e.code==='ERR_ACCESS_DENIED';
assert.throws(()=>readFileSync(probe),denied);
assert.throws(()=>writeFileSync(probe,'denied',{flag:'wx'}),denied);
assert.throws(()=>spawnSync(process.execPath,['--version']),denied);
assert.deepEqual(Object.keys(process.env).sort(),['LANG','PATH']);
const chunks:Buffer[]=[];let length=0;
for await(const chunk of process.stdin){
 const bytes=Buffer.isBuffer(chunk)?chunk:Buffer.from(chunk);
 length+=bytes.length;
 if(length>maxBytes)throw Error('WITNESS_INPUT_TOO_LARGE');
 chunks.push(bytes);
}
const raw=snapshotChronologyData(JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(Buffer.concat(chunks,length))));
assert.ok(raw&&typeof raw==='object'&&!Array.isArray(raw));
assert.deepEqual(Object.keys(raw).sort(),['first','next']);
assert.equal(raw.first.trust.expectedRevision,0);
assert.equal(raw.next.trust.expectedRevision,1);
assert.equal(raw.first.trust.streamId,raw.next.trust.streamId);
assert.equal(raw.first.trust.issuerId,raw.next.trust.issuerId);
assert.equal(raw.first.trust.publicKeySpkiHex,raw.next.trust.publicKeySpkiHex);
const result=syntheticCheckpointWitness(raw.first,raw.next);
process.stdout.write(JSON.stringify(result)+'\n');
