import type {NativeTransactions} from './recovery.ts';
import type {Access,Exchange} from './access.ts';
import {openCase,execute,type ResolveNative} from './applications.ts';
import {allows,BridgeError,deny,invalid,object,unauthenticated,uuid,type Database} from './policy.ts';

const headers={'cache-control':'private, no-store','x-content-type-options':'nosniff','referrer-policy':'no-referrer'};
const json=(v:unknown,status=200)=>Response.json(v,{status,headers});
const hidden=()=>json({error:'hidden'},404);
const limit=65536;
export async function readBridgeBody(request:Request){
  if(request.headers.get('content-type')?.split(';')[0].trim()!=='application/json'||!request.body)invalid();
  const reader=request.body.getReader();
  const decoder=new TextDecoder('utf-8',{fatal:true});
  let bytes=0,text='';
  try{
    while(true){
      const {value,done}=await reader.read();
      if(done)break;
      if((bytes+=value.length)>limit){void reader.cancel();throw new BridgeError(413,'too_large');}
      text+=decoder.decode(value,{stream:true});
    }
    return JSON.parse(text+decoder.decode()) as unknown;
  }catch(e){if(e instanceof BridgeError)throw e;return invalid();}
}

export function bridgeFailure(e:unknown){
  if(e instanceof BridgeError)return json({error:e.message},e.status);
  const code=object(e)?e.code:null;
  if(code==='denied')return hidden();
  if(code==='invalid')return json({error:'invalid'},400);
  if(code==='changed')return json({error:'changed'},409);
  if(code==='unconfirmed')return json({error:'unconfirmed'},503);
  return json({error:'unavailable'},503);
}

// This factory is opt-in. It never forwards native tokens or accepts browser cookies.
// The trusted host supplies ingress limits, PostgreSQL and the native principal resolver.
export function createPartnerApi({db,access,resolve,admit,atomic}:{
  atomic?:NativeTransactions;
  db:Database;access:Access;resolve:ResolveNative;admit:(request:Request)=>Promise<boolean>
}){
  return async(request:Request):Promise<Response>=>{
    try{
      const {method,signal}=request;
      const url=new URL(request.url);
      if(url.search||url.hash||!request.url.startsWith(access.base+'/'))return hidden();
      if(!await admit(request))return json({error:'limited'},429);
      const path=request.url.slice(access.base.length);
      if(path==='/exchange'&&method==='POST')return json(await access.exchange(await readBridgeBody(request) as Exchange));
      const token=request.headers.get('authorization')?.match(/^Bearer ([a-zA-Z0-9_-]{43})$/)?.[1];
      if(!token)unauthenticated();
      const d=await access.resolve(token);
      const {organizationId,groupId,role}=d.registration;
      async function recheck(){
        signal.throwIfAborted();
        const current=await access.resolve(token!);
        if(current.grantId!==d.grantId||current.principalId!==d.principalId||
           !d.permissions.every(p=>allows(current,p)))deny();
      }
      if(path==='/session'){
        if(method==='GET')return json({version:1,organizationId,groupId,audience:role,permissions:d.permissions});
        if(method==='DELETE'){await access.logout(token);return new Response(null,{status:204,headers});}
        return hidden();
      }
      const [,resource,id,op,attachment,...rest]=path.split('/');
      if(resource!=='applications'||!uuid(id)||rest.length)return hidden();
      const read=method==='GET'&&op===undefined;
      const write=method==='POST'&&op==='commands'&&attachment===undefined;
      const download=method==='GET'&&op==='results'&&uuid(attachment);
      if(!read&&!write&&!download)return hidden();
      const input=write?await readBridgeBody(request):undefined;
      const reload=()=>openCase(d,id,resolve,signal);
      const opened=await reload();
      if(download){
        const doc=opened.record.view.release?.documents.find(item=>item.attachmentId===attachment);
        if(!doc?.available||doc.bytes<1||doc.bytes>10485760)deny();
        await recheck();
        const blob=await opened.native.download(opened.original,attachment,signal);
        if(blob.size!==doc.bytes)deny();
        await recheck();
        return new Response(blob,{headers:{...headers,'content-type':'application/octet-stream','content-disposition':'attachment'}});
      }
      const result=write?await execute({db,d,atomic,now:access.now,recheck,signal,reload},opened,
        request.headers.get('idempotency-key'),input):opened.record;
      await recheck();
      return json(result);
    }catch(e){return bridgeFailure(e);}
  };
}
