const contract='2026-11-30.v1';
const profile={
 path:'/api/v1/citizen-profile',rateKey:'citizen-profile:',maxBytes:49152,
 actions:['read','save'],rpc:'tw_citizen_profile_v1',
 valid:data=>typeof data.owner==='string'&&Number.isInteger(data.revision)&&Array.isArray(data.businesses)
};
export const profileRequest=(request,env,http=fetch)=>accountRequest(profile,request,env,http);

const staffProfile={
 path:'/api/v1/organization-staff',rateKey:'organization-staff:',maxBytes:5200,
 actions:['read','save'],rpc:'tw_organization_staff_v1',
 valid:(data,input)=>data.organizationId===input.organizationId&&data.staff===input.staff&&
  Number.isSafeInteger(data.revision)&&typeof data.canEdit==='boolean'&&
  Object.keys(data).every(k=>['organizationId','staff','revision','canEdit','details'].includes(k))&&
  (data.details===null||typeof data.details==='object'&&Object.keys(data.details).every(k=>
   ['fullName','position','department','employeeId','email','showName','showId','showEmail'].includes(k)))
};
export const staffProfileRequest=(request,env,http=fetch)=>accountRequest(staffProfile,request,env,http);

async function parse(request,maxBytes){
 if(!request.body||request.headers.has('content-encoding')||Number(request.headers.get('content-length'))>maxBytes||
   request.headers.get('content-type')?.split(';')[0].trim().toLowerCase()!=='application/json')return;
 const reader=request.body.getReader(),buffer=new Uint8Array(maxBytes);
 let offset=0;
 try{
  while(true){
   const {done,value}=await reader.read();
   if(done)break;
   if(offset+value.length>maxBytes){void reader.cancel().catch(()=>{});return;}
   buffer.set(value,offset);offset+=value.length;
  }
  return JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(buffer.subarray(0,offset)));
 }catch{return;}
}

export async function accountRequest(route,request,env,http){
 const origin=request.headers.get('origin'),url=new URL(request.url);
 const headers=new Headers({'cache-control':'no-store',vary:'Origin','x-content-type-options':'nosniff'});
 const error=(status,code)=>Response.json({error:code},{status,headers});
 const unavailable=()=>error(503,'SERVICE_UNAVAILABLE');
 if(url.origin!=='https://talaworks-api.ceintelly.com'||url.search||url.pathname!==route.path||
  !origin||origin!==env.FRONTEND_ORIGIN)return error(403,'ACCESS_DENIED');
 headers.set('access-control-allow-origin',origin);
 if(request.method==='OPTIONS'&&request.headers.get('access-control-request-method')==='POST'){
  headers.set('access-control-allow-methods','POST');
  headers.set('access-control-allow-headers','authorization,content-type,x-talaworks-contract');
  return new Response(null,{status:204,headers});
 }
 if(request.method!=='POST')return error(405,'METHOD_NOT_ALLOWED');
 if(request.headers.get('x-talaworks-contract')!==contract)return error(400,'INVALID_REQUEST');
 const token=request.headers.get('authorization');
 if(token!==null&&!/^Bearer [A-Za-z0-9_.-]{20,8192}$/.test(token))return error(401,'SIGN_IN_REQUIRED');
 const ip=request.headers.get('cf-connecting-ip');
 if(!ip||!/^https:\/\/[a-z0-9]+\.supabase\.co$/.test(env.SUPABASE_URL)||!env.SUPABASE_PUBLISHABLE_KEY?.startsWith('sb_publishable_')||
   [env.TALAWORKS_WORKER_API_REVIEWED,env.TALAWORKS_WORKER_PUBLIC_API_REVIEWED,env.TALAWORKS_WORKER_GROUP_DIRECTORY_REVIEWED,
    env.TALAWORKS_WORKER_DATA_INTAKE_REVIEWED].some(v=>v!=='true'))return unavailable();
 try{
  if(!(await env.TALAWORKS_AUTH_RATE_LIMITER.limit({key:route.rateKey+ip})).success)return error(429,'TRY_AGAIN_LATER');
  const body=await parse(request,route.maxBytes);
  if(!body||!route.actions.includes(body.action))return error(400,'INVALID_REQUEST');
  if(!token&&(!route.anonymousRpc||body.action!==route.publicAction))return error(401,'SIGN_IN_REQUIRED');
  const rpc=token?route.rpc:route.anonymousRpc;
  const res=await http(env.SUPABASE_URL+'/rest/v1/rpc/'+rpc,{
   method:'POST',redirect:'manual',cache:'no-store',signal:AbortSignal.timeout(10000),
   headers:{apikey:env.SUPABASE_PUBLISHABLE_KEY,'content-type':'application/json',...(token?{authorization:token}:{})},
   body:JSON.stringify({p_input:body})
  });
  const data=await res.json().catch(()=>null);
  if(!res.ok){
   if(res.status===401)return error(401,'SIGN_IN_REQUIRED');
   if(res.status===403||data?.code==='42501')return error(403,'ACCESS_DENIED');
   if(['40001','23514','23505'].includes(data?.code))return error(409,'CONFLICT_REFRESH_AND_RETRY');
   if(/^22/.test(data?.code))return error(400,'INVALID_REQUEST');
   return unavailable();
  }
  if(!data||typeof data!=='object')return unavailable();
  if(!route.valid(data,body))return unavailable();
  return Response.json(data,{headers});
 }catch{return unavailable();}
}
