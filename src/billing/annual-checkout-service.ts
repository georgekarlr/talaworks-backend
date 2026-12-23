// Private composition. Only an authenticated owner handler can start or
// reopen checkout. Background reconciliation has no checkout creation path.
import type {StorageOrder} from './storage-order.ts';
import {annualCheckoutStart,settleSql} from './annual-payment-flow.ts';
import {createPaymentReconciliation} from './payment-reconciliation.ts';

type Config=Parameters<typeof annualCheckoutStart>[0];
type Query=Parameters<typeof annualCheckoutStart>[1];
type Owner={organizationId:string;principalId:string};
type Claim=Owner & {invoiceId:string;revision:number;version:number;amount:number;
  started:string;checkoutId:string;bound:boolean;createdAt:number};
type Inbox={prepare:(sql:string)=>{bind:(paymentId:string)=>{all:()=>Promise<{success:boolean;results:unknown[]}>}}};
type Command={action:'start';version:number;revision:number;amount:number;lastInvoice?:string|null;storage?:StorageOrder}|
  {action:'check'|'resume';started:string;amount:number};
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const positive=(n:unknown):n is number=>typeof n==='number'&&Number.isSafeInteger(n)&&n>0;
const fail=():never=>{throw Error('ANNUAL_PAYMENT_UNCONFIRMED');};
const claims=`select jsonb_build_object('organizationId',c.org_id,'principalId',c.owner_id,
  'invoiceId',c.invoice_id,'checkoutId',c.checkout_id,'bound',c.bound,
  'revision',c.revision,'version',c.price_version,'amount',c.amount,'started',c.started,
  'createdAt',floor(extract(epoch from c.started))::bigint*1000) as value
  from tw_billing_private.annual_checkout_claims_v1 c
  join tw_identity.organizations o on o.id=c.org_id and o.owner_id=c.owner_id and o.status='active'
  join tw_identity.memberships m on m.org_id=c.org_id and m.principal_id=c.owner_id and m.status='active'
  where c.merchant=$1 and not c.settled and c.checkout_id is not null`;
export const ownerClaimSql=claims+' and c.org_id=$2 and c.owner_id=$3';
export const pageSql=claims+' and c.bound and ($2::uuid is null or c.invoice_id>$2) order by c.invoice_id limit 20';

function readClaim(value:unknown){
  const c=value as Claim;
  if(!c||![c.organizationId,c.principalId,c.invoiceId].every(id=>typeof id==='string'&&uuid.test(id))||
    typeof c.checkoutId!=='string'||!/^cs_[a-zA-Z0-9_-]{1,150}$/.test(c.checkoutId)||
    typeof c.bound!=='boolean'||![c.amount,c.revision,c.version,c.createdAt].every(positive)||
    typeof c.started!=='string'||Math.floor(Date.parse(c.started)/1000)*1000!==c.createdAt)return fail();
  return c;
}

// Look up only the payment ID independently obtained from the authenticated
// read of the saved checkout. Never search by amount, payer email or metadata.
// A hosted and a direct notification can both describe the same payment.
// Pick one signed event for the receipt. The unique payment is the identity.
export class AwaitingNotification extends Error {}
export async function paidEvent(inbox:Inbox,id:string){
  const response=await inbox.prepare("SELECT event_id FROM paymongo_notifications WHERE live=1 AND payment_id=? AND kind='payment.paid' ORDER BY event_id LIMIT 1").bind(id).all();
  if(response.success&&response.results.length===0)throw new AwaitingNotification('WAITING_FOR_PAID_EVENT');
  if(!response.success||response.results.length!==1)return fail();
  const event=(response.results[0] as {event_id:string}).event_id;
  if(typeof event!=='string'||!/^evt_[a-zA-Z0-9_-]{1,150}$/.test(event))return fail();
  return event;
}

export function createAnnualCheckoutService(config:Config,query:Query,inbox:Inbox,http:typeof fetch,clock=Date.now){
  const fixed={...config,paymentMethods:[...config.paymentMethods]};
  const begin=annualCheckoutStart(fixed,query,http);
  const merchant=fixed.merchantReference;
  if(!inbox||typeof inbox.prepare!=='function')return fail();
  async function verify(c:Claim,signal:AbortSignal){
    const reconcile=createPaymentReconciliation(fixed,{
      target:async()=>({...c,merchantReference:merchant,payableMinor:c.amount,currency:'PHP'}),
      settle:async(_,proof)=>{
        if(!c.bound||signal.aborted)return fail();
        const event=await paidEvent(inbox,proof.paymentId);
        if(signal.aborted)return fail();
        // The existing transaction locks the exact claim, checks current
        // ownership and applies the receipt and annual entitlement once.
        const {rows}=await query(settleSql,[c.invoiceId,merchant,proof.paymentId,c.checkoutId,event,
          proof.paidMinor,proof.currency,proof.paidAt]);
        if(rows.length!==1)return fail();
        return rows[0].value;
      }
    },http,clock);
    const result=await reconcile(c.invoiceId,c.principalId,signal);
    return result.status==='fulfilled'?'confirmed' as const:result.next;
  }
  async function execute(owner:Owner,command:Command,signal:AbortSignal){
    const {organizationId,principalId}=owner;
    if(!uuid.test(organizationId)||!uuid.test(principalId)||signal.aborted||!positive(command.amount))return fail();
    if(command.action==='start'){
      if(command.storage)return fail(); // storage requires the signed owner command
      const result=await begin(owner,command,signal);
      return {organizationId,status:'checkout' as const,checkoutUrl:result.checkoutUrl};
    }
    const {rows}=await query(ownerClaimSql,[merchant,organizationId,principalId]);
    if(rows.length!==1)return fail();
    const c=readClaim(rows[0].value);
    if(c.organizationId!==organizationId||c.principalId!==principalId||c.amount!==command.amount||
      Date.parse(c.started)!==Date.parse(command.started))return fail();
    const status=await verify(c,signal);
    if(command.action==='resume'&&(status==='retry'||status==='resume')){
      // Recheck the original frozen package and owner inside the DB before
      // handing out a fresh URL. No second provider POST.
      const result=await begin(owner,c,signal,c.invoiceId);
      return {organizationId,status:'checkout' as const,checkoutUrl:result.checkoutUrl};
    }
    return {organizationId,status};
  }
  // A completed sweep returns null. A later run can resume a partial sweep.
  async function reconcilePage(after:string|null,signal:AbortSignal){
    if(signal.aborted||(after!==null&&!uuid.test(after)))return fail();
    const {rows}=await query(pageSql,[merchant,after]);
    let confirmed=0,unresolved=0;
    for(const row of rows){
      if(signal.aborted)return fail();
      try{
        const status=await verify(readClaim(row.value),signal);
        if(status==='confirmed')confirmed++;
        else if(status==='expired')unresolved++;
      }
      catch{unresolved++;}
    }
    return {checked:rows.length,confirmed,unresolved,next:rows.length===20?readClaim(rows[19].value).invoiceId:null};
  }
  // RPC carries only data. Keep the timeout and cancellation signal local.
  const annualCheckout=(owner:Owner,command:Command)=>execute(owner,command,AbortSignal.timeout(42000));
  return Object.freeze({execute,annualCheckout,reconcilePage});
}
export type AnnualCheckoutService=ReturnType<typeof createAnnualCheckoutService>;
type Execute=AnnualCheckoutService['execute'];
export type OwnerCheckout={storageAvailable?:boolean;execute:(...args:Parameters<Execute>)=>Promise<
  Awaited<ReturnType<Execute>>|{organizationId:string;status:'processing'}>};
