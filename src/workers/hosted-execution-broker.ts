// Source-only hosted broker orchestration. The fenced transport is a trusted
// private port, NOT a raw fetch adapter. There is no provider implementation,
// default transport, automatic ledger initialization or settlement here.
import {createHmac} from 'node:crypto';
import {createExecutionAuthorization} from './execution-authorization.ts';
import type {createExecutionLedger,ExecutionScope} from './execution-recovery-ledger.ts';
import type {createAdmissionAuthority} from './distributed-admission-authority.ts';
import type {HostedTransferBroker,HostedTransferScope} from './hosted-transfer-edge.ts';
import {storageRoute,hostedStorageAdmission} from './storage-routes.ts';
import {validateStorageQuery} from './storage-request.ts';
import {API_ORIGIN} from './direct-api-policy.ts';
import type {AdmissionLease} from './distributed-storage-admission.ts';
import {MAX_STAGED_BYTES} from '../storage/staged-object-verifier.ts';

type Ledger=ReturnType<typeof createExecutionLedger>;
export type HostedCleanupKind='applicant'|'output'|'multipart';
export type HostedCleanupScope=Readonly<{lease:Readonly<AdmissionLease>;jobId:string;kind:HostedCleanupKind;targetId:string}>;
export type HostedCleanupBroker=Readonly<{run:(scope:HostedCleanupScope,signal:AbortSignal,work:(scopedFetch:typeof fetch)=>Promise<Response>)=>Promise<Response>}>;
type Epoch=Readonly<{authorityId:string;epoch:number}>;
type Authority=Pick<ReturnType<typeof createAdmissionAuthority>,'observeActive'>;
export type HostedDispatchCall=Readonly<{scope:ExecutionScope;sequence:number;intentDigest:string;revision:number}>;
export type HostedOutboundRequest=Readonly<{
 url:string;method:'GET'|'POST';headers:readonly (readonly [string,string])[];
 body:Uint8Array|null;
}>;
type DispatchReceipt=Readonly<{
 scope:ExecutionScope;sequence:number;intentDigest:string;revision:number;
 resultDigest:string;response:Response;
}>;
type CloseReceipt=Readonly<{scope:ExecutionScope;barrierId:string}>;
// Implementations must authenticate the private caller, validate the exact
// immutable request/digest, compare active lease, epoch, manifest and durable
// outstanding intent, serialize actual dispatch against a durable nonexpiring
// close gate, and return only a fully collected, bounded response with an
// exact call receipt. They must not retry, retain secrets, or permit dispatch
// from another path. Closing prevents future starts, not remote completion.
// The ledger's independent verifier, not this port, proves cessation/outcome.
export type HostedFencedTransport=Readonly<{
 dispatch:(call:HostedDispatchCall,request:HostedOutboundRequest,signal:AbortSignal)=>Promise<DispatchReceipt>;
 close:(scope:ExecutionScope)=>Promise<CloseReceipt>;
}>;
export type HostedBrokerConfig=Readonly<{
 identity:Epoch;manifestDigest:string;intentKey:Uint8Array;
 authority:Authority;witness:()=>Promise<Epoch>;
 // Resolve an already provisioned, dedicated ledger for the exact scope.
 // Missing state must fail; never seed or reuse a ledger during a request.
 ledgerFor:(scope:ExecutionScope)=>Promise<Ledger>;
 transport:HostedFencedTransport;clock?:()=>number;
}>;
const fail=():never=>{throw Error('HOSTED_EXECUTION_BROKER_UNAVAILABLE');};
const uuid=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(x);
const hash=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{64}$/.test(x);
const positive=(x:unknown):x is number=>typeof x==='number'&&Number.isSafeInteger(x)&&x>0;
const exact=(x:unknown,keys:string)=>!!x&&typeof x==='object'&&!Array.isArray(x)&&Object.keys(x).sort().join(',')===keys;
// The ledger emits a canonical field order; callers may construct the same
// scope in a different insertion order. Compare exact keys and values.
const scopeKeys='authorityId,epoch,expiresAt,fence,intentDigest,kind,leaseId,manifestDigest,method,path,principalId,sessionId';
const same=(a:ExecutionScope|null|undefined,b:ExecutionScope)=>exact(a,scopeKeys)&&exact(b,scopeKeys)&&Object.keys(b).every(k=>a![k as keyof ExecutionScope]===b[k as keyof ExecutionScope]);
const cancel=(r:Response|undefined)=>{if(r?.body)void r.body.cancel().catch(()=>{});};

function snapshot(input:RequestInfo|URL,init?:RequestInit):HostedOutboundRequest{
 // Existing storage and canonical Auth/RPC adapters use URL strings and
 // materialized JSON or byte arrays. Reject streams and arbitrary fetch
 // objects rather than silently hashing a different payload.
 if(typeof input!=='string'||input.length>8192||init?.redirect!=='manual'||init.cache!=='no-store')return fail();
 const url=new URL(input),method=init.method??'GET';
 if(url.protocol!=='https:'||url.username||url.password||url.hash||url.port||
    !['GET','POST'].includes(method))return fail();
 const headers:readonly (readonly [string,string])[]=Object.freeze(
  Array.from(new Headers(init.headers).entries()).sort(([a],[b])=>a.localeCompare(b))
   .map(([name,value])=>Object.freeze([name,value] as const)));
 if(headers.length>32||JSON.stringify(headers).length>32768)return fail();
 const raw=init.body;
 let body:Uint8Array|null=null;
 if(typeof raw==='string'){
  if(raw.length>MAX_STAGED_BYTES)return fail();
  body=new TextEncoder().encode(raw);
 }else if(raw instanceof Uint8Array){
  if(raw.byteLength>MAX_STAGED_BYTES)return fail();
  body=new Uint8Array(raw);
 }else if(raw!==undefined&&raw!==null)return fail();
 if(body&&body.byteLength>MAX_STAGED_BYTES||method==='GET'&&body!==null)return fail();
 return Object.freeze({url:url.href,method:method as 'GET'|'POST',headers,body});
}

function createPurposeBroker(config:HostedBrokerConfig,purpose:'transfer'|'cleanup'){
 if(!exact(config?.identity,'authorityId,epoch')||!uuid(config.identity.authorityId)||
    !positive(config.identity.epoch)||!hash(config.manifestDigest)||
    !(config.intentKey instanceof Uint8Array)||config.intentKey.byteLength!==32||
    typeof config.authority?.observeActive!=='function'||typeof config.witness!=='function'||
    typeof config.ledgerFor!=='function'||typeof config.transport?.dispatch!=='function'||
    typeof config.transport.close!=='function'||config.clock!==undefined&&typeof config.clock!=='function')return fail();
 const identity=Object.freeze({...config.identity}),manifestDigest=config.manifestDigest;
 const key=new Uint8Array(config.intentKey),clock=config.clock??Date.now;
 const authority=config.authority,witness=config.witness,ledgerFor=config.ledgerFor,transport=config.transport;
 // Keyed digest prevents the ledger from retaining raw bearer tokens, Auth
 // password bodies, storage credentials or payload bytes, and from offering
 // an unkeyed offline guessing oracle for those fields.
 const digest=(metadata:unknown,bytes?:Uint8Array|null)=>{
  const h=createHmac('sha256',key).update(JSON.stringify(metadata),'utf8');
  if(bytes!==undefined&&bytes!==null)h.update(bytes);
  return h.digest('hex');
 };
 function bind(input:HostedTransferScope|HostedCleanupScope):ExecutionScope{
  const l=input?.lease;
  if(!exact(l,'expiresAt,fence,kind,leaseId,phase,principalId,sessionId')||
     l.phase!=='active'||!uuid(l.leaseId)||!uuid(l.principalId)||!uuid(l.sessionId)||
     !positive(l.fence)||!positive(l.expiresAt))return fail();
  let method:string|null=null,path:string|null=null,job:readonly string[]|null=null,query='';
  if(purpose==='transfer'){
   if(!('method' in input)||!exact(input,'lease,method,path,query')||
      typeof input.query!=='string'||input.query.length>512||
      input.query!==''&&!input.query.startsWith('?'))return fail();
   const route=storageRoute(input.path);
   if(!route||hostedStorageAdmission(input.path,input.method)!==l.kind)return fail();
   const target=new URL(API_ORIGIN+input.path+input.query);
   if(target.origin!==API_ORIGIN||target.pathname!==input.path||target.search!==input.query||target.hash)return fail();
   validateStorageQuery(target,route);
   method=input.method;path=input.path;query=input.query;
  }else{
   if(!('jobId' in input)||!exact(input,'jobId,kind,lease,targetId')||l.kind!=='cleanup'||
      !uuid(input.jobId)||!uuid(input.targetId)||!['applicant','output','multipart'].includes(input.kind))return fail();
   job=Object.freeze([input.jobId,input.kind,input.targetId]);
  }
  const bound={authorityId:identity.authorityId,epoch:identity.epoch,
   leaseId:l.leaseId,fence:l.fence,principalId:l.principalId,sessionId:l.sessionId,
   kind:l.kind,method,path,manifestDigest,expiresAt:l.expiresAt};
  // Preserve the existing empty-query digest; bind paginated queries too.
  // The ledger retains the route pathname and a keyed intent digest only.
  // Private evidence must bind the exact validated query for a page read.
  return Object.freeze({...bound,intentDigest:digest(purpose==='transfer'?
   (query?['tw-operation-query-v1',bound,query]:['tw-operation-v1',bound]):
   ['tw-cleanup-v1',bound,job])});
 }
 return Object.freeze({async run(input:HostedTransferScope|HostedCleanupScope,signal:AbortSignal,work:(scopedFetch:typeof fetch)=>Promise<Response>){
  const scope=bind(input);
  if(!signal||signal.aborted||typeof work!=='function')return fail();
  const fresh=()=>{const n=clock();if(signal.aborted||!Number.isSafeInteger(n)||n<0||n>=scope.expiresAt)return fail();};
  fresh();
  const ledger=await ledgerFor(scope);
  const authorization=createExecutionAuthorization(identity,authority,ledger,witness,clock);
  let open=false,running=false,failed=false,registered=false,attempted=false,closed=false,sequence=1;
  let result:Response|undefined;
  async function freeze(){
   if(closed)return fail();closed=true;open=false;
   // The actual transport gate closes BEFORE recording the ledger freeze.
   // If either acknowledgment is lost the operation stays unavailable.
   const receipt=await transport.close(scope);
   if(!exact(receipt,'barrierId,scope')||!same(receipt.scope,scope)||!uuid(receipt.barrierId))return fail();
   if(!registered)return fail();
   const frozen=await ledger.apply({type:'freeze',scope,barrierId:receipt.barrierId});
   if(!same(frozen.scope,scope)||frozen.barrier?.id!==receipt.barrierId)return fail();
   return receipt.barrierId;
  }
  const outbound:typeof fetch=async(input,init)=>{
   if(!open||running||failed||sequence>64){failed=true;open=false;return fail();}
   running=true;
   let response:Response|undefined,started=false,observed=false;
   const n=sequence;
   let intentDigest:string|undefined;
   try{
    fresh();
    const request=snapshot(input,init);
    intentDigest=digest(['tw-call-v1',scope.intentDigest,n,request.url,request.method,request.headers,
     request.body===null?null:request.body.byteLength],request.body);
    const callSignal=AbortSignal.any([signal,...(init?.signal?[init.signal]:[])]);
    if(callSignal.aborted)return fail();
    const recorded=await authorization.start(scope,n,intentDigest);
    started=true;
    if(recorded.code!=='recorded-not-dispatchable'||!positive(recorded.revision))return fail();
    fresh();if(!open||failed||callSignal.aborted)return fail();
    // Authorization records intent only. This port alone may initiate the
    // actual fenced dispatch, subject to its independently enforced gate.
    const call=Object.freeze({scope,sequence:n,intentDigest,revision:recorded.revision});
    const receipt=await transport.dispatch(call,request,callSignal);
    response=receipt?.response;
    if(!exact(receipt,'intentDigest,response,resultDigest,revision,scope,sequence')||
       !same(receipt.scope,scope)||receipt.sequence!==n||receipt.intentDigest!==intentDigest||
       receipt.revision!==recorded.revision||!hash(receipt.resultDigest)||
       !(response instanceof Response)||response.bodyUsed)return fail();
    // Record acknowledgment exactly once. It is not a proof of cessation.
    observed=true;
    await ledger.apply({type:'observe',scope,sequence:n,intentDigest,outcome:'acknowledged',resultDigest:receipt.resultDigest});
    fresh();if(!open||failed||callSignal.aborted)return fail();
    sequence++;return response;
   }catch{
    failed=true;open=false;cancel(response);
    // A lost start acknowledgment may have left an outstanding intent.
    // Do not guess or retry it. Only acknowledged start gets one observation.
    if(started&&!observed&&intentDigest){
     observed=true;
     try{await ledger.apply({type:'observe',scope,sequence:n,intentDigest,outcome:'unknown',resultDigest:null});}catch{}
    }
    return fail();
   }finally{running=false;}
  };
  try{
   attempted=true;
   const registration=await authorization.register(scope);
   if(registration.code!=='recorded-not-dispatchable'||!positive(registration.revision))return fail();
   registered=true;fresh();open=true;
   result=await work(outbound);
   open=false;
   if(failed||running||!(result instanceof Response)||result.bodyUsed||sequence===1)return fail();
   fresh();
   const barrierId=await freeze();
   // No self-certified success. Independent verifier must establish
   // canonical outcome and actual terminal execution for the frozen scope.
   await ledger.certify(barrierId);
   const sealed=await ledger.readSealed();
   if(!same(sealed.scope,scope)||sealed.barrierId!==barrierId||
      !hash(sealed.snapshotDigest)||!hash(sealed.proofDigest))return fail();
   fresh();
   // The outer admission authority still independently decides release.
   return result;
  }catch{
   open=false;failed=true;cancel(result);
   if(attempted&&!closed){try{await freeze();}catch{}}
   return fail();
  }finally{open=false;}
 }});
}


// Separate factory instances, ports and secret keys per purpose.
export function createHostedExecutionBroker(config:HostedBrokerConfig):HostedTransferBroker{
 return createPurposeBroker(config,'transfer');
}
export function createHostedCleanupExecutionBroker(config:HostedBrokerConfig):HostedCleanupBroker{
 return createPurposeBroker(config,'cleanup');
}
