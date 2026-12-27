import {lifecycleRpc} from './activation.mjs';

async function observe(env,scope,actor,op,choice={}){
 const service=await env.ORDERS.lifecycle(scope);
 if(service?.policy?.app!=='talaworks')throw Error('Protection unavailable');
 const {item,resource,keep}=choice;
 return lifecycleRpc(env,{scope,actor,op,service,item,resource,keep});
}

export async function lifecycle(env,api,input){
 const {principal,session}=await api('/auth/session');
 const actor=principal?.principalId;
 if(!actor||principal.accountState!=='active'||session?.principalId!==actor||input.expected!==actor||
   !['read','keep'].includes(input.op))throw Error('Refresh access');
 return observe(env,input.org,actor,input.op,input);
}

// Never take the internal scan switch or a policy revision from a browser.
export async function scanLifecycle(env){
 const scopes=await lifecycleRpc(env,{op:'next'});
 for(const id of scopes){
  try{await observe(env,id,null,'scan')}
  catch{console.warn('Subscription review deferred')}
 }
}
