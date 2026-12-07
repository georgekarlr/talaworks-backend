// The edge has already parsed HTTP framing. Never pass hop-by-hop headers or
// an unbounded request stream to the Node adapter.
export const MAX_IDENTITY_BODY=16384;
type Result={request:Request}|{status:400|413|415;code:string};
export async function normalizeIdentityPost(request:Request):Promise<Result>{
 const invalid={status:400,code:'INVALID_REQUEST'} as const;
 const large={status:413,code:'REQUEST_TOO_LARGE'} as const;
 if(request.headers.has('expect')||request.headers.has('content-encoding'))return invalid;
 const length=request.headers.get('content-length'),transfer=request.headers.get('transfer-encoding');
 if(transfer!==null&&(transfer.toLowerCase()!=='chunked'||length!==null))return invalid;
 if(length!==null&&!/^(0|[1-9][0-9]*)$/.test(length))return invalid;
 if(length!==null&&Number(length)>MAX_IDENTITY_BODY)return large;
 const type=request.headers.get('content-type')?.split(';')[0].trim().toLowerCase();
 if(type!=='application/json')return {status:415,code:'JSON_REQUIRED'};
 const bytes=new Uint8Array(MAX_IDENTITY_BODY);let size=0;
 if(request.body){
  const reader=request.body.getReader();
  try{
   while(true){
    const {done,value}=await reader.read();
    if(done)break;
    if(value.byteLength>MAX_IDENTITY_BODY-size){void reader.cancel().catch(()=>{});return large;}
    bytes.set(value,size);size+=value.byteLength;
   }
  }catch{return invalid;}finally{reader.releaseLock();}
 }
 if(length!==null&&Number(length)!==size)return invalid;
 const headers=new Headers();
 for(const name of ['authorization','content-type','origin','x-talaworks-contract']){
  const value=request.headers.get(name);if(value!==null)headers.set(name,value);
 }
 headers.set('content-length',String(size));
 return {request:new Request(request.url,{method:'POST',headers,body:bytes.slice(0,size),redirect:'manual'})};
}
