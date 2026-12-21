// A hosted paid event can identify a lost checkout. Never infer an order
// from a direct payment, email, metadata, time or amount.
import {createHmac,timingSafeEqual} from 'node:crypto';
import {annualLinkTag} from '../workers/paymongo-webhook.mjs';
import {annualMerchant,checkedTarget,type Target} from './annual-monitor.ts';
import {readCheckoutEvidence,readArchivedConflict} from './payment-reconciliation.ts';
import {signAnnualProof} from './annual-evidence.ts';
import {reconcileAnnualBatch} from './annual-reconciliation.ts';

type Journal=Parameters<typeof reconcileAnnualBatch>[0];
type Statement=ReturnType<ReturnType<Journal['prepare']>['bind']>;
type Inbox={prepare:(sql:string)=>{bind:(...args:(string|number|null)[])=>Statement&{
 all:()=>Promise<{success:boolean;results:unknown[]}>;
}}};
type Link={checkout:string;payment:string;event:string;tag:string};
type Bindings={PAYMONGO_SECRET_KEY:string;PAYMONGO_WEBHOOK_SECRET:string;
 TALAWORKS_ANNUAL_PROOF_KEY:string;PAYMONGO_NOTIFICATIONS:Inbox};
type Query=(sql:string,args:unknown[])=>Promise<{rows:{value:unknown}[]}>;
const fail=():never=>{throw Error('ANNUAL_NOTIFICATION_UNCONFIRMED');};
const invoicePattern=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const tagPattern=/^[a-f0-9]{64}$/;
const live="live=1 AND kind='payment.paid' AND annual_invoice IS NOT NULL";

async function uniqueLink(inbox:Inbox,invoice:string){
 if(typeof invoice!=='string'||!invoicePattern.test(invoice))return fail();
 // Include previously matched rows. A later contradictory delivery cannot
 // replace the first association, even after it leaves the work queue.
 const result=await inbox.prepare(`SELECT annual_checkout AS checkout,payment_id AS payment,
  min(event_id) AS event,annual_match AS tag FROM paymongo_notifications
  WHERE ${live} AND annual_invoice=? GROUP BY annual_checkout,payment_id,annual_match LIMIT 2`).bind(invoice).all();
 if(!result.success||result.results.length!==1)return fail();
 const link=result.results[0] as Link;
 if(!link||typeof link.checkout!=='string'||!/^cs_[A-Za-z0-9_-]{1,150}$/.test(link.checkout)||
    typeof link.payment!=='string'||!/^pay_[A-Za-z0-9_-]{1,128}$/.test(link.payment)||
    typeof link.event!=='string'||!/^evt_[A-Za-z0-9_-]{1,128}$/.test(link.event)||
    typeof link.tag!=='string'||!tagPattern.test(link.tag))return fail();
 return link;
}

// Only the provider reader has the keys. It independently selects the
// delivery, checks the provider's payment, then signs a separate permission
// to recover this binding. An ordinary paid proof has no such authority.
export async function reviewAnnualNotification(env:Bindings,input:Target&{archived:boolean},http=fetch,clock=Date.now){
 const target=checkedTarget(input);
 const key=env.TALAWORKS_ANNUAL_PROOF_KEY;
 if(typeof key!=='string'||!tagPattern.test(key))return fail();
 const link=await uniqueLink(env.PAYMONGO_NOTIFICATIONS,target.invoiceId);
 if(link.checkout!==target.checkoutId)return fail();
 const expected={...target,merchantReference:annualMerchant,currency:'PHP' as const};
 const signal=AbortSignal.timeout(15000);
 const paid=input.archived===true
  ?await readArchivedConflict(expected,env.PAYMONGO_SECRET_KEY,http,signal,clock)
  :await readCheckoutEvidence(expected,env.PAYMONGO_SECRET_KEY,http,signal,clock,'qrph');
 if(typeof paid==='string'||paid.paymentId!==link.payment)return fail();
 const tag=await annualLinkTag(env.PAYMONGO_WEBHOOK_SECRET,paid.invoiceId,paid.checkoutId,
  paid.paymentId,paid.paidMinor,Date.parse(paid.paidAt)/1000);
 if(!timingSafeEqual(Buffer.from(link.tag,'hex'),Buffer.from(tag,'hex')))return fail();
 const latest=await uniqueLink(env.PAYMONGO_NOTIFICATIONS,target.invoiceId);
 if(latest.tag!==link.tag||latest.payment!==link.payment||latest.checkout!==link.checkout)return fail();
 const proof=signAnnualProof(paid,link.event,key,clock);
 const authorization=createHmac('sha256',Buffer.from(key,'hex')).update('tw-recovery-v1:'+proof.envelope).digest('hex');
 return {...proof,authorization};
}

type Reader={reviewAnnualNotification:(target:Target&{archived:boolean})=>ReturnType<typeof reviewAnnualNotification>};
async function reconcileOne(inbox:Inbox,query:Query,reader:Reader,invoice:string,signal:AbortSignal){
 const link=await uniqueLink(inbox,invoice);
 const result=await query('select tw_annual_monitoring.notification_target_v1($1,$2,$3) as value',
  [invoice,link.checkout,link.payment]);
 const row=result.rows[0]?.value as Target&{state:string};
 if(!row||result.rows.length!==1)return fail();
 if(row.state==='settled'||row.state==='retained'){
  const saved=await inbox.prepare(`UPDATE paymongo_notifications SET annual_done=1
   WHERE ${live} AND annual_invoice=? AND annual_checkout=? AND payment_id=? AND annual_match=?`)
    .bind(invoice,link.checkout,link.payment,link.tag).run();
  if(!saved.success)return fail();
  return;
 }
 if(row.state==='bound')return; // already covered by the regular monitor
 if(!['missing','archived'].includes(row.state)||row.invoiceId!==invoice||row.checkoutId!==link.checkout)return fail();
 signal.throwIfAborted();
 const proof=await reader.reviewAnnualNotification({...checkedTarget(row),archived:row.state==='archived'});
 signal.throwIfAborted();
 const queued=await query('select tw_annual_monitoring.queue_recovery_v1($1,$2,$3) as value',
   [proof.envelope,proof.mac,proof.authorization]);
 if(queued.rows.length!==1||queued.rows[0]?.value!==invoice)return fail();
 // Leave the link pending until the database confirms a receipt or review.
}

export async function recoverAnnualNotifications(inbox:Inbox,query:Query,reader:Reader,signal?:AbortSignal){
 return reconcileAnnualBatch(inbox,annualMerchant+':hosted-recovery',{
  async reconcilePage(after,abort){
   const result=await inbox.prepare(`SELECT DISTINCT annual_invoice AS invoice FROM paymongo_notifications
    WHERE ${live} AND annual_done=0 AND annual_invoice>? ORDER BY annual_invoice LIMIT 8`).bind(after??'').all();
   if(!result.success||result.results.length>8)return fail();
   const ids=result.results.map(row=>(row as {invoice:string}).invoice);
   let unresolved=0;
   for(const invoice of ids){
    abort.throwIfAborted();
    try{await reconcileOne(inbox,query,reader,invoice,abort);}catch{unresolved++;}
   }
   return {checked:ids.length,unresolved,confirmed:0,next:ids.length===8?ids[7]:null};
  }
 },signal);
}
