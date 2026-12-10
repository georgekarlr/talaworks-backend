// Integrated production candidate. This is NOT the deployed entrypoint.
// Do not replace the explicit interlock with a review flag or inferred
// readiness. A later reviewed cutover must establish actual prerequisites.
import {env} from 'cloudflare:workers';
import compatibility,{compatibilityBaseDispatch} from './compatibility-entry.ts';
import {readCanonicalServingBindings} from './canonical-serving-bindings.ts';
import {createCanonicalServingCandidate} from './canonical-serving-candidate.ts';
import {denyUnactivatedStorage} from './production-storage-boundary.ts';
import {API_ORIGIN} from './direct-api-policy.ts';

// Source-level denial, independent of all environment and request values.
// Outstanding actual machine issuance, exclusive provider keys, private
// authority initialization, capacity/retention acceptance and restore
// controls mean this cannot be lifted by a binding-only configuration.
function canonicalActivationAuthorized():boolean{return false;}
function initialize(){
 if(!canonicalActivationAuthorized())return undefined;
 try{
  const bindings=env as Record<string,unknown>,c=readCanonicalServingBindings(bindings);
  return {frontend:c.base.allowedOrigin!,candidate:createCanonicalServingCandidate({
   env:bindings,base:c.base,storage:c.storage,identityHttp:fetch,machineHttp:fetch,providerHttp:fetch
  })};
 }catch{return undefined;} // Never expose configuration or credential failures.
}
const runtime=initialize();
export default Object.freeze({
 async fetch(request:Request,bindings:unknown,ctx:unknown):Promise<Response>{
  if(!runtime)return compatibility.fetch(request,bindings,ctx);
  const base=compatibilityBaseDispatch(bindings,ctx);
  if(!base)return compatibility.fetch(request,bindings,ctx);
  const u=new URL(request.url);
  // Retained mode does not offer destructive removal. Keep even this exact
  // route unavailable; other commands retain the canonical database gates.
  if(u.origin!==API_ORIGIN||request.headers.has('expect')||request.headers.has('content-encoding')||
   /^\/api\/v1\/data-submissions\/[^/]+\/attachment-reservations\/[^/]+\/remove$/.test(u.pathname)){
   const denied=denyUnactivatedStorage(request,runtime.frontend);
   return denied??Response.json({error:'SERVICE_UNAVAILABLE'},{status:503,headers:{'cache-control':'no-store','x-content-type-options':'nosniff'}});
  }
  // Raw base has no storage service. Candidate dispatch applies existing
  // direct API policy once, then projects capabilities; never fall back
  // after a failed canonical storage operation.
  return runtime.candidate.dispatch(request,bindings,ctx,base);
 }
});
