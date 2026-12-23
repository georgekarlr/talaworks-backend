// Disposable orchestration only. Pass public fixture inputs to the restricted
// witness process and persist only its public response.
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync} from 'node:fs';
import {runDisposableCheckpointWitness} from './disposable-checkpoint-witness-launcher.ts';
const [first,next,out,probe]=process.argv.slice(2);
assert.equal(process.argv.length,6);
const bundle=runDisposableCheckpointWitness({first:JSON.parse(readFileSync(first,'utf8')),next:JSON.parse(readFileSync(next,'utf8'))},probe);
writeFileSync(out,JSON.stringify(bundle),{mode:0o600,flag:'wx'});
