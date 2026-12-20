import {test} from 'node:test';
import assert from 'node:assert/strict';
import {DatabaseSync} from 'node:sqlite';
import {readFileSync} from 'node:fs';
import {randomUUID} from 'node:crypto';
import {reconcileAnnualBatch} from '../src/billing/annual-reconciliation.ts';
import {annualStore,privateAnnualQuery} from '../src/billing/annual-store.ts';
import {scheduledReconciliation,privateCheckout} from '../src/workers/private-annual-runtime.ts';

function journal(){
  const db=new DatabaseSync(':memory:');
  db.exec(readFileSync(new URL('../docs/sql/annual-reconciliation.d1.sql',import.meta.url),'utf8'));
  const port={prepare:(s:string)=>({bind:(...a:(number|string|null)[])=>({
    first:async()=>db.prepare(s).get(...a) as {after_invoice:string|null}??null,
    run:async()=>({success:true,meta:{changes:Number(db.prepare(s).run(...a).changes)}})
  })})};
  return {port,db};
}
const page={checked:1,confirmed:0,unresolved:0,next:null};
test('overlapping ticks skip the leased page and subsequently wrap to the first page',async()=>{
  const {db,port}=journal(),next=randomUUID();
  const call=()=>reconcileAnnualBatch(port,'one',{reconcilePage:async cursor=>{
    assert.equal(cursor,null);
    assert.deepEqual(await reconcileAnnualBatch(port,'one',{reconcilePage:async()=>assert.fail()}),{state:'busy'});
    return {...page,checked:20,next};
  }});
  assert.equal((await call()).state,'complete');
  await reconcileAnnualBatch(port,'one',{reconcilePage:async cursor=>{assert.equal(cursor,next);return page;}});
  await call();db.close();
});
test('errors and aborts preserve the cursor without holding the lease',async()=>{
  const {db,port}=journal(),next=randomUUID();
  await reconcileAnnualBatch(port,'one',{reconcilePage:async()=>({...page,next})});
  await assert.rejects(reconcileAnnualBatch(port,'one',{reconcilePage:async()=>{throw Error('offline');}}));
  const c=new AbortController();
  await assert.rejects(reconcileAnnualBatch(port,'one',{reconcilePage:async()=>{c.abort();return page;}},c.signal));
  await reconcileAnnualBatch(port,'one',{reconcilePage:async cursor=>{assert.equal(cursor,next);return page;}});
  db.close();
});
test('expired worker cannot overwrite or release another worker’s lease',async()=>{
  const {db,port}=journal();
  await assert.rejects(reconcileAnnualBatch(port,'one',{reconcilePage:async()=>{
    db.exec("UPDATE annual_reconciliation_runs SET lease='replacement'");
    return page;
  }}));
  assert.equal(db.prepare('SELECT lease FROM annual_reconciliation_runs').get()?.lease,'replacement');
  db.close();
});
test('checkout and reconciliation default closed with no provider calls',async()=>{
  const offline=async()=>assert.fail();
  const owner={organizationId:randomUUID(),principalId:randomUUID()};
  const command={action:'start' as const,revision:1,version:1,amount:100};
  assert.equal((await scheduledReconciliation({},offline)).state,'disabled');
  const gate={TALAWORKS_RECONCILIATION_REVIEWED:'true'};
  await assert.rejects(scheduledReconciliation(gate,offline));
  await assert.rejects(privateCheckout(gate,owner,command,offline));
  await assert.rejects(privateCheckout({...gate,TALAWORKS_ANNUAL_CHECKOUT_REVIEWED:'true'},owner,command,offline));
});
test('store accepts only fixed billing operations scoped to this merchant',async()=>{
  const store=annualStore('own',async()=>assert.fail());
  await assert.rejects(store.annualOperation('page',['other',null]));
  await assert.rejects(store.annualOperation('page',['own',null,'extra']));
  await assert.rejects(store.annualOperation('step',['other',null,null,1,1,null,'own',null,null]));
  await assert.rejects(privateAnnualQuery(store)('select 1',[]));
});
