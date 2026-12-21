// Pure server-side authentication and projection of provider webhook data.
// No merchant access, checkout creation, webhook registration or network I/O.
// Never grant capacity from this object without a durable checkout match.
// PayMongo signature format: https://docs.paymongo.com/docs/developer-tools-webhook-setup-management
// Event schema: https://docs.paymongo.com/docs/developer-tools-webhooks-events
import {createHmac,timingSafeEqual} from 'node:crypto';
const fail=():never=>{throw Error('PAYMENT_EVIDENCE_UNCONFIRMED');};
// Keep the projection contract identical to the closed v4 settlement RPC.
// Prefix characters do not count towards the 1–150 character suffix.
const id=(v:unknown,prefix:'evt_'|'cs_'|'pay_'):v is string=>{
 if(typeof v!=='string'||!v.startsWith(prefix))return false;
 const suffix=v.slice(prefix.length);
 return suffix.length>=1&&suffix.length<=150&&!/[^A-Za-z0-9_-]/.test(suffix);
};
const int=(v:unknown,min:number,max=Number.MAX_SAFE_INTEGER):v is number=>typeof v==='number'&&Number.isSafeInteger(v)&&v>=min&&v<=max;
function obj(v:unknown):Record<string,unknown>{
 if(!v||typeof v!=='object'||Array.isArray(v))return fail();
 return v as Record<string,unknown>;
}
export type ApprovedCheckout=Readonly<{
 invoiceId:string;merchantReference:string;checkoutId:string;payableMinor:number;currency:'PHP';createdAt:number;
}>;
export type ConfirmedCheckoutPayment=Readonly<{
 invoiceId:string;merchantReference:string;checkoutId:string;paymentId:string;eventId:string;paidMinor:number;currency:'PHP';paidAt:string;
}>;
export function createPaymongoEventAuthenticator(config:Readonly<{webhookSecret:string;merchantReference:string;live:boolean;requireExplicitRefundDisputeEvidence?:boolean}>,clock=Date.now){
 if(typeof config.webhookSecret!=='string'||!/^[!-~]{16,4096}$/.test(config.webhookSecret)||
 typeof config.merchantReference!=='string'||!/^[A-Za-z0-9._:-]{1,160}$/.test(config.merchantReference)||typeof config.live!=='boolean')return fail();
 const secret=config.webhookSecret,merchant=config.merchantReference,live=config.live,strict=config.requireExplicitRefundDisputeEvidence===true;
 // The endpoint secret must belong exclusively to this configured merchant
 // and environment. Never infer merchant identity from browser input.
 return function authenticate(raw:Uint8Array,header:string):ConfirmedCheckoutPayment{
  if(!(raw instanceof Uint8Array)||raw.byteLength<2||raw.byteLength>262144||typeof header!=='string'||header.length>256)return fail();
  const fields=new Map<string,string>();
  for(const segment of header.split(',')){
   const m=/^(t|te|li)=([a-f0-9]*)$/.exec(segment.trim());
   if(!m||fields.has(m[1]))return fail();fields.set(m[1],m[2]);
  }
  const t=fields.get('t'),signature=fields.get(live?'li':'te'),other=fields.get(live?'te':'li');
  if(fields.size!==3||!t||!/^[1-9][0-9]{0,11}$/.test(t)||!signature||!/^[a-f0-9]{64}$/.test(signature)||other!==''&&!(other&&/^[a-f0-9]{64}$/.test(other)))return fail();
  const now=clock();
  if(!int(now,1)||Math.abs(now-Number(t)*1000)>300000)return fail();
  const mac=createHmac('sha256',secret).update(t+'.','ascii').update(raw).digest();
  if(!timingSafeEqual(mac,Buffer.from(signature,'hex')))return fail();
  const root=obj(JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(raw))),event=obj(root.data),attrs=obj(event.attributes);
  // Accept only the documented event-ID-bearing envelope. Alternate provider
  // versions without an event ID require reconciliation, never guessing.
  if(event.type!=='event'||!id(event.id,'evt_')||attrs.type!=='checkout_session.payment.paid'||attrs.livemode!==live)return fail();
  const session=obj(attrs.data),checkout=obj(session.attributes);
  const reference=checkout.reference_number;
  if(typeof reference!=='string'||!/^tw-[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(reference))return fail();
  if(session.type!=='checkout_session'||!id(session.id,'cs_')||
   checkout.livemode!==undefined&&checkout.livemode!==live||!Array.isArray(checkout.payments)||checkout.payments.length<1||checkout.payments.length>100)return fail();
  const payments=checkout.payments.map(p=>obj(p));
  if(strict){
   // A single paid row is insufficient when the same notice contains a
   // duplicate identity, a pending attempt or contradictory session state.
   if(checkout.status!==undefined&&checkout.status!=='active'||
    checkout.pass_on_fees!==undefined&&checkout.pass_on_fees!==false)return fail();
   const seen=new Set<string>();
   for(const entry of payments){
    const attrs=obj(entry.attributes);
    if(!id(entry.id,'pay_')||seen.has(entry.id)||entry.type!=='payment'||
     attrs.livemode!==undefined&&attrs.livemode!==live||
     attrs.status!=='failed'&&attrs.status!=='paid')return fail();
    seen.add(entry.id);
   }
  }
  const paid=payments.filter(p=>obj(p.attributes).status==='paid');
  if(paid.length!==1)return fail();
  const payment=paid[0],p=obj(payment.attributes);
  if(strict){
   if((p.refunded!==undefined&&p.refunded!==false)||p.disputed!==false||
    !Array.isArray(p.refunds)||p.refunds.length!==0)return fail();
   // Some deliveries omit line items. When present they must agree with
   // the single annual charge, independently of the later readback.
   if(checkout.line_items!==undefined){
    if(!Array.isArray(checkout.line_items)||checkout.line_items.length!==1)return fail();
    const line=obj(checkout.line_items[0]);
    if(line.amount!==p.amount||line.currency!==p.currency||line.quantity!==1)return fail();
   }
  }
  if(!id(payment.id,'pay_')||payment.type!==undefined&&payment.type!=='payment'||!int(p.amount,1)||p.currency!=='PHP'||
   p.livemode!==undefined&&p.livemode!==live||p.refunded===true||p.disputed===true||p.refunds!==undefined&&(!Array.isArray(p.refunds)||p.refunds.length!==0)||
   !int(p.paid_at,1)||p.paid_at*1000>now)return fail();
  return Object.freeze({invoiceId:reference.slice(3),merchantReference:merchant,checkoutId:session.id,
   paymentId:payment.id,eventId:event.id,paidMinor:p.amount,currency:'PHP',paidAt:new Date(p.paid_at*1000).toISOString()});
 };
}
export function createPaymongoPaidEventVerifier(config:Parameters<typeof createPaymongoEventAuthenticator>[0],clock=Date.now){
 const authenticate=createPaymongoEventAuthenticator(config,clock);
 return (raw:Uint8Array,header:string,expected:ApprovedCheckout):ConfirmedCheckoutPayment=>{
  const evidence=authenticate(raw,header);
  if(!expected||evidence.invoiceId!==expected.invoiceId||evidence.merchantReference!==expected.merchantReference||evidence.checkoutId!==expected.checkoutId||evidence.paidMinor!==expected.payableMinor||evidence.currency!==expected.currency||!int(expected.createdAt,1)||Date.parse(evidence.paidAt)<expected.createdAt)return fail();
  return evidence;
 };
}
// The injected settlement port must be server-owned and transactional. The
// SQL administrative boundary is deliberately not directly callable from a
// webhook or browser; an authenticated transport must be wired separately.
export function createVerifiedCheckoutFulfillment(verify:ReturnType<typeof createPaymongoPaidEventVerifier>,post:(payment:ConfirmedCheckoutPayment)=>Promise<string>){
 if(typeof verify!=='function'||typeof post!=='function')return fail();
 return async(raw:Uint8Array,signature:string,expected:ApprovedCheckout)=>{
  const evidence=verify(raw,signature,expected);
  const receipt=await post(evidence);
  if(receipt!==evidence.invoiceId)return fail();
  return Object.freeze({invoiceId:receipt,status:'fulfilled' as const});
 };
}
