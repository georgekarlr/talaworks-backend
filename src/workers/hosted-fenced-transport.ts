// Source-only private transport. Not a generic proxy or registered service.
// Concrete cross-store coordinator and independent proof remain required.
import {createHmac,timingSafeEqual} from 'node:crypto';
import {hostedScopeDigest,type createHostedDispatchGate} from './hosted-dispatch-gate.ts';
import {createHostedProviderPolicy} from './hosted-provider-policy.ts';
import {collectStorageResponse} from './storage-response.ts';
import {MAX_STAGED_BYTES} from '../storage/staged-object-verifier.ts';
import type {ExecutionScope} from './execution-recovery-ledger.ts';
import type {HostedDispatchCall,HostedFencedTransport,HostedOutboundRequest} from './hosted-execution-broker.ts';
type Gate=ReturnType<typeof createHostedDispatchGate>;
// MUST authenticate actual private caller and serialize against authority,
// witness, ledger and all dispatch/close paths. Dispatch additionally checks
// active lease, current epoch, exact outstanding ledger revision/intent,
// reviewed manifest, provider credentials and canonical target/job binding.
// Close works even for expired leases. No release/reopen permission.
// A local mutex or separate read checks cannot implement this contract.
export type HostedFenceCoordinator=Readonly<{
 dispatch:<T>(call:HostedDispatchCall,request:HostedOutboundRequest,signal:AbortSignal,work:()=>Promise<T>)=>Promise<T>;
 close:<T>(scope:ExecutionScope,work:()=>Promise<T>)=>Promise<T>;
}>;
export type HostedTransportConfig=Readonly<{
 purpose:'transfer'|'cleanup';project:string;authorityId:string;epoch:number;manifestDigest:string;
 intentKey:Uint8Array;gateFor:(scope:ExecutionScope)=>Promise<Gate>;
 coordinator:HostedFenceCoordinator;http:typeof fetch;clock?:()=>number;
}>;
const fail=():never=>{throw Error('HOSTED_FENCED_TRANSPORT_UNAVAILABLE');};
const hash=(x:unknown):x is string=>typeof x==='string'&&/^[a-f0-9]{64}$/.test(x);
const positive=(x:unknown):x is number=>typeof x==='number'&&Number.isSafeInteger(x)&&x>0;
const exact=(x:unknown,k:string)=>!!x&&typeof x==='object'&&!Array.isArray(x)&&Object.keys(x).sort().join(',')===k;
function snapshot(r:HostedOutboundRequest):HostedOutboundRequest{
 if(!exact(r,'body,headers,method,url')||typeof r.url!=='string'||r.url.length>8192||
 !Array.isArray(r.headers)||r.headers.length>32||!(r.body===null||r.body instanceof Uint8Array&&r.body.byteLength<=MAX_STAGED_BYTES)||
 r.method==='GET'&&r.body!==null)return fail();
 const h=new Headers();
 for(const pair of r.headers){
  if(!Array.isArray(pair)||pair.length!==2||typeof pair[0]!=='string'||typeof pair[1]!=='string'||h.has(pair[0]))return fail();
  h.set(pair[0],pair[1]);
 }
 const headers=Object.freeze(Array.from(h.entries()).sort(([a],[b])=>a.localeCompare(b)).map(([n,v])=>Object.freeze([n,v] as const)));
 if(JSON.stringify(headers)!==JSON.stringify(r.headers)||JSON.stringify(headers).length>32768)return fail();
 for(const n of ['host','connection','transfer-encoding','cookie','proxy-authorization','content-encoding','expect','forwarded'])if(h.has(n))return fail();
 const body=r.body===null?null:new Uint8Array(r.body);
 if(h.has('content-length')&&h.get('content-length')!==String(body?.byteLength??0))return fail();
 return Object.freeze({url:r.url,method:r.method,headers,body});
}
export function createHostedFencedTransport(config:HostedTransportConfig):HostedFencedTransport{
 if(!config||!['transfer','cleanup'].includes(config.purpose)||!positive(config.epoch)||!hash(config.manifestDigest)||
 !(config.intentKey instanceof Uint8Array)||config.intentKey.byteLength!==32||typeof config.http!=='function'||
 typeof config.gateFor!=='function'||typeof config.coordinator?.dispatch!=='function'||typeof config.coordinator.close!=='function')return fail();
 const {purpose,authorityId,epoch,manifestDigest,gateFor,coordinator,http}=config;
 const policy=createHostedProviderPolicy(config.project,purpose),key=new Uint8Array(config.intentKey),clock=config.clock??Date.now;
 const digest=(metadata:unknown,body:Uint8Array|null)=>{
  const h=createHmac('sha256',key).update(JSON.stringify(metadata),'utf8');if(body!==null)h.update(body);return h.digest('hex');
 };
 function pin(s:ExecutionScope){
  hostedScopeDigest(s);
  if(s.authorityId!==authorityId||s.epoch!==epoch||s.manifestDigest!==manifestDigest||
   (s.kind==='cleanup')!==(purpose==='cleanup'))return fail();
  return Object.freeze({...s});
 }
 function fresh(s:ExecutionScope,signal:AbortSignal){
  const n=clock();if(!signal||signal.aborted||!Number.isSafeInteger(n)||n<0||n>=s.expiresAt)return fail();
 }
 return Object.freeze({
  async dispatch(input,raw,signal){
   let response:Response|undefined;
   try{
    if(!exact(input,'intentDigest,revision,scope,sequence')||!positive(input.sequence)||input.sequence>64||
       !positive(input.revision)||!hash(input.intentDigest))return fail();
    const scope=pin(input.scope),call=Object.freeze({...input,scope}),request=snapshot(raw),max=policy(request);
    const expected=digest(['tw-call-v1',scope.intentDigest,call.sequence,request.url,request.method,request.headers,
     request.body===null?null:request.body.byteLength],request.body);
    if(!timingSafeEqual(Buffer.from(expected,'hex'),Buffer.from(call.intentDigest,'hex')))return fail();
    fresh(scope,signal);
    let open=true,entered=false,completed:Awaited<ReturnType<HostedFencedTransport['dispatch']>>|undefined;
    try{
     const result=await coordinator.dispatch(call,request,signal,async()=>{
      if(!open||entered)return fail();entered=true;fresh(scope,signal);
      const gate=await gateFor(scope);
      const claim=await gate.claim(call);
      if(claim.sequence!==call.sequence||claim.revision!==call.revision||claim.intentDigest!==call.intentDigest)return fail();
      fresh(scope,signal);if(!open)return fail();
      // Acknowledged durable claim is spent, even if fetch never starts.
      // All other dispatch/close and authority changes MUST be serialized
      // by the trusted coordinator, not inferred from this local code.
      const headers=new Headers();for(const [n,v] of request.headers)headers.set(n,v);
      response=await http(request.url,{method:request.method,headers,
       ...(request.body===null?{}:{body:request.body}),redirect:'manual',cache:'no-store',signal});
      if(response.status<200||response.status>=600||response.status>=300&&response.status<400||response.headers.has('content-encoding'))return fail();
      const length=response.headers.get('content-length');
      if(length!==null&&(!/^(0|[1-9][0-9]{0,8})$/.test(length)||Number(length)>max))return fail();
      const bytes=await collectStorageResponse(response,max,length===null?null:Number(length),signal);
      fresh(scope,signal);if(!open)return fail();
      const out=new Headers();
      for(const n of ['content-type','x-bz-file-id','x-bz-file-name']){const v=response.headers.get(n);if(v!==null)out.set(n,v);}
      out.set('content-length',String(bytes.length));
      const resultDigest=digest(['tw-result-v1',call.intentDigest,response.status,Array.from(out.entries()).sort(),bytes.length],bytes);
      const bodyless=[204,205].includes(response.status);
      if(bodyless&&bytes.length!==0)return fail();
      completed=Object.freeze({...call,resultDigest,response:new Response(bodyless?null:bytes,{status:response.status,headers:out})});
      return completed;
     });
     if(!entered||!completed||result!==completed)return fail();
     fresh(scope,signal);return result;
    }finally{open=false;}
   }catch{if(response?.body)void response.body.cancel().catch(()=>{});return fail();}
  },
  async close(input){
   const scope=pin(input);let entered=false,open=true,completed:Readonly<{scope:ExecutionScope;barrierId:string}>|undefined;
   try{
    const result=await coordinator.close(scope,async()=>{
     if(!open||entered)return fail();entered=true;
     const gate=await gateFor(scope);
     const barrierId=await gate.close();
     if(!open)return fail();
     completed=Object.freeze({scope,barrierId});return completed;
    });
    if(!entered||!completed||result!==completed)return fail();
    return result;
   }catch{return fail();}finally{open=false;}
  }
 });
}
