// Existing API-only serving boundary. Hosted storage remains deliberately
// unregistered until independently enforceable activation prerequisites exist.
import {httpServerHandler} from 'cloudflare:node';
import {env} from 'cloudflare:workers';
import {reviewedAnnualCheckout} from './annual-billing-boundary.ts';
import {createApp} from '../http/app.ts';
import {readWorkerApiConfig} from './api-config.ts';
import {deviceAction} from './device-session.mjs';
import {paymongoPath,receivePaymongo} from './paymongo-webhook.mjs';
import {emailAccountRoute} from './email-account-routes.ts';
import {dispatchDirectApi} from './direct-api-policy.ts';
import {organizationMethods} from './organization-routes.ts';
import {attachmentPlanningMethods} from './attachment-planning-routes.ts';
import {dataRoute} from './data-routes.ts';
import {groupRoute} from './group-routes.ts';
import {createIdentityRuntime} from '../http/identity-runtime.ts';
import {CredentialInitializationError} from '../http/credentials.ts';
import {nativeIdentityProbe,type InitializationStage} from './native-identity-probe.ts';
import {denyUnactivatedStorage,guardStorageFreeCapabilityResponse} from './production-storage-boundary.ts';
const unavailableFetch:typeof fetch=async()=>{throw Error('WORKER_RUNTIME_NOT_CONFIGURED');};
const config=readWorkerApiConfig(env as Record<string,unknown>);
function createRuntime(){
  let initialization:InitializationStage=config?'credentialInitialization':'configuration';
  if(config){try{
   const identity=createIdentityRuntime(config);
   initialization='httpAdapter';
   const checkout=reviewedAnnualCheckout(env as Parameters<typeof reviewedAnnualCheckout>[0]);
   const server=createApp(config,fetch,undefined,undefined,identity,undefined,checkout);
   return {server,identity,active:true,initialization:'initialized' as const};
  }catch(error){if(error instanceof CredentialInitializationError)initialization=error.stage;/* Never log key or provider configuration. */}}
  const identity=createIdentityRuntime(undefined,unavailableFetch);
  return {server:createApp(undefined,unavailableFetch,undefined,undefined,identity),identity,active:false,initialization};
}
const {server,identity,active,initialization}=createRuntime();
const handler=httpServerHandler(server);
// Internal raw base dispatch for the separately composed canonical entry.
// Public callers still enter the exact existing direct API policy.
export function compatibilityBaseDispatch(bindings:unknown,ctx:unknown){
 if(!active||!config)return undefined;
 const frontend=config.allowedOrigin!;
 return async(r:Request)=>guardStorageFreeCapabilityResponse(r,frontend,await handler.fetch(r,bindings,ctx));
}

const response=(status:number,error:string)=>Response.json({error},{status,headers:{'cache-control':'no-store','x-content-type-options':'nosniff'}});
export default {
 async fetch(request:Request,bindings:unknown,ctx:unknown):Promise<Response>{
  const url=new URL(request.url),path=url.pathname;
  if(path===paymongoPath)return receivePaymongo(request,bindings);
  if(request.headers.has('expect')||request.headers.has('content-encoding')||(request.headers.has('transfer-encoding')&&!(active&&config&&request.method==='POST'&&(['/api/v1/auth/sign-in','/api/v1/auth/sign-out'].includes(path)||deviceAction(path)||emailAccountRoute(path,bindings as Record<string,unknown>)||organizationMethods(path)?.includes('POST')||groupRoute(path)?.methods.includes('POST')||dataRoute(path)?.methods.includes('POST')||attachmentPlanningMethods(path)?.includes('POST')))))return response(400,'INVALID_REQUEST');
  if(path!=='/health'&&path!=='/ready'&&path!=='/api/v1'&&!path.startsWith('/api/v1/'))return response(404,'NOT_FOUND');
  // This boundary applies even if the base runtime is unconfigured. Never
  // forward private storage requests to the compatibility handler.
  const frontend=config?.allowedOrigin??'https://talaworks.ceintelly.com';
  const denied=denyUnactivatedStorage(request,frontend);
  if(denied)return denied;
  const base=async(r:Request)=>guardStorageFreeCapabilityResponse(r,frontend,await handler.fetch(r,bindings,ctx));
  // A valid operator proof can diagnose readiness even when credential initialization failed.
  const runtimeBindings=bindings as Record<string,unknown>;
  if(path==='/api/v1/_operator/worker-check'&&runtimeBindings.TALAWORKS_WORKER_API_REVIEWED==='true'){
   return dispatchDirectApi(request,runtimeBindings,'https://talaworks.ceintelly.com',base,path=>nativeIdentityProbe(path,identity,initialization));
  }
  if(active&&config)return dispatchDirectApi(request,runtimeBindings,config.allowedOrigin!,base,undefined,identity);
  return base(request);
 }
};

export {AnnualCheckoutReader} from './annual-checkout-reader.mjs';
