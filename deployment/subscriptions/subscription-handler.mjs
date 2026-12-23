import {privateOwnerFiles} from '../../src/workers/private-owner-files.ts';
import {managedKeyStatus} from '../../src/workers/managed-key-status.ts';
import {normalizeIdentityPost} from '../../src/workers/json-request.ts';

// No privileged database key. Postgres resolves and authorizes the session on every request.
export function subscriptionHandler(original,http=fetch){
 return async(request,env,ctx)=>{
  const url=new URL(request.url);
  if(url.pathname==='/api/v1/private-owner-files')return privateOwnerFiles(request,env,http);
  const ownerFiles=url.pathname==='/api/v1/owner-storage';
  if(!ownerFiles&&url.pathname!=='/api/v1/subscription-admin')return original.fetch(request,env,ctx);
  const origin=request.headers.get('origin');
  const headers=new Headers({'cache-control':'no-store','vary':'Origin','x-content-type-options':'nosniff'});
  const error=(status,code)=>Response.json({error:code},{status,headers});
  const unavailable=()=>error(503,'SERVICE_UNAVAILABLE');
  if(!origin||origin!==env.FRONTEND_ORIGIN||url.search||url.origin!=='https://talaworks-api.ceintelly.com')return error(403,'ACCESS_DENIED');
  headers.set('access-control-allow-origin',origin);
  if(env.TALAWORKS_WORKER_PUBLIC_API_REVIEWED!=='true'||env.TALAWORKS_SUBSCRIPTION_ADMIN_REVIEWED!=='true')return unavailable();
  if(request.method==='OPTIONS'){
   if(request.headers.get('access-control-request-method')!=='POST')return error(405,'METHOD_NOT_ALLOWED');
   headers.set('access-control-allow-methods','POST');
   headers.set('access-control-allow-headers','authorization,content-type,x-talaworks-contract');
   return new Response(null,{status:204,headers});
  }
  if(request.method!=='POST')return error(405,'METHOD_NOT_ALLOWED');
  const bearer=request.headers.get('authorization');
  if(!bearer||!/^Bearer [A-Za-z0-9_.-]{20,8192}$/.test(bearer))return error(401,'SIGN_IN_REQUIRED');
  if(request.headers.get('x-talaworks-contract')!=='2026-11-30.v1')return error(400,'INVALID_REQUEST');
  try{
   if(!/^https:\/\/[a-z0-9]+\.supabase\.co$/.test(env.SUPABASE_URL)||!env.SUPABASE_PUBLISHABLE_KEY?.startsWith('sb_publishable_'))return unavailable();
   const ip=request.headers.get('cf-connecting-ip');
   if(!ip||!env.TALAWORKS_AUTH_RATE_LIMITER)return unavailable();
   const limit=await env.TALAWORKS_AUTH_RATE_LIMITER.limit({key:'subscription-admin:'+ip});
   if(!limit.success)return error(429,'TRY_AGAIN_LATER');
   const normalized=await normalizeIdentityPost(request);
   if('status' in normalized)return error(normalized.status,normalized.code);
   const input=await normalized.request.json().catch(()=>null);
   const checkKey=!ownerFiles&&input?.action==='storageAccess'&&Object.keys(input).length===1;
   const actions=ownerFiles?['list','request']:['access','list','activate','configure'];
   if(!checkKey&&!actions.includes(input?.action))return error(400,'INVALID_REQUEST');
   const endpoint=ownerFiles?'/rest/v1/rpc/tw_owner_file_cleanup':'/rest/v1/rpc/tw_c2_subscription_admin';
   const r=await http(env.SUPABASE_URL+endpoint,{
    method:'POST',redirect:'manual',cache:'no-store',signal:AbortSignal.timeout(10000),
    headers:{authorization:bearer,apikey:env.SUPABASE_PUBLISHABLE_KEY,'content-type':'application/json'},
    body:JSON.stringify({p_input:checkKey?{action:'access'}:input})
   });
   // Match the pinned Worker transport. Never follow a redirect with credentials.
   if(r.status>=300&&r.status<400){
    await r.body?.cancel().catch(()=>{});
    return unavailable();
   }
   if(!r.ok){
    const code=(await r.json().catch(()=>null))?.code;
    if(r.status===401)return error(401,'SIGN_IN_REQUIRED');
    if(r.status===403||code==='42501')return error(403,'ACCESS_DENIED');
    if(['40001','23505','23514'].includes(code))return error(409,'CONFLICT_REFRESH_AND_RETRY');
    if(['22023','22P02'].includes(code))return error(400,'INVALID_REQUEST');
    return unavailable();
   }
   const result=await r.json();
   if(!result||typeof result!=='object'||Array.isArray(result))return unavailable();
   if(checkKey){
    if(result.superadmin!==true)return error(403,'ACCESS_DENIED');
    return Response.json(await managedKeyStatus(env,http),{headers});
   }
   return Response.json(result,{headers});
  }catch{return unavailable();}
 };
}
