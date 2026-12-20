import {reconcileAnnualBatch} from './annual-reconciliation.ts';

export const annualMerchant='talaworks-annual-v1';
export type Target={invoiceId:string;checkoutId:string;payableMinor:number;createdAt:number};
export type Review={status:'waiting'|'retry'|'resume'|'expired'}|{status:'verified';envelope:string;mac:string};
export type Reader={reviewAnnualCheckout:(target:Target)=>Promise<Review>};
type Query=(sql:string,args:unknown[])=>Promise<{rows:{value:Target}[]}>;
type Journal=Parameters<typeof reconcileAnnualBatch>[0];
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const positive=(n:unknown)=>Number.isSafeInteger(n)&&Number(n)>0;
export function checkedTarget(t:Target){
  if(!t||typeof t.invoiceId!=='string'||!uuid.test(t.invoiceId)||typeof t.checkoutId!=='string'||
     !/^cs_[A-Za-z0-9_-]{1,150}$/.test(t.checkoutId)||!positive(t.createdAt)||!positive(t.payableMinor))
    throw Error('INVALID_BILLING_TARGET');
  return {invoiceId:t.invoiceId,checkoutId:t.checkoutId,payableMinor:t.payableMinor,createdAt:t.createdAt};
}
const page=`select jsonb_build_object('invoiceId',invoice_id,'checkoutId',checkout_id,
  'payableMinor',amount,'createdAt',created_ms) as value
  from tw_annual_monitoring.pending_v1 where ($1::uuid is null or invoice_id>$1)
  order by invoice_id limit 20`;

// Query and provider bindings are separate. The gateway receives a single
// validated target, never a database handle or an arbitrary provider URL.
export async function monitorAnnualClaims(db:Journal,query:Query,reader:Reader,signal?:AbortSignal){
  return reconcileAnnualBatch(db,annualMerchant,{
    async reconcilePage(after,abort){
      abort.throwIfAborted();
      const {rows}=await query(page,[after]);
      const targets=rows.map(({value})=>checkedTarget(value));
      if(targets.length>20)throw Error('INVALID_BILLING_PAGE');
      let unresolved=0;
      for(const target of targets){
        abort.throwIfAborted();
        try{
          const review=await reader.reviewAnnualCheckout(target);
          abort.throwIfAborted();
          if(review.status==='verified'){
            await query('insert into tw_annual_monitoring.evidence_v1(envelope,mac) values ($1,$2)',
                        [review.envelope,review.mac]);
          }else if(!['waiting','retry','resume'].includes(review.status)){
            // Expired sessions still hold their original claim. They require
            // review before another checkout can safely be considered.
            unresolved++;
          }
        }catch{unresolved++;}
      }
      return {checked:targets.length,confirmed:0,unresolved,next:targets.length===20?targets[19].invoiceId:null};
    }
  },signal);
}
