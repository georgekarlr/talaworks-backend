// Offline fixture only. Never deploy this module.
import {activeStorageBase} from '../../src/billing/storage-order.ts';
import {ownerService} from '../../src/billing/annual-owner.ts';
import {checkoutCommand} from '../../src/http/annual-checkout.ts';
import {ApiError,createGateway} from '../../src/http/gateway.ts';
import {readWorkerApiConfig} from '../../src/workers/api-config.ts';

type Env=Record<string,unknown>&Parameters<typeof ownerService>[0];
const route=/^\/api\/v1\/organizations\/([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})\/(annual-checkout|annual-payment)$/;
export function availableOwnerService(env:Record<string,unknown>,http:typeof fetch){
 if(env.TALAWORKS_ANNUAL_CHECKOUT_REVIEWED!=='true'||env.TALAWORKS_WORKER_API_REVIEWED!=='true'||
    env.TALAWORKS_WORKER_PUBLIC_API_REVIEWED!=='true'||env.TALAWORKS_WORKER_ORGANIZATION_REVIEWED!=='true')return;
 try{return ownerService(env as Env,http);}catch{return;}
}

// Exercise the historical contract in memory without registering a Worker route.
export function annualOwnerEdge(request:Request,env:Record<string,unknown>,http:typeof fetch){
 const match=route.exec(new URL(request.url).pathname);
 if(!match)return;
 const service=availableOwnerService(env,http);
 if(!service)return;
 const config=readWorkerApiConfig(env);
 if(!config?.allowedOrigin)return;
 const frontend=config.allowedOrigin,org=match[1];
 const gateway=createGateway(config,http);
 if(request.headers.get('origin')!==frontend)return Promise.resolve(new Response(null,{status:403}));
 return (async (req:Request)=>{
   const headers={'cache-control':'no-store','x-content-type-options':'nosniff','access-control-allow-origin':frontend,'vary':'Origin'};
   try{
     const auth=req.headers.get('authorization')??'';
     if(!/^Bearer [A-Za-z0-9._~-]{20,8192}$/.test(auth))throw new ApiError(401,'SIGN_IN_REQUIRED');
     const token=auth.slice(7);
     if(match[2]==='annual-payment'){
       const status=await gateway.rpc('tw_c2_annual_payment_status',token,{p_org:org});
       if(status?.organizationId!==org||status.currency!=='PHP')throw new ApiError(403,'ACCESS_DENIED');
       const {storageOffer,...summary}=status;
       const available=!status.paymentReview&&service.storageAvailable&&storageOffer?{storageOffer}:{};
       const canCheckout=!status.paymentReview&&(!status.pending?.storage||(service.storageAvailable===true&&activeStorageBase(status)));
       return Response.json({...summary,...available,checkoutAvailable:canCheckout},{headers});
     }
     if(req.method!=='POST'||req.headers.get('origin')!==frontend||
        req.headers.get('x-talaworks-contract')!=='2026-11-30.v1')throw new ApiError(400,'INVALID_REQUEST');
     const body=await req.json().catch(()=>null);
     if(!body||typeof body!=='object'||Array.isArray(body))throw new ApiError(400,'INVALID_REQUEST');
     const signal=AbortSignal.any([request.signal,AbortSignal.timeout(45000)]);
     return Response.json(await checkoutCommand(service,gateway,token,org,body as Record<string,unknown>,signal),{headers});
   }catch(e){
     const error=e instanceof ApiError?e:new ApiError(503,'SERVICE_UNAVAILABLE');
     return Response.json({error:error.code},{status:error.status,headers});
   }
 })(request);
}
