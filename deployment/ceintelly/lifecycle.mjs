import {profileFor} from './profile.mjs';
import {ownerOrders,noticeSummary} from './operations.mjs';
import {readSummary} from './activation.mjs';
import {settings,dispatch} from './notice-delivery.mjs';
import {lifecycleRpc,noticeRpc} from './activation.mjs';

async function observe(env,scope,actor,op,choice={}){
 const service=await env.ORDERS.lifecycle(scope);
 if(service?.policy?.app!=='talaworks')throw Error('Protection unavailable');
 const {item,resource,keep}=choice;
 const result=await lifecycleRpc(env,{scope,actor,op,service,item,resource,keep});
 return op==='scan'?service.policy:ownerOrders(env,scope,actor,result);
}

export async function lifecycle(env,api,input){
 const {principal,session}=await api('/auth/session');
 const actor=principal?.principalId;
 if(!actor||principal.accountState!=='active'||session?.principalId!==actor||input.expected!==actor||
   !['read','keep','delivery','cwt'].includes(input.op))throw Error('Refresh access');
 if(input.op==='cwt'){
  const {organization:o,permissions}=await api('/organizations/'+input.org);
  if(o?.organizationId!==input.org||o.ownerPrincipalId!==actor||o.status!=='active'||permissions?.isActiveOwner!==true)
    throw Error('Active owner required');
  const saved=input.upload?.order===''?(await profileFor(env,o,'read')).profile:null;
  return env.ORDERS.operations({op:'cwt',scope:input.org,actor,upload:input.upload,
   profile:saved?{...saved,organization:(o.displayName||'').slice(0,150)}:null});
 }
 if(input.op==='delivery'){
  const policy=(await env.ORDERS.lifecycle(input.org)).policy;
  return settings(p=>noticeRpc(env,p),env.NOTICE,input.org,actor,policy,input);
 }
 return observe(env,input.org,actor,input.op,input);
}

// Never take the internal scan switch or a policy revision from a browser.
export async function scanLifecycle(env){
 const call=p=>noticeRpc(env,p);
 await dispatch(call,env.NOTICE,scope=>observe(env,scope,null,'scan'));
 await noticeSummary(env,readSummary);
 const scopes=await lifecycleRpc(env,{op:'next'});
 for(const id of scopes){
  try{await observe(env,id,null,'scan')}
  catch{console.warn('Subscription review deferred')}
 }
}
