import {activeStorageBase} from '../billing/storage-order.ts';
import {ownerService} from '../billing/annual-owner.ts';
import {checkoutCommand} from '../http/annual-checkout.ts';
import {ApiError,createGateway} from '../http/gateway.ts';
import {dispatchDirectApi} from './direct-api-policy.ts';
import {readWorkerApiConfig} from './api-config.ts';

type Env=Record<string,unknown>&Parameters<typeof ownerService>[0];
const route=/^\/api\/v1\/organizations\/([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})\/(annual-checkout|annual-payment)$/;
export function availableOwnerService(env:Record<string,unknown>,http=fetch){
 if(env.TALAWORKS_ANNUAL_CHECKOUT_REVIEWED!=='true'||env.TALAWORKS_WORKER_API_REVIEWED!=='true'||
    env.TALAWORKS_WORKER_PUBLIC_API_REVIEWED!=='true'||env.TALAWORKS_WORKER_ORGANIZATION_REVIEWED!=='true')return;
 try{return ownerService(env as Env,http);}catch{return;}
}

// A narrow adapter for the already-deployed HTTP module. Unrelated requests
// and closed checkout use the original handler without altering the response.
export function annualOwnerEdge(request:Request,env:Record<string,unknown>,http=fetch){
 const match=route.exec(new URL(request.url).pathname);
 if(!match)return;
 const service=availableOwnerService(env,http);
 if(!service)return;
 const config=readWorkerApiConfig(env);
 if(!config?.allowedOrigin)return;
 const frontend=config.allowedOrigin,org=match[1];
 const gateway=createGateway(config,http);
 return dispatchDirectApi(request,env,frontend,async req=>{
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
 });
}
