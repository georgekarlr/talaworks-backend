// Return only the browser handoff and the public order identifier.
// On resume, the identity-checked order supplies the ID, never the caller.
export function checkoutLink(order,link=order){
  if(order?.state!=='ready'||!order.id||!link?.ticket||!(order.expires>Date.now()/1000))
    throw Error('Check existing order');
  return {id:order.id,ticket:link.ticket};
}

// The team RPC already filters requests by the authenticated contact.
// Project only an activation state for those paid requests. Never copy
// the owner's order list, billing fields or items into the team response.
export async function withActivation(env,org,owner,board){
  const paid=board.requests.filter(r=>r.status==='paid'&&r.order_id);
  if(!paid.length)return board;
  try{
    const {orders}=await env.ORDERS.operations({op:'orders',scope:org,actor:owner});
    for(const r of paid){
      const row=orders.find(o=>o.id===r.order_id&&o.state==='paid'&&o.amount===r.amount);
      if(!row)continue;
      r.activation=paidActivation(row);
    }
  }catch{/* A failed observation must not prevent access to existing requests. */}
  return board;
}

// A sale, a single applied cart line and a fully acknowledged activation are
// different events. A date in local history alone cannot confirm a mixed cart.
function paidActivation(row){
  if(row.receipt!=='matched'||row.activation==='review')return 'review';
  return row.activation==='acknowledged'&&Number.isSafeInteger(row.delivered)&&row.delivered>0?'acknowledged':'pending';
}

// Both IDs used in the merchant lookup come from the authenticated organization.
// The optional order ID only selects an observation inside that owner's list.
export async function observeTermOrder(env,organization,id,history){
  const result=state=>({id,state});
  try{
    const {orders}=await env.ORDERS.operations({op:'orders',
      scope:organization.organizationId,actor:organization.ownerPrincipalId});
    const matches=orders.filter(o=>o.id===id);
    if(matches.length!==1)return result('unverified');
    const [order]=matches;
    const recorded=history.some(r=>r.order_ref===id);
    if(order.state==='cancelled'){
      return result(recorded||order.paid_at!=null||order.delivered!=null||order.activation||order.receipt?'review':'cancelled');
    }
    if(order.state==='review')return result('review');
    if(order.state!=='paid')return result('unverified');
    const state=paidActivation(order);
    if(state==='acknowledged'&&!recorded)return result('unverified');
    return result(state);
  }catch{
    // Optional observation must not hide the owner's existing coverage.
    return result('unverified');
  }
}
