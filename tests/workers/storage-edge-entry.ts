// CI-only edge harness, excluded from the production bundle. No provider I/O.
import {createStorageEdgeDispatcher} from '../../src/workers/storage-edge-policy.ts';
const actor={principalId:'10000000-0000-4000-8000-000000000001',sessionId:'10000000-0000-4000-8000-000000000002'};
export default {
 async fetch(request:Request,env:Record<string,unknown>){
  const c=JSON.parse(String(env.STORAGE_FIXTURE_CAPS));
  const dispatch=createStorageEdgeDispatcher('https://app.example.test',c,async token=>{
   if(token!=='fixture-user-token-000000000000')throw Error('denied');
   return actor;
  },async r=>{
   const bytes=new Uint8Array(await r.arrayBuffer());
   return Response.json({method:r.method,query:new URL(r.url).search,length:r.headers.get('content-length'),bytes:bytes.length,revision:r.headers.get('x-talaworks-draft-revision'),caseRevision:r.headers.get('x-talaworks-case-revision'),part:r.headers.get('x-talaworks-part-number'),forwarded:r.headers.get('x-private-fixture')},{headers:{'x-private-fixture':'must-not-escape','set-cookie':'fixture=private'}});
  });
  return dispatch(request,env);
 }
};
