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
      r.activation=row.receipt!=='matched'||row.activation==='review'?'review':
        row.activation==='acknowledged'&&row.delivered?'acknowledged':'pending';
    }
  }catch{/* A failed observation must not prevent access to existing requests. */}
  return board;
}
