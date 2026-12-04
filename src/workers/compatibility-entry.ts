// Cloudflare Worker compatibility candidate. Deliberately no gateway, storage,
// database, secrets or Linux entrypoint. Do not route live traffic here yet.
import {httpServerHandler} from 'cloudflare:node';
import {createApp} from '../http/app.ts';
const server=createApp(undefined,async()=>{throw Error('WORKER_RUNTIME_NOT_CONFIGURED');});
const handler=httpServerHandler(server);
export default {
 async fetch(request:Request,env:unknown,ctx:unknown):Promise<Response>{
  const path=new URL(request.url).pathname;
  if(request.headers.has('expect')||request.headers.has('transfer-encoding')||request.headers.has('content-encoding')){
   return Response.json({error:'INVALID_REQUEST'},{status:400,headers:{'cache-control':'no-store','x-content-type-options':'nosniff'}});
  }
  if(path!=='/health'&&path!=='/ready'&&path!=='/api/v1'&&!path.startsWith('/api/v1/')){
   return Response.json({error:'NOT_FOUND'},{status:404,headers:{'cache-control':'no-store','x-content-type-options':'nosniff'}});
  }
  // Request remains owned by this invocation. No I/O is retained between calls.
  return handler.fetch(request,env,ctx);
 }
};
