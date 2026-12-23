import type {createCompatibilityWorker} from './compatibility-runtime.ts';
import {readUserStorageServingBindings} from './canonical-serving-bindings.ts';
import {createUserStorageServing} from './user-storage-serving.ts';
import {storageRoute} from './storage-routes.ts';
import {denyUnactivatedStorage} from './production-storage-boundary.ts';

// Static deployment-owned release identifier, not a browser flag or a
// provider readiness check. Only set after the full activation prerequisites.
export const USER_STORAGE_RELEASE='user-session-v1';

// Each profile owns one API adapter and one lazy storage runtime. The base
// dispatch is used only for authenticated capability discovery.
export function withUserStorage(bindings:Record<string,unknown>,api:ReturnType<typeof createCompatibilityWorker>){
 const {worker:compatibility,compatibilityBaseDispatch}=api;
 let serving:ReturnType<typeof createUserStorageServing>|undefined;
 let attempted=false;
 function release(){
  if(bindings.TALAWORKS_USER_STORAGE_RELEASE!==USER_STORAGE_RELEASE||
  bindings.TALAWORKS_USER_STORAGE_INTEGRATION_REVIEWED!=='true')return undefined;
  if(attempted)return serving;
  attempted=true;
  try{
   const configured=readUserStorageServingBindings(bindings);
   // No obsolete machine credentials or cleanup key in serving process.
   for(const name of Object.keys(bindings)){
    if(/^TALAWORKS_.*MACHINE.*(?:PASSWORD|TOKEN|SECRET|EMAIL)/.test(name)&&bindings[name]!==undefined)return undefined;
   }
   serving=createUserStorageServing({...configured,env:bindings,identityHttp:fetch,rpcHttp:fetch,providerHttp:fetch});
  }catch{/* fail closed; never log configuration or provider secrets */}
  return serving;
 }
 return {
  async fetch(request:Request,requestBindings:unknown,ctx:unknown):Promise<Response>{
   const path=new URL(request.url).pathname;
   // Non-storage traffic, health and operator semantics retain the existing
   // compatibility dispatch. Only the exact storage routes and capability
   // projection enter the integrated runtime.
   if(!storageRoute(path)&&path!=='/api/v1/capabilities')return compatibility.fetch(request,requestBindings,ctx);
   const selected=release(),baseDispatch=compatibilityBaseDispatch(requestBindings,ctx);
   if(!selected||!baseDispatch)return compatibility.fetch(request,requestBindings,ctx);
   // Never fall back from an admitted storage failure to another writer.
   try{return await selected.dispatch(request,requestBindings,ctx,baseDispatch);}
   catch{
    return denyUnactivatedStorage(request,selected.frontend)??
     Response.json({error:'SERVICE_UNAVAILABLE'},{status:503,headers:{'cache-control':'no-store','x-content-type-options':'nosniff'}});
   }
  }
 };
}
