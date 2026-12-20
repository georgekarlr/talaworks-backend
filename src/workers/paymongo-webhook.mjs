// Notification intake only. A signed merchant-wide payment is insufficient
// evidence of a TalaWorks invoice. Never settle a claim from this endpoint.
export const paymongoPath='/api/v1/webhooks/paymongo';
const encoder=new TextEncoder();
const maximumBytes=256*1024;
const statuses=new Map([['payment.paid','paid'],['payment.failed','failed']]);
function answer(status){
  const headers={'cache-control':'no-store','x-content-type-options':'nosniff'};
  if(status===405)headers.allow='POST';
  return new Response(null,{status,headers});
}

async function boundedBody(request){
  if(!request.body||Number(request.headers.get('content-length'))>maximumBytes)return null;
  const reader=request.body.getReader(),chunks=[];
  let size=0;
  for(;;){
    const {done,value}=await reader.read();
    if(done)break;
    size+=value.byteLength;
    if(size>maximumBytes){void reader.cancel().catch(()=>{});return null;}
    chunks.push(value);
  }
  const bytes=new Uint8Array(size);
  let offset=0;
  for(const chunk of chunks){bytes.set(chunk,offset);offset+=chunk.byteLength;}
  return bytes;
}

function parseSignature(header){
  if(!header||header.length>256)return null;
  const parts=new Map();
  for(const part of header.split(',')){
    const match=/^(t|te|li)=([a-fA-F0-9]*)$/.exec(part.trim());
    if(!match||parts.has(match[1]))return null;
    parts.set(match[1],match[2]);
  }
  const t=parts.get('t'),te=parts.get('te'),li=parts.get('li');
  if(!/^\d{10}$/.test(t)||Math.abs(Date.now()/1000-Number(t))>300)return null;
  if(!!te===!!li||(te||li).length!==64)return null;
  return {t,live:!!li,mac:Uint8Array.from((li||te).match(/../g),hex=>parseInt(hex,16))};
}

async function signed(secret,signature,body){
  const key=await crypto.subtle.importKey('raw',encoder.encode(secret),{name:'HMAC',hash:'SHA-256'},false,['verify']);
  const prefix=encoder.encode(signature.t+'.');
  const bytes=new Uint8Array(prefix.length+body.length);
  bytes.set(prefix);bytes.set(body,prefix.length);
  return crypto.subtle.verify('HMAC',key,signature.mac,bytes);
}

function paymentMatches(payment,live,status){
  return payment?.type==='payment'&&typeof payment.id==='string'&&/^pay_[a-zA-Z0-9_-]{1,128}$/.test(payment.id)&&
    payment.attributes?.status===status&&(payment.attributes.livemode===undefined||payment.attributes.livemode===live);
}

const unrelated=Symbol('unrelated checkout');
function hostedPayment(session,live){
  const a=session?.attributes;
  if(session?.type!=='checkout_session'||typeof session.id!=='string'||!/^cs_[A-Za-z0-9_-]{1,150}$/.test(session.id)||
     !a||typeof a!=='object'||Array.isArray(a)||(a.livemode!==undefined&&a.livemode!==live))return null;
  // The merchant also runs other applications. A valid signature does not
  // make another product's checkout ours. Avoid repeated provider deliveries
  // without reading its payment list, persisting any fields or granting access.
  const ref=a.reference_number;
  if(ref==null||typeof ref==='string'&&!ref.startsWith('tw-'))return unrelated;
  if(typeof ref!=='string'||!/^tw-[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(ref)||
     !Array.isArray(a.payments)||a.payments.length>100)return null;
  const seen=new Set();
  let paid=null;
  for(const p of a.payments){
    if(!paymentMatches(p,live,'failed')){
      if(paid||!paymentMatches(p,live,'paid')||p.attributes.currency!=='PHP'||
         !Number.isSafeInteger(p.attributes.amount)||p.attributes.amount<1)return null;
      paid=p;
    }
    if(seen.has(p.id))return null;
    seen.add(p.id);
  }
  return paid;
}

// The inbox stores only identifiers and a keyed comparison value. Never
// retain a payment amount, payment instrument, contact or raw event here.
export async function annualLinkTag(secret,invoice,checkout,payment,amount,paidAt){
  if(typeof secret!=='string'||!secret.trim())throw Error('MISSING_NOTIFICATION_KEY');
  const key=await crypto.subtle.importKey('raw',encoder.encode(secret),{name:'HMAC',hash:'SHA-256'},false,['sign']);
  const message=JSON.stringify(['tw-hosted-qrph-v1',invoice,checkout,payment,amount,paidAt]);
  const tag=await crypto.subtle.sign('HMAC',key,encoder.encode(message));
  return Array.from(new Uint8Array(tag),b=>b.toString(16).padStart(2,'0')).join('');
}

function eligible(a,p){
  const methods=a.payment_method_types;
  if(methods!==undefined&&(!Array.isArray(methods)||methods.length!==1||methods[0]!=='qrph'))return false;
  if(a.line_items!==undefined){
    if(!Array.isArray(a.line_items)||a.line_items.length!==1)return false;
    const [line]=a.line_items;
    if(line?.amount!==p.amount||line.currency!=='PHP'||line.quantity!==1)return false;
  }
  return a.livemode===true&&p.livemode===true&&(a.status===undefined||a.status==='active')&&
    (a.pass_on_fees===undefined||a.pass_on_fees===false)&&p.source?.type==='qrph'&&
    Number.isSafeInteger(p.paid_at)&&p.paid_at>0&&p.disputed===false&&
    (p.refunded===undefined||p.refunded===false)&&Array.isArray(p.refunds)&&p.refunds.length===0;
}

async function project(bytes,live,secret){
  const event=JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(bytes))?.data;
  const attrs=event?.attributes;
  if(event?.type!=='event'||typeof event.id!=='string'||!/^evt_[a-zA-Z0-9_-]{1,128}$/.test(event.id)||
     attrs?.livemode!==live||!Number.isSafeInteger(attrs.created_at)||attrs.created_at<=0)return null;
  // Both success event types describe a payment. Store only the normalized
  // outcome and provider IDs. Settlement still requires an independent read.
  const hosted=attrs.type==='checkout_session.payment.paid';
  const kind=hosted?'payment.paid':attrs.type;
  const payment=hosted?hostedPayment(attrs.data,live):attrs.data;
  if(payment===unrelated)return unrelated;
  if(!statuses.has(kind)||!paymentMatches(payment,live,statuses.get(kind)))return null;
  const values=[Number(live),event.id,payment.id,kind,attrs.created_at];
  if(!hosted||!live)return [...values,null,null,null];
  const session=attrs.data,a=session.attributes,p=payment.attributes;
  const invoice=a.reference_number.slice(3);
  const tag=eligible(a,p)?await annualLinkTag(secret,invoice,session.id,payment.id,p.amount,p.paid_at):null;
  return [...values,invoice,session.id,tag];
}

async function record(db,values){
  // Batch atomically checks both first deliveries and retries. Conflicting
  // reuse of an event ID cannot overwrite or acknowledge the original.
  const [insert,check]=await db.batch([
    db.prepare('INSERT INTO paymongo_notifications (live,event_id,payment_id,kind,created_at,annual_invoice,annual_checkout,annual_match,annual_version) VALUES (?,?,?,?,?,?,?,?,1) ON CONFLICT(live,event_id) DO NOTHING').bind(...values),
    db.prepare('SELECT 1 AS matched FROM paymongo_notifications WHERE live=? AND event_id=? AND payment_id=? AND kind=? AND created_at=? AND (annual_version=0 OR (annual_invoice IS ? AND annual_checkout IS ? AND annual_match IS ?))').bind(...values)
  ]);
  if(!insert.success||!check.success)return 503;
  return check.results[0]?.matched===1?204:409;
}

export async function receivePaymongo(request,env){
  const url=new URL(request.url);
  if(url.origin!=='https://talaworks-api.ceintelly.com'||url.pathname!==paymongoPath||url.search)return answer(404);
  if(request.method!=='POST')return answer(405);
  if(env?.TALAWORKS_WORKER_API_REVIEWED!=='true'||env.TALAWORKS_WORKER_PUBLIC_API_REVIEWED!=='true'||
     !env.PAYMONGO_NOTIFICATIONS||typeof env.PAYMONGO_WEBHOOK_SECRET!=='string'||!env.PAYMONGO_WEBHOOK_SECRET.trim())return answer(503);
  if(request.headers.has('content-encoding')||request.headers.has('expect')||
     request.headers.get('content-type')?.split(';')[0].trim().toLowerCase()!=='application/json')return answer(415);
  const signature=parseSignature(request.headers.get('paymongo-signature'));
  if(!signature)return answer(401);
  try{
    const bytes=await boundedBody(request);
    if(!bytes)return answer(413);
    if(!await signed(env.PAYMONGO_WEBHOOK_SECRET,signature,bytes))return answer(401);
    let values;
    try{values=await project(bytes,signature.live,env.PAYMONGO_WEBHOOK_SECRET);}catch{return answer(400);}
    if(values===unrelated)return answer(204);
    if(!values)return answer(422);
    return answer(await record(env.PAYMONGO_NOTIFICATIONS,values));
  }catch{return answer(503);}
}
