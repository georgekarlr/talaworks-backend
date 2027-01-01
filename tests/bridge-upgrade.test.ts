import test from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {randomUUID} from 'node:crypto';
import {PGlite} from '@electric-sql/pglite';
import {recoverPending} from '../src/bridge/recovery.ts';
import {issuerUrl} from '../src/bridge/policy.ts';

test('upgrade preserves prior confirmations and excludes ambiguous HTTP writes from automatic recovery',async()=>{
  const db=new PGlite();
  try{
    const migration=await readFile(new URL('../src/bridge/upgrade-recovery.sql',import.meta.url),'utf8');
    await db.exec(`CREATE SCHEMA talabridge;
      CREATE TABLE talabridge.clients(id uuid PRIMARY KEY);
      CREATE TABLE talabridge.grants(id uuid PRIMARY KEY);
      CREATE TABLE talabridge.commands(client uuid,principal uuid,intent uuid,fingerprint text,application uuid,
        action text,started_at bigint,completed_at bigint,receipt uuid,PRIMARY KEY(client,principal,intent));`);
    for(const completed of [null,500]){
      await db.query("INSERT INTO talabridge.commands VALUES($1,$2,$3,'fingerprint',$4,'submit',100,$5,$6)",
        [randomUUID(),randomUUID(),randomUUID(),randomUUID(),completed,completed?randomUUID():null]);
    }
    await db.exec(migration);
    const {rows}=await db.query<{operation:string;receipt:string|null;native_atomic:boolean}>('SELECT * FROM talabridge.commands ORDER BY started_at');
    assert.equal(rows.length,2);
    assert.notEqual(rows[0].operation,rows[1].operation);
    assert.equal(rows.filter(row=>row.receipt).length,1);
    assert.ok(rows.every(row=>!row.native_atomic));
    assert.equal((await recoverPending(db,{query:async()=>assert.fail()})).checked,0);
    await assert.rejects(recoverPending(db,db,{limit:201}));
    await assert.rejects(recoverPending(db,db,{after:'invalid'}));
  }finally{await db.close();}
});

test('issuer validation accepts a bare HTTPS origin and rejects credentials, query and fragments',()=>{
  assert.equal(issuerUrl('https://accounts.example.invalid').host,'accounts.example.invalid');
  for(const value of ['https://user@accounts.example.invalid','http://accounts.example.invalid',
    'https://accounts.example.invalid/?tenant=bad','https://accounts.example.invalid/#test'])
    assert.throws(()=>issuerUrl(value));
});
