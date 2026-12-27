export async function ownerOrders(env,scope,actor,result){
 if(result.role!=='owner')return result;
 try{
  const {orders}=await env.ORDERS.operations({op:'orders',actor,scope});
  return {...result,orders};
 }catch{return {...result,orders:null}}
}

export async function activationRetry(env,o,phase){
 try{await env.ORDERS.operations({op:'retry',order:o.id,payment:o.payment,phase})}
 catch{console.warn('Activation observation deferred')}
}

export async function noticeSummary(env,read){
 try{await env.ORDERS.operations({op:'notices',counts:await read(env)})}
 catch{console.warn('Notice summary deferred')}
}
