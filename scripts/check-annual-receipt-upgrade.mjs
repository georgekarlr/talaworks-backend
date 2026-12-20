// This rehearsal is confined to the disposable in-process owner fixture.
import assert from 'node:assert/strict';
import {ownerFixture} from './annual-owner-fixture.mjs';
import {receiptUpgrade} from './annual-receipt-upgrade.mjs';

const f=await ownerFixture();
const {db,sql}=f;
const install=receiptUpgrade();
const snapshot=async()=> (await db.query(`
 SELECT oid, proacl::text, pg_get_functiondef(oid) AS definition FROM pg_proc
 WHERE oid IN ('tw_identity.annual_payment_status_v1(uuid)'::regprocedure,
               'tw_annual_monitoring.owner_command_v1(text,text)'::regprocedure)
 ORDER BY oid`)).rows;

// Reconstruct the previous definitions. The upgrade independently checks both
// bodies against the exact pre-upgrade revision before it can replace them.
const status=sql('pending-annual-plan')
 .replace(/ -- A provider timestamp[^\n]*\n -- the latest paid-through[^\n]*\n/,'')
 .replace(',q.ends DESC,q.invoice DESC','')
 .replace('i.period_end AS ends,i.invoice_id AS invoice,','')
 .replace(',i.period_end DESC,i.invoice_id DESC','');
const owner=sql('annual-owner-command')
 .replace('CREATE FUNCTION','CREATE OR REPLACE FUNCTION')
 .replace(/   -- Keep equal payment timestamps[^\n]*\n/,'')
 .replace('\n       ORDER BY p.paid_at DESC,i.period_end DESC,i.invoice_id DESC',' ORDER BY p.paid_at DESC');
try{
 const expected=await snapshot();
 await db.exec(status+owner);
 const previous=await snapshot();
 assert.notDeepEqual(previous,expected);
 await db.exec(owner.replace('Restricted command','Changed command'));
 const drifted=await snapshot();
 await assert.rejects(db.exec(install),/Unreviewed annual definition/);
 assert.deepEqual(await snapshot(),drifted,'the first function must roll back if the second fails');
 await db.exec(owner);
 await f.enable();
 await assert.rejects(db.exec(install),/Unexpected annual permissions/);
 await db.exec('revoke execute on function tw_annual_monitoring.owner_command_v1(text,text) from tw_annual_monitor');
 await db.exec("insert into tw_annual_monitoring.evidence_v1(envelope,mac) values(repeat('x',80),repeat('0',64))");
 await assert.rejects(db.exec(install),/payment work is pending/);
 await db.exec('delete from tw_annual_monitoring.evidence_v1');
 assert.deepEqual(await snapshot(),previous);
 await db.exec('BEGIN');
 await db.exec(install);
 assert.deepEqual(await snapshot(),expected);
 await db.exec('ROLLBACK');
 assert.deepEqual(await snapshot(),previous);
 await db.exec(install);
 assert.deepEqual(await snapshot(),expected);
 await db.exec(install);
 assert.deepEqual(await snapshot(),expected);
 assert.equal((await f.ok()).receipts.length,0);
 assert.equal(f.posts(),0);
 console.log('PASS prior definitions, atomic rollback, grant drift, pending evidence, preserved function identities and permissions, repeat application, no checkout');
}finally{await f.close();}
