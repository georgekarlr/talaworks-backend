// Bounded server-side JSON transport. No credentials, response content,
// caller-controlled deadline or arbitrary provider path in errors.
const fail=():never=>{throw Error('STORAGE_RPC_RESPONSE_UNAVAILABLE');};
const cancel=(body:ReadableStream<Uint8Array>|null)=>{if(body)void body.cancel().catch(()=>{});};
// One deadline covers fetch and consumption, including injected fetchers
// that ignore AbortSignal. Late responses are discarded, never retried.
export function storageJsonRequest(http:typeof fetch,url:string,init:RequestInit,limit:number,signal:AbortSignal):Promise<unknown>{
 return boundedJsonRequest(http,url,init,limit,131072,signal);
}
// Dedicated large owner detail reader; ordinary JSON response ceilings unchanged.
export function workflowOwnerDetailJsonRequest(http:typeof fetch,url:string,init:RequestInit,limit:number,signal:AbortSignal):Promise<unknown>{
 return boundedJsonRequest(http,url,init,limit,1048576,signal);
}
async function boundedJsonRequest(http:typeof fetch,url:string,init:RequestInit,limit:number,ceiling:number,signal:AbortSignal):Promise<unknown>{
 if(signal.aborted)return fail();
 let rejectAbort=()=>{};
 const abort=new Promise<never>((_,reject)=>{rejectAbort=()=>reject(Error('STORAGE_RPC_RESPONSE_UNAVAILABLE'));});
 signal.addEventListener('abort',rejectAbort,{once:true});
 try{
  if(signal.aborted)return fail();
  const pending=Promise.resolve().then(()=>{
   if(signal.aborted)return fail();
   return http(url,{...init,redirect:'manual',cache:'no-store',signal});
  }).then(response=>{if(signal.aborted){cancel(response.body);return fail();}return response;});
  const response=await Promise.race([pending,abort]);
  return await readStorageJson(response,limit,ceiling,signal,abort);
 }catch{return fail();}
 finally{signal.removeEventListener('abort',rejectAbort);}
}
async function readStorageJson(response:Response,limit:number,ceiling:number,signal:AbortSignal,abort:Promise<never>){
 const raw=response.headers.get('content-length');
 const exact=raw===null?null:Number(raw);
 if(signal.aborted||!Number.isSafeInteger(limit)||limit<1||limit>ceiling||!response.ok||!response.body||
  response.headers.get('content-type')?.split(';')[0].trim().toLowerCase()!=='application/json'||
  raw!==null&&(!/^(0|[1-9][0-9]*)$/.test(raw)||!Number.isSafeInteger(exact)||exact!<0||exact!>limit)){
  cancel(response.body);return fail();
 }
 // Retain the existing uncompressed exact-length contract. Allocate only
 // declared bytes when available; otherwise reserve the bounded envelope.
 const reader=response.body.getReader(),bytes=new Uint8Array(exact??limit);let used=0,done=false;
 try{
  for(let chunks=0;chunks<65536;chunks++){
   const chunk=await Promise.race([reader.read(),abort]);
   if(chunk.done){done=true;break;}
   if(chunk.value.byteLength>bytes.length-used)return fail();
   bytes.set(chunk.value,used);used+=chunk.value.byteLength;
  }
  if(!done||signal.aborted||exact!==null&&used!==exact)return fail();
  return JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(bytes.subarray(0,used)));
 }finally{
  if(!done)void reader.cancel().catch(()=>{});
  reader.releaseLock();
 }
}
