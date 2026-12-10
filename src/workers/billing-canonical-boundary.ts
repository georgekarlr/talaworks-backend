// F.5 source-review candidate only. Not imported by any deployed entrypoint.
// A future release must independently verify both serving factories and
// their bindings before supplying them to this selector.
import {billingNamespace,billingRoute} from './billing-routes.ts';
import {API_ORIGIN} from './direct-api-policy.ts';

export const BILLING_RELEASE='canonical-billing-v1';
const frontend='https://talaworks.ceintelly.com';
type Dispatch=(request:Request)=>Promise<Response>;
type Bindings=Readonly<Record<string,unknown>>;
type Ports=Readonly<{user:Dispatch;provider:Dispatch}>;

// These two exact frontend legacy contracts are outside the new checkout
// family. Delegation preserves existing policy, not a promise of support.
function legacyPath(path:string){
 return path==='/api/v1/billing'||path==='/api/v1/billing/custom-quote';
}
export function billingReleaseReviewed(env:Bindings){
 return env.TALAWORKS_BILLING_RELEASE===BILLING_RELEASE&&
  env.TALAWORKS_BILLING_INTEGRATION_REVIEWED==='true'&&
  env.TALAWORKS_WORKER_API_REVIEWED==='true'&&
  env.TALAWORKS_WORKER_PUBLIC_API_REVIEWED==='true'&&
  env.TALAWORKS_WORKER_ACCEPTANCE_REVIEWED==='false'&&
  env.TALAWORKS_WORKER_PROBE_REVIEWED==='false';
}

function unavailable(request:Request,provider:boolean){
 const headers=new Headers({'cache-control':'no-store','x-content-type-options':'nosniff'});
 if(!provider&&request.headers.get('origin')===frontend){
  headers.set('access-control-allow-origin',frontend);
  headers.set('vary','Origin');
 }
 return Response.json({error:'SERVICE_UNAVAILABLE'},{status:503,headers});
}

// No capabilities projection here. F.6 must coordinate the typed contract;
// merely constructing this selector does not advertise payment readiness.
export function createBillingCanonicalBoundary(env:Bindings,ports:Ports|undefined){
 const reviewed=billingReleaseReviewed(env);
 const selected=reviewed&&typeof ports?.user==='function'&&typeof ports?.provider==='function'?
  Object.freeze({user:ports.user,provider:ports.provider}):undefined;
 return async(request:Request,base:Dispatch):Promise<Response>=>{
  const url=new URL(request.url),path=url.pathname;
  if(!billingNamespace(path)||legacyPath(path))return base(request);
  const route=billingRoute(path),provider=path==='/api/v1/webhooks/paymongo'||path.startsWith('/api/v1/webhooks/paymongo/');
  if(!route||!selected||url.origin!==API_ORIGIN)return unavailable(request,provider);
  // The selected edge owns method, CORS, signature, origin, query, body,
  // admission and result projection. Never try the opposite lane or base.
  try{return await selected[route.kind](request);}
  catch{return unavailable(request,provider);}
 };
}
