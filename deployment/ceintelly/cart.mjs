import {checkoutLink} from './checkout-status.mjs';
import {termRpc} from './activation.mjs';
import {profileFor} from './profile.mjs';

export async function organizationCart(env,org,scope,input,current,hash){
  const owner={organization_id:org.organizationId,account_id:org.ownerPrincipalId};
  const rpc=(action,plan)=>termRpc(env,{...owner,action,plan});
  const {op,sku,target,qty,years,key,codes,revision,until,attempt}=input;
  const {days}=await env.ORDERS.cartPrice(owner,null,[]);
  if(['read','remove','add'].includes(op)){
    if(op==='add'){
      const price=await env.ORDERS.termPrice(sku,years);
      if(!price||sku==='TW_ANNUAL'&&target!==null&&target!=='base')throw Error();
    }
    return rpc('cart',{op,sku,target,qty,years,key,revision,days});
  }
  if(current||!['quote','pay'].includes(op)||typeof attempt!=='string'||!/^[a-f0-9-]{36}$/.test(attempt))throw Error();
  const instant=input.instant===true;
  const cart=instant?{entries:[{key:attempt,sku,target,years}],revision:0}:await rpc('cart',{op:'read',days});
  if(revision!==cart.revision||!cart.entries.length)throw Error();
  const price=await env.ORDERS.cartPrice(owner,cart.entries,codes);
  const {spans}=await rpc('cartPreview',price.lines);
  const saved=await profileFor(env,org,'read');
  const profile=saved?.profile,now=Math.floor(Date.now()/1000);
  const validUntil=op==='quote'?now+600:until;
  const buyer=profile?.kind?{...profile,organization:(org.displayName||'').slice(0,150)}:null;
  const tax=buyer?await env.ORDERS.buyerQuote(owner,buyer,price.totalMinor):null;
  const ref=await hash([scope,owner.account_id,revision,attempt,validUntil,price,spans.map(s=>s.through),profile?.revision??0,org.displayName,tax]);
  if(op==='quote')return {lines:price.lines,spans,gross:price.gross,total:price.totalMinor,until:validUntil,ref,tax,ready:!!tax};
  if(!tax||!buyer||!profile||input.ref!==ref||validUntil<=now||profile.revision!==input.billingRevision)throw Error();
  const billing={...buyer,quote:tax};
  const result=await env.ORDERS.openCart(ref,'annual',{...owner,idempotency_key:ref},scope,{...price,validUntil},billing);
  return checkoutLink(result);
}
