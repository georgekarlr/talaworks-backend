import {test} from 'node:test';
import assert from 'node:assert/strict';
import {mkdtempSync,rmSync,writeFileSync,symlinkSync,unlinkSync} from 'node:fs';
import {join} from 'node:path';
import {tmpdir} from 'node:os';
import {randomUUID} from 'node:crypto';
import {inventory,readBaseline,assemble} from './assemble.mjs';

test('a release cannot silently replace the baseline or another module',async t=>{
  const dir=mkdtempSync(join(tmpdir(),'package-fixture-'));
  t.after(()=>rmSync(dir,{recursive:true,force:true}));
  const version=randomUUID();
  const files=['worker.mjs','checkout-status.mjs','intake-core.mjs','renewal.mjs','tala.mjs',
    ...Array.from({length:20},(_,i)=>'fixture-'+i+'.mjs')];
  const contents=Object.fromEntries(files.map(name=>[name,Buffer.from('// '+name)]));
  for(const name of files)writeFileSync(join(dir,name),contents[name]);
  const manifest={schema:1,entry:'worker.mjs',runtime:{versions:[{version_id:version,percentage:100}]},
    baseline:inventory(contents),overlay:inventory(Object.fromEntries(files.slice(1,5).map(n=>[n,'unexpected'])))};
  const read=()=>readBaseline(dir,manifest,version);
  assert.deepEqual(read(),contents);
  assert.throws(()=>readBaseline(dir,manifest,randomUUID()));
  await assert.rejects(assemble(read(),manifest),/Unexpected candidate bytes/);
  manifest.overlay['worker.mjs']=manifest.baseline['worker.mjs'];
  assert.throws(read);
  delete manifest.overlay['worker.mjs'];
  const extra=join(dir,'extra.mjs'),root=join(dir,'worker.mjs');
  writeFileSync(extra,'extra');
  assert.throws(read,/Unexpected or missing/);
  unlinkSync(extra);
  writeFileSync(root,'modified');
  assert.throws(read,/Baseline checksum/);
  unlinkSync(root);
  assert.throws(read,/Unexpected or missing/);
  symlinkSync('fixture-0.mjs',root);
  assert.throws(read,/regular module/);
});
