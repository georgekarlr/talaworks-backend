// Private API-only Worker candidate. No storage service, SQL pool or Linux entrypoint.
import {httpServerHandler} from 'cloudflare:node';
import {env} from 'cloudflare:workers';
import {createApp} from '../http/app.ts';
import {readWorkerApiConfig} from './api-config.ts';
const unavailableFetch:typeof fetch=async()=>{throw Error('WORKER_RUNTIME_NOT_CONFIGURED');};
const config=readWorkerApiConfig(env as Record<string,unknown>);
function createRuntime(){
  if(config){try{return {server:createApp(config),active:true};}catch{/* Fail closed; do not log key or provider configuration. */}}
  return {server:createApp(undefined,unavailableFetch),active:false};
}
const {server,active}=createRuntime();
const handler=httpServerHandler(server);
const response=(status:number,error:string)=>Response.json({error},{status,headers:{'cache-control':'no-store','x-content-type-options':'nosniff'}});
const identityRoutes=new Set(['/health','/ready','/api/v1/health','/api/v1/auth/options','/api/v1/auth/encryption-key','/api/v1/auth/sign-in','/api/v1/auth/session','/api/v1/auth/sign-out','/api/v1/capabilities']);
export default {
 async fetch(request:Request,bindings:unknown,ctx:unknown):Promise<Response>{
  const url=new URL(request.url),path=url.pathname;
  if(request.headers.has('expect')||request.headers.has('transfer-encoding')||request.headers.has('content-encoding'))return response(400,'INVALID_REQUEST');
  if(path!=='/health'&&path!=='/ready'&&path!=='/api/v1'&&!path.startsWith('/api/v1/'))return response(404,'NOT_FOUND');
  if(active&&!identityRoutes.has(path))return response(503,'SERVICE_UNAVAILABLE');
  if(active&&url.search)return response(400,'INVALID_REQUEST');
  return handler.fetch(request,bindings,ctx);
 }
};
