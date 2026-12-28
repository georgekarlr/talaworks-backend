import {alertSummary} from './billing-alerts.mjs';
import {checkoutLink,withActivation} from './checkout-status.mjs';
import {teamRpc,termRpc} from './activation.mjs';
import {validate,profileFor} from './profile.mjs';

function requireAccess(value){if(!value)throw Object.assign(Error('Refresh billing access'),{status:403})}
const uuid=v=>typeof v==='string'&&/^[a-f0-9-]{36}$/.test(v);
const spendOps=new Set(['submit','approve','reject','issue','resume']);
const contactOps=new Set(['invite','staff','rights','convert','resend','revoke']);

// The same signed-in session is independently checked by the TalaWorks API.
// No actor, policy, raw price, grant list or approval output comes from the caller.
export async function billingTeam(env,api,input,scope,hash){
 const {principal,session}=await api('/auth/session');
 const actor=principal?.principalId;
 requireAccess(uuid(actor)&&actor===session?.principalId&&principal.accountState==='active'&&actor===input.expected);
 const {org,op,request}=input;
 const invoke=async p=>{
  const result=await teamRpc(env,{...p,org,actor});
  if(op==='alerts'&&!result)throw Error('Missing billing summary');
  requireAccess(result&&!result.denied&&!result.conflict);
  return result;
 };
 if(op==='alerts'){
  requireAccess(org==='00000000-0000-0000-0000-000000000000');
  return alertSummary(actor,await invoke({data:{op:'mine'}}));
 }
 if(op==='mine')return invoke({data:{op}});
 const limit=async()=> (await env.ORDERS.teamRecords({org,op:'limit'})).slots;
 if(op==='acceptInbox'||op==='declineInbox'){
  return invoke({cap:await limit(),data:{op,invitation:input.invitation,revision:input.revision}});
 }
 if(op==='accept'){
  requireAccess(typeof input.code==='string'&&/^[a-f0-9-]{72}$/.test(input.code));
  return invoke({cap:await limit(),data:{op,digest:await hash([org,input.code])}});
 }
 const ctx=await invoke({data:{op:'context'}});
 const {owner,version,admin}=ctx;
 const has=k=>Array.isArray(ctx.rights)&&ctx.rights.includes(k);
 const records=(operation,data={})=>env.ORDERS.teamRecords({org,owner,op:operation,...data});
 const states=ctx.refs.length&&(spendOps.has(op)||op==='board')?(await records('states',{refs:ctx.refs})).states:{};
 const call=(data,cap)=>invoke({owner,version,data,cap,states});
 const identity={organization_id:org,account_id:owner};
 if(op==='board'){
   const board=await call({op});
   if(admin||has('contacts'))board.limit=await limit();
   return admin||(has('pricing')&&has('details'))?withActivation(env,org,owner,board):board;
 }
 if(contactOps.has(op)){
  const {email,member,contact,rights,approval,threshold,maximum,monthly}=input;
  const code=op==='invite'||op==='resend'?crypto.randomUUID()+crypto.randomUUID():null;
  await call({op,email,member,contact,version:input.version,rights,approval,threshold,maximum,monthly,
    digest:code?await hash([org,code]):null},await limit());
  return code?{code:org+'.'+code}:{ok:true};
 }
 if(op==='profile'||op==='save'){
  const profile=op==='save'?validate(input.profile):undefined;
  requireAccess(profile!==null&&(op!=='save'||profile?.kind));
  return {enabled:true,...await call({op,profile})};
 }
 if(op==='history'||op==='invoice'){
  requireAccess(has('history'));
  if(op==='history')return records(op,{invoices:has('invoice')});
  requireAccess(has('invoice')&&uuid(input.order)&&(!input.download||has('download')));
  return records(op,{order:input.order});
 }
 if(op==='approve'||op==='reject')return call({op,request,reason:input.reason});
 requireAccess(!admin&&has('pricing')&&has('details'));
 if(op==='read'||op==='add'||op==='remove'){
  if(!has('cart')&&op==='read')return {revision:0,entries:[]};
  requireAccess(has('cart'));
  const {sku,target,years,qty,key,revision}=input;
  if(op==='add')await env.ORDERS.termPrice(sku,years);
  const {days}=await env.ORDERS.cartPrice(identity,null,[]);
  return call({op:'cart',selection:{op,sku,target,years,qty,key,revision,days}});
 }
 const current=await env.ORDERS.status(scope,org,owner);
 if(op==='resume'){
  const {snapshot}=await call({op,request});
  requireAccess(current&&current.ref===snapshot.ref&&current.state==='ready');
  const link=await env.ORDERS.resumeTerm(snapshot.ref,{...identity,idempotency_key:snapshot.ref},snapshot.buyer);
  return checkoutLink(current,link);
 }
 requireAccess(!current);
 if(op==='issue'){
  requireAccess(env.BILLING_PROFILES==='yes'&&await env.ORDERS.enabled());
  const {snapshot}=await call({op:'inspect',request});
  const check=await records('recheck',{price:snapshot.price});
  requireAccess(check.current&&check.days===snapshot.days);
  const latest=await env.ORDERS.buyerQuote(identity,snapshot.buyer,snapshot.price.totalMinor);
  requireAccess(snapshot.tax&&Object.keys(latest).every(k=>latest[k]===snapshot.tax[k]));
  const {snapshot:approved}=await call({op:'reserve',request});
  const {price,ref,until,buyer}=approved;
  const paid=await env.ORDERS.openCart(ref,'annual',{...identity,idempotency_key:ref},scope,
    {...price,validUntil:until,requester:actor,approval:request},{...buyer,quote:approved.tax});
  return checkoutLink(paid);
 }
 requireAccess((op==='quote'||op==='submit')&&uuid(input.attempt));
 const {sku,target,years,attempt,codes,revision}=input;
 const {days}=await env.ORDERS.cartPrice(identity,null,[]);
 const cart=input.instant===true?{revision:0,entries:[{key:attempt,sku,target,years}]}:
   await call({op:'cart',selection:{op:'read',days}});
 requireAccess(revision===cart.revision&&cart.entries.length);
 const price=await env.ORDERS.cartPrice(identity,cart.entries,codes);
 const {spans}=await termRpc(env,{...identity,action:'cartPreview',plan:price.lines});
 const profile=(await profileFor(env,{organizationId:org,ownerPrincipalId:owner},'read')).profile;
 const buyer=profile?.kind?{...profile,organization:ctx.name}:null;
 const now=Math.floor(Date.now()/1000),until=op==='quote'?now+600:input.until;
 const tax=buyer?await env.ORDERS.buyerQuote(identity,buyer,price.totalMinor):null;
 const ref=await hash([scope,owner,actor,version,revision,attempt,until,price,spans.map(s=>s.through),buyer,tax]);
 const permitted=has('qr')&&price.lines.every(l=>has(l.action)&&(l.sku==='TW_ANNUAL'||has('capacity')));
 if(op==='quote')return {lines:price.lines,spans,gross:price.gross,total:price.totalMinor,until,ref,tax,ready:!!buyer&&permitted};
 requireAccess(permitted&&buyer&&ref===input.ref&&until>now);
 return call({op,snapshot:{actor,version,revision,ref,price,spans,until,buyer,tax,days}});
}
