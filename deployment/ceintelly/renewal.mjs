import {checkoutLink,observeTermOrder} from './checkout-status.mjs';
import {termRpc} from './activation.mjs';
import {profileFor} from './profile.mjs';

const products=new Set(['TW_ANNUAL','TW_STORAGE','TW_DATABASE','TW_STAFF']);
export async function renewal(env,org,scope,input,current,hash){
  const {action,sku,years,target}=input;
  const owner={organization_id:org.organizationId,account_id:org.ownerPrincipalId};
  const rpc=(op,plan)=>termRpc(env,{...owner,action:op,plan});
  if(action==='terms'){
    const data=await rpc('list');
    const plan=current&&JSON.parse(current.package);
    const observation=input.orderId&&current?.id!==input.orderId
      ?await observeTermOrder(env,org,input.orderId,data.history):undefined;
    return {...data,...(observation?{observation}:{}),pending:current?{state:current.state,id:current.id,amount:current.amount,
      sku:plan?.sku,years:plan?.years,count:plan?.lines?.length,resumable:[2,3].includes(plan?.version)&&current.state==='ready'&&current.expires>Date.now()/1000}:null};
  }
  if(current&&action!=='resumeTerm')return {state:'conflict'};
  if(action==='resumeTerm'||action==='buyTerm'){
    const saved=await profileFor(env,org,'read');
    if(!saved?.profile||saved.profile.revision!==input.billingRevision)return {state:'conflict'};
    const billing={...saved.profile,organization:(org.displayName||'').slice(0,150)};
    if(action==='resumeTerm'){
      if(!current||current.id!==input.orderId||current.state!=='ready'||current.expires<=Date.now()/1000)return {state:'conflict'};
      const link=await env.ORDERS.resumeTerm(current.ref,{...owner,idempotency_key:current.ref},billing);
      return {...checkoutLink(current,link),retained:link.retained};
    }
    return quoteOrOpen(billing);
  }
  return quoteOrOpen(null);

  async function quoteOrOpen(billing){
    if(!products.has(sku)||!Number.isSafeInteger(years)||years<1||
       (target!==null&&(typeof target!=='string'||!target||target.length>200)))return {state:'conflict'};
    const price=await env.ORDERS.termPrice(sku,years);
    const plan={...price,action:target?'extend':'new',targets:target?[target]:[]};
    const span=await rpc('preview',plan);
    const stored=billing??(await profileFor(env,org,'read')).profile;
    const buyer=stored?.kind?{...stored,organization:(org.displayName||'').slice(0,150)}:null;
    const tax=buyer?await env.ORDERS.buyerQuote(owner,buyer,price.totalMinor):null;
    const key=await hash([scope,owner.account_id,sku,years,target,price.revision,price.totalMinor,span.through,input.attempt,tax]);
    if(!billing)return {state:'available',key,price,span,tax};
    if(!tax||input.key!==key||!/^[0-9a-f-]{36}$/.test(input.attempt))return {state:'conflict'};
    const order=await env.ORDERS.openTerm(key,scope,{...owner,idempotency_key:key},plan,{...billing,quote:tax});
    return {state:order.state,id:order.id,ticket:order.ticket,retained:order.retained};
  }
}
