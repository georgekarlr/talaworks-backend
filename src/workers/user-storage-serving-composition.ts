// Source-only serving composition. Not an exported Worker entrypoint.
// Inject trusted verified-session and runtime ports. No live configuration,
// credentials, provider discovery, or deployment binding in this module.
import {ApiError} from '../http/gateway.ts';
import type {VerifiedActor} from '../storage/transfer-repository.ts';
import type {RuntimeDestination} from '../storage/destination-manifest.ts';
import type {PrivateObjectStore} from '../storage/private-object-store.ts';
import type {UserStorageRequestPorts} from '../storage/user-storage-rpc.ts';
import type {createUserStorageTransferRuntime} from '../storage/user-storage-transfer-runtime.ts';
import {storageId} from '../storage/user-storage-repository-scope.ts';
import {storageRoute} from './storage-routes.ts';
import {planStorageBody,normalizeStorageRequest,validateStorageQuery,storageAllowedHeaders} from './storage-request.ts';
import {createLedgerRequestAdmission,withinStorageDeadline,type LedgerRequestContext} from './workflow-ledger-request-admission.ts';
import {createRequestDestinationSelector} from './workflow-request-destination-selector.ts';
import {createStorageMetadataAdapter,metadataRoute,type MetadataRpc} from './storage-metadata-adapter.ts';
import {createUserStorageApiAdapter} from './user-storage-api-adapter.ts';
type Runtime=ReturnType<typeof createUserStorageTransferRuntime>;
type Reader=Pick<PrivateObjectStore,'destinationId'|'reader'>;
type Features=Readonly<{base:boolean;staffPages:boolean;staffTransfers:boolean;releasedPages:boolean;multipart:boolean;staffMultipart:boolean}>;
type ScopePorts=Readonly<{storage:UserStorageRequestPorts;metadata:MetadataRpc}>;
export type UserStorageServingConfig=Readonly<{
 project:string;apiOrigin:string;frontendOrigin:string;
 catalog:readonly RuntimeDestination[];features:Features;
 // Trusted server-side decision. Defaults closed independently of route flags.
 cancellationReviewed?:boolean;
 limit:(request:Request,signal:AbortSignal)=>Promise<boolean>;
 verify:(token:string,signal?:AbortSignal)=>Promise<VerifiedActor>;
 ports:(context:LedgerRequestContext,request:Request)=>ScopePorts;
 runtime:(selected:readonly RuntimeDestination[],context:LedgerRequestContext,ports:UserStorageRequestPorts)=>Readonly<{
  runtime:Runtime;resolveReader:(id:string)=>Reader|undefined
 }>;
}>;
const fail=():never=>{throw new ApiError(503,'SERVICE_UNAVAILABLE');};
const bearer=/^Bearer [A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/;
const publicCodes:Readonly<Record<number,readonly string[]>>=Object.freeze({
 400:['INVALID_REQUEST','INVALID_ID','INVALID_JSON','REQUEST_FAILED'],401:['SIGN_IN_REQUIRED'],
 403:['ACCESS_DENIED','ATTACHMENT_READ_UNAVAILABLE','VERIFIED_ACCOUNT_REQUIRED'],
 405:['METHOD_NOT_ALLOWED'],409:['CONFLICT_REFRESH_AND_RETRY','REVISION_CONFLICT','ATTACHMENT_TRANSFER_UNCONFIRMED','ATTACHMENT_RESERVATION_UNCONFIRMED'],
 413:['REQUEST_TOO_LARGE'],415:['JSON_REQUIRED','BINARY_REQUIRED'],429:['TRY_AGAIN_LATER','RATE_LIMITED'],503:['SERVICE_UNAVAILABLE','MULTIPART_OUTCOME_UNCONFIRMED']
});
export function createUserStorageServingComposition(config:UserStorageServingConfig,sharedAdmission?:ReturnType<typeof createLedgerRequestAdmission>){
 if(!config||!config.frontendOrigin.startsWith('https://')||new URL(config.frontendOrigin).origin!==config.frontendOrigin||
  typeof config.limit!=='function'||typeof config.verify!=='function'||typeof config.ports!=='function'||typeof config.runtime!=='function')return fail();
 const {apiOrigin,frontendOrigin}=config,features=Object.freeze({...config.features});
 const keys=['base','multipart','releasedPages','staffMultipart','staffPages','staffTransfers'];
 if(Object.keys(features).sort().join(',')!==keys.join(',')||Object.values(features).some(v=>typeof v!=='boolean')||
  !features.base&&Object.values(features).some(Boolean)||features.staffTransfers&&!features.staffPages||
  features.staffMultipart&&(!features.staffTransfers||!features.multipart))return fail();
 const select=createRequestDestinationSelector(config.catalog,apiOrigin),admission=sharedAdmission??createLedgerRequestAdmission(config.project,apiOrigin);
 const cancellationReviewed=config.cancellationReviewed===true;
 let entering=0;
 return async(request:Request):Promise<Response>=>{
  const h=new Headers({'cache-control':'no-store','x-content-type-options':'nosniff'});
  const error=(status:number,code:string)=>Response.json({error:code},{status,headers:h});
  let entered=false;
  try{
   const u=new URL(request.url),route=storageRoute(u.pathname),origin=request.headers.get('origin');
   if(origin===frontendOrigin){h.set('access-control-allow-origin',frontendOrigin);h.set('vary','Origin');}
   if(u.origin!==apiOrigin||u.username||u.password||u.hash||!route||!features[route.feature])return error(503,'SERVICE_UNAVAILABLE');
   if(origin!==null&&origin!==frontendOrigin)return error(403,'ACCESS_DENIED');
   validateStorageQuery(u,route);
   if(request.method==='OPTIONS'){
    const method=request.headers.get('access-control-request-method')??'';
    if(origin!==frontendOrigin||!route.methods.includes(method))return error(403,'ACCESS_DENIED');
    if(metadataRoute(u.pathname,method)?.kind==='cancel'&&!cancellationReviewed)return error(503,'SERVICE_UNAVAILABLE');
    const allowed=storageAllowedHeaders(route,method);
    const wanted=(request.headers.get('access-control-request-headers')??'').split(',').map(x=>x.trim().toLowerCase()).filter(Boolean);
    if(wanted.some(x=>!allowed.includes(x)))return error(403,'ACCESS_DENIED');
    h.set('access-control-allow-methods',route.methods.join(', '));h.set('access-control-allow-headers',allowed.join(', '));
    h.set('vary','Origin, Access-Control-Request-Method, Access-Control-Request-Headers');
    return new Response(null,{status:204,headers:h});
   }
   if(!route.methods.includes(request.method))return error(405,'METHOD_NOT_ALLOWED');
   const metadata=metadataRoute(u.pathname,request.method);
   if(metadata?.kind==='cancel'&&!cancellationReviewed)return error(503,'SERVICE_UNAVAILABLE');
   const plan=planStorageBody(request,route),authorization=request.headers.get('authorization');
   if(!authorization||authorization.length>8200||!bearer.test(authorization))return error(401,'SIGN_IN_REQUIRED');
   if(entering>=8)return error(429,'TRY_AGAIN_LATER');
   entering++;entered=true;
   const initial=AbortSignal.any([request.signal,AbortSignal.timeout(10000)]);
   if(initial.aborted)return fail();
   if(await withinStorageDeadline(initial,()=>config.limit(request,initial))!==true)return error(429,'RATE_LIMITED');
   if(initial.aborted)return fail();
   const actor=await withinStorageDeadline(initial,()=>config.verify(authorization.slice(7),initial));
   if(initial.aborted||!storageId(actor?.principalId)||!storageId(actor?.sessionId))return error(403,'ACCESS_DENIED');
   const result=await admission.run(request,actor,(t,signal)=>config.verify(t,signal),async context=>{
    const normalized=await normalizeStorageRequest(request,plan,undefined,context.signal);
    const ports=config.ports(context,normalized);
    if(metadata)return createStorageMetadataAdapter(ports.metadata,cancellationReviewed,features.releasedPages)(normalized,context.signal);
    const selected=await select(normalized,payload=>ports.storage.resolveScope(payload),context.signal);
    const composed=config.runtime(selected,context,ports.storage);
    const ids=new Set(selected.map(x=>x.destinationId));
    return createUserStorageApiAdapter(composed.runtime,id=>ids.has(id)?composed.resolveReader(id):undefined)(normalized,context.signal);
   });
   const download=u.pathname.endsWith('/download')&&result.status===200;
   if(download){
    const length=result.headers.get('content-length');
    if(!length||! /^[1-9][0-9]*$/.test(length)||result.headers.get('content-type')!=='application/octet-stream'||
      result.headers.get('content-disposition')!=='attachment'){void result.body?.cancel().catch(()=>{});return fail();}
    h.set('content-type','application/octet-stream');h.set('content-length',length);h.set('content-disposition','attachment');
    h.set('cache-control','private, no-store');h.set('content-security-policy',"default-src 'none'; sandbox");
   }else{
    if(result.headers.get('content-type')?.split(';')[0].trim()!=='application/json'){void result.body?.cancel().catch(()=>{});return fail();}
    h.set('content-type','application/json');const length=result.headers.get('content-length');if(length!==null)h.set('content-length',length);
   }
   return new Response(result.body,{status:result.status,headers:h});
  }catch(e){
   if(e instanceof ApiError&&publicCodes[e.status]?.includes(e.code))return error(e.status,e.code);
   return error(503,'SERVICE_UNAVAILABLE');
  }finally{if(entered)entering--;}
 };
}
