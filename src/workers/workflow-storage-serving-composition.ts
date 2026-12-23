// Unmounted D3 serving candidate. No activation, credentials acquisition,
// general proxy, recovery, or historical receipt endpoint.
import {ApiError} from '../http/gateway.ts';
import type {VerifiedActor} from '../storage/transfer-repository.ts';
import type {ByosTransferConfig} from '../storage/destination-manifest.ts';
import {storageId} from '../storage/user-storage-repository-scope.ts';
import {createWorkflowProofSigner} from '../storage/workflow-attachment-signed-contract.ts';
import {createWorkflowPrivateTransport} from '../storage/workflow-attachment-private-transport.ts';
import {createWorkflowMultipartRuntime} from '../storage/workflow-attachment-multipart-runtime.ts';
import {createWorkflowSingleTransfer} from '../storage/workflow-attachment-provider-runtime.ts';
import {createWorkflowAttachmentEndpoints} from '../storage/workflow-attachment-endpoint-runtime.ts';
import {createLedgerRequestAdmission,withinStorageDeadline,type LedgerRequestContext} from './workflow-ledger-request-admission.ts';
import {normalizeStorageRequest} from './storage-request.ts';
import {workflowAttachmentRoute,workflowMultipartRoute,planWorkflowMultipartEndpoint,planWorkflowEndpoint,planWorkflowTransfer,WORKFLOW_ENDPOINT_HEADERS} from './workflow-storage-route.ts';
import {createUserStorageServingComposition,type UserStorageServingConfig} from './user-storage-serving-composition.ts';
type Secrets=Readonly<{publishableKey:string;proofKey:Uint8Array;intentKey:Uint8Array;managed:readonly ByosTransferConfig[];byos:readonly ByosTransferConfig[]}>;
type Config=Readonly<{
 project:string;apiOrigin:string;frontendOrigin:string;
 // Explicit trusted fixture opt-in; not derived from browser capabilities.
 candidateReviewed?:boolean;
 multipartCandidateReviewed?:boolean;
 limit:(request:Request,signal:AbortSignal)=>Promise<boolean>;
 verify:(token:string,signal:AbortSignal)=>Promise<VerifiedActor>;
 secrets:(context:LedgerRequestContext)=>Secrets;
 http:typeof fetch;
}>;
const fail=():never=>{throw new ApiError(503,'SERVICE_UNAVAILABLE');};
const bearer=/^Bearer [A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/;
export function createWorkflowStorageServingComposition(config:Config,admission:ReturnType<typeof createLedgerRequestAdmission>){
 const {project,apiOrigin,frontendOrigin,limit,verify,secrets,http}=config;
 const reviewed=config.candidateReviewed===true,multipartReviewed=config.multipartCandidateReviewed===true;
 if(!frontendOrigin.startsWith('https://')||new URL(frontendOrigin).origin!==frontendOrigin||
 typeof limit!=='function'||typeof verify!=='function'||typeof secrets!=='function'||typeof http!=='function')return fail();
 let entering=0;
 return async(request:Request):Promise<Response>=>{
  const headers=new Headers({'cache-control':'no-store','x-content-type-options':'nosniff'});
  const error=(status:number,code:string)=>Response.json({error:code},{status,headers});
  let entered=false;
  try{
   const u=new URL(request.url),origin=request.headers.get('origin'),route=workflowAttachmentRoute(u.pathname),multipart=workflowMultipartRoute(u.pathname);
   if(origin===frontendOrigin){headers.set('access-control-allow-origin',frontendOrigin);headers.set('vary','Origin');}
   if(!reviewed||u.origin!==apiOrigin||u.username||u.password||u.hash||u.search||!route||multipart&&!multipartReviewed)return error(503,'SERVICE_UNAVAILABLE');
   if(origin!==null&&origin!==frontendOrigin)return error(403,'ACCESS_DENIED');
   if(request.method==='OPTIONS'){
    if(origin!==frontendOrigin||request.headers.get('access-control-request-method')!==route.method)return error(403,'ACCESS_DENIED');
    const wanted=(request.headers.get('access-control-request-headers')??'').split(',').map(x=>x.trim().toLowerCase()).filter(Boolean);
    if(wanted.some(x=>!WORKFLOW_ENDPOINT_HEADERS.includes(x)))return error(403,'ACCESS_DENIED');
    headers.set('access-control-allow-methods',route.method);headers.set('access-control-allow-headers',WORKFLOW_ENDPOINT_HEADERS.join(', '));
    headers.set('vary','Origin, Access-Control-Request-Method, Access-Control-Request-Headers');
    return new Response(null,{status:204,headers});
   }
   if(request.method!==route.method)return error(405,'METHOD_NOT_ALLOWED');
   const multipartPlan=multipart?planWorkflowMultipartEndpoint(request):undefined;
   const plan=multipartPlan?undefined:route.kind==='transfer'?{kind:'transfer' as const,...planWorkflowTransfer(request)}:planWorkflowEndpoint(request),authorization=request.headers.get('authorization');
   if(!authorization||authorization.length>8200||!bearer.test(authorization))return error(401,'SIGN_IN_REQUIRED');
   if(entering>=8)return error(429,'TRY_AGAIN_LATER');entering++;entered=true;
   const initial=AbortSignal.any([request.signal,AbortSignal.timeout(10000)]);
   if(await withinStorageDeadline(initial,()=>limit(request,initial))!==true)return error(429,'RATE_LIMITED');
   const actor=await withinStorageDeadline(initial,()=>verify(authorization.slice(7),initial));
   if(!storageId(actor?.principalId)||!storageId(actor?.sessionId))return error(403,'ACCESS_DENIED');
   const result=await admission.run(request,actor,verify,async context=>{
    const config=secrets(context);
    const transport=createWorkflowPrivateTransport({project,publishableKey:config.publishableKey,authorization,actor:context.actor,signal:context.signal,http:context.transport('user-storage',http)});
    const sign=createWorkflowProofSigner(config.proofKey);
    if(multipartPlan){
     const p=multipartPlan,runtime=createWorkflowMultipartRuntime({actor:context.actor,verify:context.verify,signal:context.signal,request:p.request,
      managed:config.managed,byos:config.byos,intentKey:config.intentKey,sign,transport,providerHttp:context.transport('provider',http)});
     if(p.kind==='multipartBegin')return Response.json(await runtime.begin());
     if(p.kind==='multipartStatus')return Response.json(await runtime.status(p.sessionId));
     if(p.kind==='multipartFinish')return Response.json(await runtime.finish(p.sessionId));
     if(p.kind==='multipartCommit')return Response.json(await runtime.commit(p.sessionId));
     if(p.kind!=='multipartPart')return fail();
     const normalized=await normalizeStorageRequest(request,p.body,undefined,context.signal);
     const bytes=new Uint8Array(await normalized.arrayBuffer());
     try{
      if(context.signal.aborted||bytes.byteLength!==p.body.length)return fail();
      const collector=runtime.collector(bytes.byteLength);collector.append(bytes);
      return Response.json(await runtime.uploadPart(p.sessionId,p.partNumber,collector.seal()));
     }finally{bytes.fill(0);}
    }
    if(!plan)return fail();
    if(plan.kind!=='transfer'){
     const endpoints=createWorkflowAttachmentEndpoints({actor:context.actor,verify:context.verify,signal:context.signal,sign,transport,managed:config.managed,byos:config.byos,providerHttp:context.transport('provider',http)});
     if(plan.kind==='download')return endpoints.download(plan.scope,plan.id);
     if(plan.kind==='page')return Response.json(await endpoints.page(plan.scope,plan.after,plan.limit));
     if(plan.kind==='receipt')return Response.json(await endpoints.receipt(plan.request));
     if(plan.kind==='reservationPage')return Response.json(await endpoints.reservationPage(plan.scope,plan.after,plan.limit));
     if(plan.kind==='cancel'||plan.kind==='detach'){
      const normalized=await normalizeStorageRequest(request,plan.body,undefined,context.signal);
      const data=await normalized.json();
      if(!data||typeof data!=='object'||Array.isArray(data)||Object.keys(data).join(',')!=='confirm'||data.confirm!==true)throw new ApiError(400,'INVALID_REQUEST');
      return Response.json(plan.kind==='detach'?await endpoints.detach({scope:plan.scope,attachmentId:plan.id,confirm:true}):await endpoints.cancel({scope:plan.scope,reservationId:plan.id,confirm:true}));
     }
     const normalized=await normalizeStorageRequest(request,plan.body,undefined,context.signal);
     const data=await normalized.json();
     if(!data||typeof data!=='object'||Array.isArray(data)||Object.keys(data).sort().join(',')!=='bytes,mime,requestKey,sha256')throw new ApiError(400,'INVALID_REQUEST');
     if(typeof data.bytes!=='number'||!Number.isSafeInteger(data.bytes)||data.bytes<1||data.bytes>(multipartReviewed?10485760:5000000))throw new ApiError(413,'REQUEST_TOO_LARGE');
     return Response.json(await endpoints.reserve({...data,scope:plan.scope}));
    }
    const normalized=await normalizeStorageRequest(request,plan.body,undefined,context.signal);
    const runtime=createWorkflowSingleTransfer({actor:context.actor,verify:context.verify,request:plan.request,signal:context.signal,
     managed:config.managed,byos:config.byos,intentKey:config.intentKey,sign,
     transport,providerHttp:context.transport('provider',http)});
    // Normalizer already collected exactly the bounded body under admission.
    // Copy it into the runtime-owned boundary; never forward request stream.
    const bytes=new Uint8Array(await normalized.arrayBuffer());
    try{
     if(context.signal.aborted||bytes.byteLength!==plan.body.length)return fail();
     const collector=runtime.collector(bytes.byteLength);collector.append(bytes);
     return Response.json(await runtime.transfer(collector.seal()),{headers:{'cache-control':'no-store'}});
    }finally{bytes.fill(0);}
   });
   if(result.status!==200){void result.body?.cancel().catch(()=>{});return fail();}
   if(route.kind==='download'){
    if(result.headers.get('content-type')!=='application/octet-stream'||result.headers.get('content-disposition')!=='attachment'){void result.body?.cancel().catch(()=>{});return fail();}
    headers.set('content-type','application/octet-stream');headers.set('content-disposition','attachment');
    if(origin===frontendOrigin)headers.set('access-control-expose-headers','content-disposition, content-encoding');
    headers.set('cache-control','private, no-store');headers.set('content-security-policy',"default-src 'none'; sandbox");
   }else{
    if(result.headers.get('content-type')?.split(';')[0].trim()!=='application/json'){void result.body?.cancel().catch(()=>{});return fail();}
    headers.set('content-type','application/json');
   }
   const length=result.headers.get('content-length');if(length!==null)headers.set('content-length',length);
   return new Response(result.body,{status:200,headers});
  }catch(e){
   if(e instanceof ApiError&&[400,401,403,405,413,415,429].includes(e.status))return error(e.status,e.code);
   return error(503,'SERVICE_UNAVAILABLE');
  }finally{if(entered)entering--;}
 };
}
// Share the *same* request-local broker and counters between both domains.
// No app entrypoint invokes this factory in the current source.
export function createCombinedStorageServingCandidate(d2:UserStorageServingConfig,d3:Config){
 if(d2.project!==d3.project||d2.apiOrigin!==d3.apiOrigin||d2.frontendOrigin!==d3.frontendOrigin)return fail();
 const admission=createLedgerRequestAdmission(d2.project,d2.apiOrigin,{workflowCandidate:true});
 const ordinary=createUserStorageServingComposition(d2,admission),workflow=createWorkflowStorageServingComposition(d3,admission);
 return (request:Request)=>workflowAttachmentRoute(new URL(request.url).pathname)?workflow(request):ordinary(request);
}
