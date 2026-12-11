// Inactive billing edge candidate. Not mounted by canonical or compatibility
// entrypoints. The future composition must provide real distributed admission.
import {API_ORIGIN} from './direct-api-policy.ts';
import {collectStorageResponse} from './storage-response.ts';
import {billingRoute,billingInvoiceId,BILLING_CONTRACT_VERSION,BILLING_MAX_JSON_BYTES,BILLING_MAX_WEBHOOK_BYTES,BILLING_STATUS_VALUES,type BillingRoute} from './billing-routes.ts';

type Action='status'|'create'|'resume'|'reconcile';
type Admission=(input:Readonly<{kind:'user'|'provider';action:BillingRoute['action'];edgeIp:string;signal:AbortSignal}>)=>Promise<'allowed'|'limited'|'unavailable'>;
type UserOperation=(token:string,invoiceId:string,signal:AbortSignal)=>Promise<unknown>;
type Ports=Readonly<{status:UserOperation;create:UserOperation;resume:UserOperation;reconcile:UserOperation;webhook:(request:Request)=>Promise<Response>;admit:Admission}>;
const frontend='https://talaworks.ceintelly.com';
const bearer=/^Bearer [A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/;
const maxLocalRequests=8;
const maxLocalWebhookRequests=2;
const fail=():never=>{throw Error('BILLING_EDGE_UNAVAILABLE');};
function object(v:unknown):Record<string,unknown>{
 if(!v||typeof v!=='object'||Array.isArray(v))return fail();
 return v as Record<string,unknown>;
}
function cleanUuid(v:unknown):v is string{return typeof v==='string'&&v.length===36&&billingInvoiceId.test(v);}
function projectResult(value:unknown,action:Action,invoiceId:string){
 const v=object(value);
 if(v.invoiceId!==invoiceId)return fail();
 if(action==='create'||action==='resume'){
  if(v.status!=='checkout-created'||typeof v.checkoutUrl!=='string'||v.checkoutUrl.length>4096||/[\s\x00-\x1f\x7f]/.test(v.checkoutUrl))return fail();
  const url=new URL(v.checkoutUrl);
  if(url.origin!=='https://checkout.paymongo.com'||url.username||url.password||url.pathname==='/'||url.href!==v.checkoutUrl)return fail();
  return {invoiceId,status:'checkout-created',checkoutUrl:v.checkoutUrl};
 }
 if(v.currency!=='PHP'||typeof v.payableMinor!=='number'||!Number.isSafeInteger(v.payableMinor)||v.payableMinor<1||!BILLING_STATUS_VALUES.some(s=>s===v.status))return fail();
 return {invoiceId,currency:'PHP',payableMinor:v.payableMinor,status:v.status};
}
function bodyLength(request:Request,max:number){
 const raw=request.headers.get('content-length');
 if(raw===null)return null;
 if(!/^(0|[1-9][0-9]{0,8})$/.test(raw)||Number(raw)>max)return -1;
 return Number(raw);
}
function mediaType(request:Request){return request.headers.get('content-type')?.split(';')[0].trim().toLowerCase();}
export function createBillingEdgeDispatcher(ports:Ports){
 if(!ports||(['status','create','resume','reconcile','webhook','admit'] as const).some(k=>typeof ports[k]!=='function'))return fail();
 const handlers=Object.freeze({...ports});
 let active=0,webhooks=0;
 return async(request:Request):Promise<Response>=>{
  const url=new URL(request.url),route=billingRoute(url.pathname),origin=request.headers.get('origin');
  const h=new Headers({'cache-control':'no-store','x-content-type-options':'nosniff'});
  if(route?.kind==='user'&&origin===frontend){h.set('access-control-allow-origin',frontend);h.set('vary','Origin');}
  const error=(status:number,code:string)=>Response.json({error:code},{status,headers:h});
  const unavailable=()=>error(503,'SERVICE_UNAVAILABLE');
  let entered=false,providerEntered=false;
  try{
   if(url.origin!==API_ORIGIN||!route)return unavailable();
   if(url.search||url.hash||request.headers.has('expect')||request.headers.has('content-encoding')||request.headers.has('transfer-encoding'))return error(400,'INVALID_REQUEST');
   const provider=route.kind==='provider';
   if(provider&&(origin!==null||request.headers.has('authorization')||request.headers.has('cookie')||request.headers.has('x-talaworks-contract')))return error(403,'ACCESS_DENIED');
   if(!provider&&origin!==frontend)return error(403,'ACCESS_DENIED');
   if(request.method==='OPTIONS'){
    if(provider||request.headers.get('access-control-request-method')!==route.method||request.body)return error(403,'ACCESS_DENIED');
    const allowed=route.method==='GET'?['authorization','x-talaworks-contract']:['authorization','content-type','x-talaworks-contract'];
    const requested=(request.headers.get('access-control-request-headers')??'').split(',').map(x=>x.trim().toLowerCase()).filter(Boolean);
    if(requested.some(x=>!allowed.includes(x)))return error(403,'ACCESS_DENIED');
    h.set('access-control-allow-methods',route.method);h.set('access-control-allow-headers',allowed.join(', '));
    h.set('vary','Origin, Access-Control-Request-Method, Access-Control-Request-Headers');
    return new Response(null,{status:204,headers:h});
   }
   if(request.method!==route.method)return error(405,'METHOD_NOT_ALLOWED');
   const auth=request.headers.get('authorization')??'';
   if(!provider&&(!bearer.test(auth)||auth.length>8200))return error(401,'SIGN_IN_REQUIRED');
   if(!provider&&request.headers.get('x-talaworks-contract')!==BILLING_CONTRACT_VERSION)return error(400,'INVALID_REQUEST');
   if(!provider&&request.headers.has('cookie'))return error(400,'INVALID_REQUEST');
   const max=provider?BILLING_MAX_WEBHOOK_BYTES:route.method==='POST'?BILLING_MAX_JSON_BYTES:0;
   const length=bodyLength(request,max);
   if(length===-1)return error(400,'INVALID_REQUEST');
   if(route.method==='GET'&&(request.body||length!==null&&length!==0))return error(400,'INVALID_REQUEST');
   if(route.method==='POST'&&(mediaType(request)!=='application/json'||length===0||!request.body))return error(415,'JSON_REQUIRED');
   if(provider){
    const sig=request.headers.get('paymongo-signature');
    if(!sig||sig.length>256)return error(400,'INVALID_REQUEST');
   }
   const edgeIp=request.headers.get('cf-connecting-ip');
   if(!edgeIp||edgeIp.length>45||! /^[0-9a-fA-F:.]+$/.test(edgeIp))return unavailable();
   if(active>=maxLocalRequests||provider&&webhooks>=maxLocalWebhookRequests)return error(429,'TRY_AGAIN_LATER');
   active++;entered=true;if(provider){webhooks++;providerEntered=true;}
   const signal=AbortSignal.any([request.signal,AbortSignal.timeout(provider?30000:90000)]);
   const admitted=await handlers.admit(Object.freeze({kind:route.kind,action:route.action,edgeIp,signal}));
   if(signal.aborted||admitted==='unavailable')return unavailable();
   if(admitted==='limited')return error(429,'RATE_LIMITED');
   if(admitted!=='allowed')return unavailable();
   if(route.kind==='provider'){
    // The downstream handler authenticates the original bytes. No JSON
    // parsing, normalization, or browser headers added on this path.
    const response=await handlers.webhook(new Request(request,{signal}));
    if(![200,400,429,503].includes(response.status)||response.headers.get('content-type')?.split(';')[0].trim().toLowerCase()!=='application/json'||response.headers.has('content-encoding')){void response.body?.cancel().catch(()=>{});return unavailable();}
    const result=object(JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(await collectStorageResponse(response,1024,null,signal))));
    if(result.accepted!==(response.status===200))return unavailable();
    return Response.json({accepted:result.accepted},{status:response.status,headers:h});
   }
   let invoiceId:string;
   if(route.action==='status')invoiceId=route.invoiceId;
   else{
    let body:Record<string,unknown>;
    try{
     const bytes=await collectStorageResponse(new Response(request.body),BILLING_MAX_JSON_BYTES,length,signal);
     // The only permitted request body is a single invoice UUID. Match the
     // literal shape to reject duplicate JSON members or additional fields.
     const raw=new TextDecoder('utf-8',{fatal:true}).decode(bytes);
     if(!/^\s*\{\s*"invoiceId"\s*:\s*"[0-9a-f-]{36}"\s*\}\s*$/.test(raw))return error(400,'INVALID_REQUEST');
     body=object(JSON.parse(raw));
    }catch{return error(400,'INVALID_REQUEST');}
    if(!cleanUuid(body.invoiceId))return error(400,'INVALID_REQUEST');
    invoiceId=body.invoiceId;
   }
   const result=await handlers[route.action](auth.slice(7),invoiceId,signal);
   if(signal.aborted)return unavailable();
   return Response.json(projectResult(result,route.action,invoiceId),{headers:h});
  }catch{return unavailable();}
  finally{if(providerEntered)webhooks--;if(entered)active--;}
 };
}
