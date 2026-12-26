// Unregistered real-user serving composition. PostgreSQL owns the durable
// operation fence. No private DO binding or machine account is required.
import {canonicalStorageCapabilities} from '../storage/canonical-storage-runtime.ts';
import {createUserStorageCandidate,type UserStorageCandidateConfig} from './user-storage-candidate.ts';
import {resolveAuthorizedStorage} from './storage-scope-status.ts';
import {createRequestDestinationSelector} from './request-destination-selector.ts';
import {createLedgerRequestAdmission} from './ledger-request-admission.ts';
import {createStorageEdgeDispatcher} from './storage-edge-policy.ts';
import {collectStorageResponse,MAX_STORAGE_JSON_RESPONSE} from './storage-response.ts';
import {ApiError,createGateway} from '../http/gateway.ts';
import {storageMetadataRpcForRoute} from './canonical-identity-rpcs.ts';
import {createStorageMetadataAdapter} from './storage-metadata-adapter.ts';
import {storageRoute} from './storage-routes.ts';
import {API_ORIGIN} from './direct-api-policy.ts';
import {denyUnactivatedStorage} from './production-storage-boundary.ts';
import {dispatchCandidateApi} from './candidate-api-dispatch.ts';
const fail=():never=>{throw Error('USER_STORAGE_SERVING_UNAVAILABLE');};
type Config=UserStorageCandidateConfig&Readonly<{
 env:Readonly<Record<string,unknown>>;identityHttp:typeof fetch;rpcHttp:typeof fetch;providerHttp:typeof fetch;
}>;
export function createUserStorageServing(config:Config){
 const env=Object.freeze({...config.env}),base=Object.freeze({...config.base});
 const frontend=base.allowedOrigin;
 if(!frontend||!base.groupDirectoryEnabled||!base.groupIntakeSettingsEnabled||!base.dataIntakeEnabled||!base.dataProcessingEnabled||!base.attachmentPlanningEnabled||
 typeof config.identityHttp!=='function'||typeof config.rpcHttp!=='function'||typeof config.providerHttp!=='function')return fail();
 const caps=canonicalStorageCapabilities(config.storage);
 if(!caps)return fail();
 const allowAcknowledgment=caps.releasedOutputPages&&caps.approvalOutputDownloads;
 const selectStorage=createRequestDestinationSelector(config.storage,config.proofKey,base);
 const admission=createLedgerRequestAdmission(base.url);
 const {identityHttp,rpcHttp,providerHttp}=config;
 // Fixed, pre-admission session verification only. No arbitrary proxy.
 const authHttp:typeof fetch=async(input,init)=>{
  if(typeof input!=='string'||!init||init.redirect!=='manual'||init.cache!=='no-store'||init.signal?.aborted)return fail();
  const u=new URL(input),method=init.method??'GET';
  if(u.origin!==base.url||u.username||u.password||u.search||u.hash||!(method==='GET'&&u.pathname==='/auth/v1/user'&&!init.body||method==='POST'&&u.pathname==='/rest/v1/rpc/tw_c2_session'&&init.body==='{}'))return fail();
  const signal=AbortSignal.any([AbortSignal.timeout(10000),...(init.signal?[init.signal]:[])]);
  const r=await identityHttp(input,{...init,signal,redirect:'manual',cache:'no-store'});
  try{
   if(r.status<200||r.status>=300&&r.status<400||r.headers.has('content-encoding'))return fail();
   const raw=r.headers.get('content-length');
   if(raw!==null&&(!/^(0|[1-9][0-9]{0,8})$/.test(raw)||Number(raw)>MAX_STORAGE_JSON_RESPONSE))return fail();
   const bytes=await collectStorageResponse(r,MAX_STORAGE_JSON_RESPONSE,raw===null?null:Number(raw),signal);
   return new Response(r.status===204||r.status===205?null:bytes,{status:r.status,headers:r.headers});
  }finally{if(r.body&&!r.body.locked)void r.body.cancel().catch(()=>{});}
 };
 const verify=createGateway(base,authHttp).verifiedTransferActor;
 const unavailable=(r:Request)=>{const h=new Headers({'cache-control':'no-store','x-content-type-options':'nosniff'});if(r.headers.get('origin')===frontend){h.set('access-control-allow-origin',frontend);h.set('vary','Origin');}return Response.json({error:'SERVICE_UNAVAILABLE'},{status:503,headers:h});};
 const edge=createStorageEdgeDispatcher(frontend,caps,verify,async r=>unavailable(r),admission.edge,'hosted');
 async function fetchStorage(request:Request,bindings:unknown,ctx:unknown){
  const path=new URL(request.url).pathname;
  // Existing remove endpoint is cancellation-only in the current SQL;
  // attempted uploads remain held. No provider delete capability is exposed.
  if(!storageRoute(path))return unavailable(request);
  return edge(request,env,async(normalized,actor,lease)=>{
   if(!lease)return unavailable(normalized);
   const scope=admission.bind(lease,normalized,actor);
   const identity=scope.transport('identity',identityHttp);
   const metadata=storageMetadataRpcForRoute(path,normalized.method);
   if(metadata){
    // A closed destination must not strand a draft. These caller-scoped
    // RPCs have their own SQL permissions and never receive a provider port.
    const gateway=createGateway(base,identity);
    const token=normalized.headers.get('authorization')?.slice(7);
    if(!token)return unavailable(normalized);
    const handle=createStorageMetadataAdapter(async(name,args)=>{
     if(name!==metadata||scope.signal.aborted)return fail();
     const current=await gateway.verifiedTransferActor(token);
     if(current.principalId!==actor.principalId||current.sessionId!==actor.sessionId)throw new ApiError(403,'ACCESS_DENIED');
     return gateway.rpc(name,token,args);
    },env.TALAWORKS_USER_STORAGE_INTEGRATION_REVIEWED==='true',allowAcknowledgment);
    try{return await handle(normalized,scope.signal);}
    catch(error){
     // Preserve caller errors inside the lease. A failed transport still
     // invalidates the lease and cannot become a successful response.
     if(!(error instanceof ApiError))throw error;
     return Response.json({error:error.code},{status:error.status,headers:{'cache-control':'no-store'}});
    }
   }
   const rpc=scope.transport('user-storage',rpcHttp);
   const storage=await resolveAuthorizedStorage(rpc,scope.signal,transport=>selectStorage(normalized,actor,transport,scope.signal));
   if(storage===null)return Response.json({error:'ACCESS_DENIED'},{status:403,headers:{'cache-control':'no-store'}});
   const candidate=createUserStorageCandidate({base,storage,proofKey:config.proofKey});
   return candidate(normalized,actor,{
    identity,rpc,
    provider:scope.transport('provider',providerHttp)
   },{bindings,ctx},scope.signal);
  });
 }
 return Object.freeze({frontend,fetchStorage,async dispatch(request:Request,bindings:unknown,ctx:unknown,baseDispatch:(r:Request)=>Promise<Response>){
  const u=new URL(request.url);
  if(u.origin!==API_ORIGIN||request.headers.has('expect')||request.headers.has('content-encoding'))return unavailable(request);
  if(!storageRoute(u.pathname)){const denied=denyUnactivatedStorage(request,frontend);if(denied)return denied;}
  return dispatchCandidateApi(request,env,frontend,caps,baseDispatch,r=>fetchStorage(r,bindings,ctx));
 }});
}
