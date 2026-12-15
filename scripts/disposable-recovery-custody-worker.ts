// One-shot restricted test process; public seals in, signed public records out.
import assert from 'node:assert/strict';
import {issueDisposableRecoveryCustody} from './disposable-recovery-custody-fixture.ts';
assert.equal(process.argv.length,5);
assert.ok(process.permission);
assert.equal(process.permission.has('fs.write'),false);
assert.equal(process.permission.has('child'),false);
assert.equal(process.permission.has('worker'),false);
assert.deepEqual(Object.keys(process.env).sort(),['LANG','PATH']);
const [stream,first,second]=process.argv.slice(2);
process.stdout.write(JSON.stringify(issueDisposableRecoveryCustody(stream,[first,second]))+'\n');
