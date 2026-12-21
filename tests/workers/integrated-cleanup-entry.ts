// CI-only private cleanup fixture. Not part of the application entrypoint.
import {createHttpCleanupRuntime,type HttpCleanupRuntimeConfig} from '../../src/storage/http-cleanup-runtime.ts';
import {env} from 'cloudflare:workers';
const cfg=JSON.parse(String((env as Record<string,unknown>).INTEGRATED_CLEANUP_FIXTURE)) as HttpCleanupRuntimeConfig;
const runtime=createHttpCleanupRuntime(cfg)!;
export default {
 async fetch(_request:Request){
  try{
   // Fixed synthetic reservation, not a caller-selected cleanup endpoint.
   const result=cfg.review.multipart===true?await runtime.multipart!('10000000-0000-4000-8000-000000000015'):await runtime.applicant!('10000000-0000-4000-8000-000000000007');
   return Response.json(result,{headers:{'cache-control':'no-store'}});
  }catch{return Response.json({error:'HTTP_CLEANUP_RUNTIME_UNCONFIRMED'},{status:503,headers:{'cache-control':'no-store'}});}
 }
};
