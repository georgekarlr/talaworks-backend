// F.5C inactive orchestration. The factories and transports are server-owned
// dependencies. This module is not a production entrypoint.
import {createBillingCanonicalBoundary,ownsCanonicalBillingPath} from './billing-canonical-boundary.ts';
import {readCanonicalBillingBindings} from './billing-canonical-bindings.ts';
import {billingReleaseReviewed} from './billing-release-policy.ts';
import {billingRoute} from './billing-routes.ts';
import {API_ORIGIN} from './direct-api-policy.ts';
import type {createBillingServing} from './billing-serving.ts';
import type {createBillingProviderServing} from './billing-provider-serving.ts';

type Env=Readonly<Record<string,unknown>>;
type Handler=(request:Request,bindings:unknown,ctx:unknown)=>Promise<Response>;
type Dispatch=(request:Request)=>Promise<Response>;
type Factories=Readonly<{
 user:(config:Parameters<typeof createBillingServing>[0])=>Readonly<{dispatch:Dispatch}>;
 provider:(config:Parameters<typeof createBillingProviderServing>[0])=>Readonly<{dispatch:Dispatch}>;
}>;
export type BillingCompositionHttp=Readonly<{
 identityHttp:typeof fetch;userRpcHttp:typeof fetch;providerRpcHttp:typeof fetch;providerHttp:typeof fetch;
}>;

export function composeBillingCanonicalCandidate(env:Env,http:BillingCompositionHttp,factories:Factories,existing:Handler){
 const reviewed=billingReleaseReviewed(env);
 const closed=createBillingCanonicalBoundary({},undefined);
 const {identityHttp,userRpcHttp,providerRpcHttp,providerHttp}=http;
 const makeUser=factories.user,makeProvider=factories.provider;
 let attempted=false;
 let selected:ReturnType<typeof createBillingCanonicalBoundary>|undefined;
 function initialize(){
  if(!reviewed||attempted)return selected;
  attempted=true;
  try{
   if([identityHttp,userRpcHttp,providerRpcHttp,providerHttp,makeUser,makeProvider].some(fn=>typeof fn!=='function'))return;
   const config=readCanonicalBillingBindings(env);
   if(!config)return;
   const user=makeUser({...config.user,identityHttp,rpcHttp:userRpcHttp,providerHttp});
   const provider=makeProvider({...config.provider,rpcHttp:providerRpcHttp});
   if(typeof user?.dispatch!=='function'||typeof provider?.dispatch!=='function')return;
   // Publish both dispatchers together, never a partially initialized lane.
   selected=createBillingCanonicalBoundary(env,{user:user.dispatch,provider:provider.dispatch});
  }catch{/* Redacted fail-closed initialization; no configuration logging. */}
  return selected;
 }
 return Object.freeze({
  async fetch(request:Request,requestBindings:unknown,ctx:unknown):Promise<Response>{
   const u=new URL(request.url);
   // Preserve the complete existing canonical dispatch for all unrelated
   // paths, including storage, capability discovery and legacy billing.
   const base=(r:Request)=>existing(r,requestBindings,ctx);
   if(!ownsCanonicalBillingPath(u.pathname))return base(request);
   // Malformed reserved paths and foreign origins do not initialize secrets.
   if(u.origin!==API_ORIGIN||!billingRoute(u.pathname))return closed(request,base);
   return (initialize()??closed)(request,base);
  }
 });
}
