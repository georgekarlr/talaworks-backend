// Bounded response collection holds the edge admission slot until the
// internal bridge finishes. Abort stalled streams without a background retry.
export class ApiError extends Error {
  status;
  code;
  constructor(status, code) {
    super(code); this.status = status; this.code = code;
  }
}
const fail=()=>{throw new ApiError(503,'SERVICE_UNAVAILABLE');};
export const MAX_STORAGE_JSON_RESPONSE=256*1024;
export async function collectStorageResponse(response,max,exact,signal){
 if(!Number.isSafeInteger(max)||max<0||exact!==null&&(!Number.isSafeInteger(exact)||exact<0||exact>max)||signal.aborted){void response.body?.cancel().catch(()=>{});return fail();}
 if(!response.body){if(exact===null||exact===0)return new Uint8Array();return fail();}
 const reader=response.body.getReader(),bytes=new Uint8Array(exact??max);let used=0,complete=false;
 let rejectAbort=()=>{};
 const abort=new Promise((_,reject)=>{rejectAbort=()=>reject(new ApiError(503,'SERVICE_UNAVAILABLE'));});
 signal.addEventListener('abort',rejectAbort,{once:true});
 try{
  if(signal.aborted)return fail();
  for(let n=0;n<65536;n++){
   const chunk=await Promise.race([reader.read(),abort]);
   if(chunk.done){complete=true;break;}
   if(chunk.value.byteLength>bytes.length-used)return fail();
   bytes.set(chunk.value,used);used+=chunk.value.byteLength;
  }
  if(!complete||signal.aborted||exact!==null&&used!==exact)return fail();
  return used===bytes.length?bytes:bytes.slice(0,used);
 }finally{
  signal.removeEventListener('abort',rejectAbort);
  if(!complete)void reader.cancel().catch(()=>{});
  reader.releaseLock();
 }
}
