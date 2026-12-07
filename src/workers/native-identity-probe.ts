import type {IdentityRuntime} from '../http/identity-runtime.ts';
import {ApiError} from '../http/gateway.ts';

// Fixed probe operations, not a general request router. No synthetic Node
// HTTP requests and no response payloads, credentials, or provider details.
export async function nativeIdentityProbe(path:string,runtime:IdentityRuntime):Promise<Response>{
 const status=(code:number)=>new Response(null,{status:code,headers:{'cache-control':'no-store'}});
 try{
  if(path==='/health')return status(200);
  const {gateway,credentials}=runtime;
  if(!gateway||!credentials)return status(503);
  if(path==='/ready')return status(await gateway.ready()?200:503);
  if(path==='/api/v1/auth/options')return status(200);
  if(path==='/api/v1/auth/encryption-key'){await credentials.issue();return status(200);}
  return status(404);
 }catch(error){return status(error instanceof ApiError&&[400,401,403,429,503].includes(error.status)?error.status:503);}
}
