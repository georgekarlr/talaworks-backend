import type {AnnualCheckoutService} from './annual-checkout-service.ts';

type Jobs = Pick<AnnualCheckoutService,'reconcilePage'>;
type Journal = {
  prepare(sql:string):{bind(...args:(string|number|null)[]):{
    first():Promise<{after_invoice:string|null}|null>;
    run():Promise<{success:boolean;meta:{changes:number}}>;
  }};
};
// SQLite evaluates both lease times on the primary, in the same statement.
// After a crash a later invocation resumes at the previous committed cursor.
const claim=`INSERT INTO annual_reconciliation_runs(merchant,lease,leased_until)
  VALUES(?,?,unixepoch()+420)
  ON CONFLICT(merchant) DO UPDATE SET lease=excluded.lease,leased_until=excluded.leased_until
  WHERE leased_until<=unixepoch()
  RETURNING after_invoice`;
const finish=`UPDATE annual_reconciliation_runs
  SET after_invoice=?,lease=NULL,leased_until=0,finished_at=unixepoch(),
      checked=?,confirmed=?,unresolved=?
  WHERE merchant=? AND lease=? AND leased_until>unixepoch()`;
const release=`UPDATE annual_reconciliation_runs SET lease=NULL,leased_until=0
  WHERE merchant=? AND lease=?`;

// Bound each invocation to one page. Overlapping triggers cannot overwrite a
// newer cursor. Pending or temporarily unavailable claims return on the next sweep.
export async function reconcileAnnualBatch(db:Journal,merchant:string,jobs:Jobs,signal=AbortSignal.timeout(360000)){
  signal.throwIfAborted();
  const lease=crypto.randomUUID();
  const run=await db.prepare(claim).bind(merchant,lease).first();
  if(!run)return {state:'busy'} as const;
  try{
    const {checked,confirmed,unresolved,next}=await jobs.reconcilePage(run.after_invoice,signal);
    signal.throwIfAborted();
    const saved=await db.prepare(finish).bind(next,checked,confirmed,unresolved,merchant,lease).run();
    if(!saved.success||saved.meta.changes!==1)throw Error('ANNUAL_LEASE_LOST');
    return {state:'complete',checked,confirmed,unresolved,more:next!==null} as const;
  }catch{
    // The lease still expires automatically on an inbox outage.
    try{await db.prepare(release).bind(merchant,lease).run();}catch{}
    throw Error('ANNUAL_RECONCILIATION_INCOMPLETE');
  }
}
