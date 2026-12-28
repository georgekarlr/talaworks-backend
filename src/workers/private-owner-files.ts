import {b2OwnerProvider,ownerFileCommand} from '../http/private-owner-files.ts';
type Env=Record<string,string>&{TALAWORKS_STORAGE_RATE_LIMITER:{limit(x:{key:string}):Promise<{success:boolean}>}};
export async function privateOwnerFiles(request:Request,env:Env,http=fetch){
 const headers=new Headers({'cache-control':'no-store',vary:'Origin','x-content-type-options':'nosniff'});
 const error=(status:number,code:string)=>Response.json({error:code},{status,headers});
 const url=new URL(request.url),origin=request.headers.get('origin');
 if(!origin||origin!==env.FRONTEND_ORIGIN||url.origin!=='https://talaworks-api.ceintelly.com'||url.search)return error(403,'ACCESS_DENIED');
 headers.set('access-control-allow-origin',origin);
 if(request.method==='OPTIONS'&&request.headers.get('access-control-request-method')==='POST'){
  headers.set('access-control-allow-methods','POST');
  headers.set('access-control-allow-headers','authorization,content-type,x-talaworks-contract,x-tala-organization,x-tala-format');
  return new Response(null,{status:204,headers});
 }
 if(request.method!=='POST')return error(405,'METHOD_NOT_ALLOWED');
 try{
  const ip=request.headers.get('cf-connecting-ip');
  if(!ip||env.TALAWORKS_WORKER_PUBLIC_API_REVIEWED!=='true')throw Error();
  const token=request.headers.get('authorization');
  if(!token||!/^Bearer [A-Za-z0-9_.-]{20,8192}$/.test(token))return error(401,'SIGN_IN_REQUIRED');
  if(request.headers.get('x-talaworks-contract')!=='2026-11-30.v1')return error(400,'INVALID_REQUEST');
  if(!(await env.TALAWORKS_STORAGE_RATE_LIMITER.limit({key:'owner-files:'+ip})).success)return error(429,'TRY_AGAIN_LATER');
  const {SUPABASE_URL,SUPABASE_PUBLISHABLE_KEY,TALAWORKS_OWNER_FILE_PROOF}=env;
  return await ownerFileCommand(request,{SUPABASE_URL,SUPABASE_PUBLISHABLE_KEY,TALAWORKS_OWNER_FILE_PROOF},
   http,b2OwnerProvider(env,http),headers);
 }catch{return error(503,'SERVICE_UNAVAILABLE');}
}
