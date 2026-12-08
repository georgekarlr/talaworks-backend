// CI-only diagnostic of the real Node HTTP bridge. No application routes,
// credentials, provider requests or production configuration. Compare the
// verified response handoff with the previously reverted listener sequence.
import {createServer,type ServerResponse} from 'node:http';
import {httpServerHandler} from 'cloudflare:node';
import {handoffVerifiedDownload} from '../../src/http/download-response-handoff.ts';
import {collectStorageResponse} from '../../src/workers/storage-response.ts';
const payload='verified synthetic download fixture bytes';
const expectedLength=new TextEncoder().encode(payload).byteLength;
type State={at:string;headersSent:boolean;destroyed:boolean;writableFinished:boolean;writableEnded:boolean};
type Trace={states:State[];events:string[];outcome:string};
const traces=new Map<string,Trace>();
function state(t:Trace,at:string,res:ServerResponse){
 t.states.push({at,headersSent:res.headersSent===true,destroyed:res.destroyed===true,writableFinished:res.writableFinished===true,writableEnded:res.writableEnded===true});
}
const server=createServer(async(req,res)=>{
 const mode=req.url?.split('/').pop()??'',t=traces.get(mode);
 if(!t){res.writeHead(404);res.end();return;}
 // Fresh buffer per invocation: the bridge may transfer/detach its backing
 // storage. Never reuse handed-off buffers as expected data or in other calls.
 const bytes=Buffer.from(payload);
 const controller=new AbortController();
 const timer=setTimeout(()=>{t.events.push('deadline');controller.abort();if(mode==='prior'&&res.headersSent&&!res.writableFinished)res.destroy();},1500);
 const closed=()=>{if(!res.writableFinished)controller.abort();};
 res.once('close',closed);
 res.once('finish',()=>{t.events.push('finish');state(t,'finish',res);});
 res.once('close',()=>{t.events.push('close');state(t,'close',res);});
 res.once('error',()=>{t.events.push('error');state(t,'error',res);});
 try{
  state(t,'before-head',res);
  if(controller.signal.aborted||res.destroyed)throw Error();
  res.writeHead(200,{'Content-Type':'application/octet-stream','Content-Length':String(bytes.length),'X-TalaWorks-Verified-Length':String(bytes.length),'Content-Disposition':'attachment','Cache-Control':'private, no-store'});
  state(t,'after-head',res);
  if(mode==='corrected'){
   res.off('close',closed);
   await handoffVerifiedDownload(res,bytes,controller.signal);
   t.outcome='finish-acknowledged';return;
  }
  if(mode==='cancel'){
   // Partial body is a synthetic diagnostic only, never a real download.
   res.write(bytes.subarray(0,1));state(t,'partial-write',res);
   await new Promise<void>(resolve=>{
    const done=()=>{res.off('close',done);controller.signal.removeEventListener('abort',done);resolve();};
    res.once('close',done);controller.signal.addEventListener('abort',done,{once:true});
    if(controller.signal.aborted)done();
   });
   if(!res.writableFinished)res.destroy();
   t.outcome='cancel-path-returned';return;
  }
  await new Promise<void>((resolve,reject)=>{
   const clear=()=>{res.off('close',close);res.off('finish',finish);if(mode==='prior'){res.off('error',close);controller.signal.removeEventListener('abort',abort);}};
   const close=()=>{clear();reject(Error());};
   const finish=()=>{clear();resolve();};
   const abort=()=>{clear();res.destroy();reject(Error());};
   res.once('close',close);res.once('finish',finish);
   if(mode==='prior'){
    res.once('error',close);controller.signal.addEventListener('abort',abort,{once:true});
    if(controller.signal.aborted||res.destroyed){t.events.push('pre-end-guard');return abort();}
   }
   state(t,'before-end',res);
   try{res.end(bytes);state(t,'after-end',res);}catch{close();}
  });
  t.outcome='finish-acknowledged';
 }catch{t.outcome='handoff-rejected';if(res.headersSent)res.destroy();else{res.writeHead(403);res.end();}}
 finally{clearTimeout(timer);res.off('close',closed);state(t,'returned',res);}
});
const handler=httpServerHandler(server);
export default{
 async fetch(request:Request,env:unknown,ctx:unknown){
  const mode=new URL(request.url).pathname.slice(1);
  if(!['baseline','prior','corrected','cancel'].includes(mode)||traces.has(mode))return new Response(null,{status:400});
  const trace:Trace={states:[],events:[],outcome:'pending'};traces.set(mode,trace);
  let result:{status:number|null;length:number|null;exact:boolean;cancelled:boolean}={status:null,length:null,exact:false,cancelled:false};
  // Keep diagnostic I/O invocation-local. Use an independent bounded
  // deadline so a broken bridge never stalls the entire CI suite.
  let timeout:ReturnType<typeof setTimeout>|undefined;
  const deadline=new Promise<never>((_,reject)=>{timeout=setTimeout(()=>reject(Error('diagnostic deadline')),3000);});
  try{
   const response=await Promise.race([handler.fetch(new Request('https://ci.invalid/'+mode),env,ctx),deadline]);
   result.status=response.status;
   if(mode==='cancel'){
    if(response.body){const reader=response.body.getReader();try{const chunk=await Promise.race([reader.read(),deadline]);result.length=chunk.value?.byteLength??0;await Promise.race([reader.cancel(),deadline]);result.cancelled=true;}finally{reader.releaseLock();}}
   }else{
    const received=await Promise.race([collectStorageResponse(response,expectedLength,expectedLength,AbortSignal.timeout(2500)),deadline]);result.length=received.length;result.exact=received.length===expectedLength&&new TextDecoder('utf-8',{fatal:true}).decode(received)===payload;
   }
  }catch{trace.events.push('consumer-rejected');}
  finally{if(timeout!==undefined)clearTimeout(timeout);}
  // Allow terminal events to be observed without retaining request objects.
  const until=Date.now()+1800;
  while(trace.outcome==='pending'&&Date.now()<until)await new Promise(r=>setTimeout(r,10));
  traces.delete(mode);
  return Response.json({mode,...result,...trace});
 }
};
