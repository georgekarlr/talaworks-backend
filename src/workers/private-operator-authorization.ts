// Private invocation assertion verification and job/lease authorization.
// No HTTP endpoint, browser session elevation, signer or credential issuance.
import {importJWK,jwtVerify,type JWK} from 'jose';
import {createHmac,timingSafeEqual} from 'node:crypto';
import type {PrivateCleanupAuthorization} from './hosted-cleanup-worker.ts';
import type {createPrivateCleanupJobs,CleanupApproval} from './private-cleanup-jobs.ts';
import type {HostedDispatchCall,HostedOutboundRequest} from './hosted-execution-broker.ts';
import type {AdmissionLease} from './distributed-storage-admission.ts';
import type {VerifiedActor} from '../storage/transfer-repository.ts';
import {machineOperationalRpcAllowed} from '../storage/attachment-http-identity.ts';
type Jobs=ReturnType<typeof createPrivateCleanupJobs>;
type SessionCheck=(actor:Readonly<VerifiedActor>,jobId:string)=>Promise<true>;
type Assertion=Readonly<{actor:VerifiedActor;jobId:string;assertionId:string;expiresAt:number}>;
const fail=():never=>{throw Error('PRIVATE_OPERATOR_AUTHORIZATION_UNAVAILABLE');};
const uuid=(x:unknown):x is string=>typeof x==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(x);
const hash=(x:unknown):x is string=>typeof x==='string'&&/^[a-f0-9]{64}$/.test(x);
const exact=(x:unknown,k:string)=>!!x&&typeof x==='object'&&!Array.isArray(x)&&Object.keys(x).sort().join(',')===k;
export async function createPrivateOperatorVerifier(config:Readonly<{issuer:string;audience:string;publicKey:JWK}>,clock=Date.now){
 const issuer=new URL(config.issuer),j=config.publicKey;
 if(issuer.protocol!=='https:'||issuer.username||issuer.password||issuer.hash||issuer.search||
 !/^[A-Za-z0-9:._-]{1,128}$/.test(config.audience)||!j||j.kty!=='EC'||j.crv!=='P-256'||j.d!==undefined||
 typeof j.x!=='string'||typeof j.y!=='string'||typeof j.kid!=='string'||!j.kid)return fail();
 const key=await importJWK({...j},'ES256'),kid=j.kid,audience=config.audience,iss=config.issuer;
 return async(token:string):Promise<Assertion>=>{
  try{
   if(typeof token!=='string'||token.length>4096||! /^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/.test(token))return fail();
   const now=clock();if(!Number.isSafeInteger(now)||now<0)return fail();
   const {payload:p,protectedHeader:h}=await jwtVerify(token,key,{algorithms:['ES256'],issuer:iss,audience,currentDate:new Date(now),
    requiredClaims:['sub','iat','exp','jti','session_id','job_id','purpose']});
   if(h.kid!==kid||h.typ!=='JWT'||p.aud!==audience||p.purpose!=='talaworks-private-cleanup'||
    !uuid(p.sub)||!uuid(p.session_id)||!uuid(p.job_id)||!uuid(p.jti)||typeof p.iat!=='number'||typeof p.exp!=='number'||
    !Number.isSafeInteger(p.iat)||!Number.isSafeInteger(p.exp)||p.iat>Math.floor(now/1000)||p.exp<=p.iat||p.exp-p.iat>300)return fail();
   return Object.freeze({actor:Object.freeze({principalId:p.sub,sessionId:p.session_id}),jobId:p.job_id,assertionId:p.jti,expiresAt:p.exp*1000});
  }catch{return fail();}
 };
}
export async function createPrivateCleanupAuthorization(
 token:string,verify:(token:string)=>Promise<Assertion>,jobs:Jobs,liveSession:SessionCheck,
 observeActive:(lease:AdmissionLease)=>Promise<AdmissionLease>,clock=Date.now
){
 if(typeof verify!=='function'||typeof liveSession!=='function'||typeof observeActive!=='function')return fail();
 const a=await verify(token);
 const fresh=async()=>{
  if(clock()>=a.expiresAt||await liveSession(a.actor,a.jobId)!==true||clock()>=a.expiresAt)return fail();
 };
 function matches(j:CleanupApproval){
  if(j.jobId!==a.jobId||j.actor.principalId!==a.actor.principalId||j.actor.sessionId!==a.actor.sessionId)return fail();
 }
 const authorization:PrivateCleanupAuthorization=Object.freeze({
  async resolve(id){
   if(id!==a.jobId)return fail();await fresh();
   const j=await jobs.resolve(id);matches(j);
   return Object.freeze({jobId:j.jobId,kind:j.kind,targetId:j.targetId,actor:j.actor});
  },
  async bindLease(job,lease){
   await fresh();
   const j=await jobs.resolve(a.jobId);matches(j);
   if(job.jobId!==j.jobId||job.kind!==j.kind||job.targetId!==j.targetId||
    job.actor.principalId!==j.actor.principalId||job.actor.sessionId!==j.actor.sessionId||
    lease.expiresAt>a.expiresAt)return fail();
   const actual=await observeActive(lease);
   if(!exact(actual,'expiresAt,fence,kind,leaseId,phase,principalId,sessionId')||
    Object.keys(lease).some(k=>actual[k as keyof AdmissionLease]!==lease[k as keyof AdmissionLease]))return fail();
   await fresh();return jobs.bind(j,lease,a.assertionId);
  }
 });
 return authorization;
}
// Transport-side binding: exact approved job, HMAC operation intent, operator
// session and RPC target. Canonical provider/credential proof is still a
// mandatory independent dependency, including B2 generation/name binding.
export function createCleanupDispatchAuthorization(config:Readonly<{
 jobs:Jobs;intentKey:Uint8Array;project:string;liveSession:SessionCheck;
 verifyCanonicalTarget:(approval:CleanupApproval,call:HostedDispatchCall,request:HostedOutboundRequest,signal:AbortSignal)=>Promise<true>;
 clock?:()=>number;
}>){
 if(!(config.intentKey instanceof Uint8Array)||config.intentKey.byteLength!==32||typeof config.liveSession!=='function'||
 typeof config.verifyCanonicalTarget!=='function'||new URL(config.project).origin!==config.project)return fail();
 const key=new Uint8Array(config.intentKey),clock=config.clock??Date.now;
 const {jobs,project,liveSession,verifyCanonicalTarget}=config;
 return async(call:HostedDispatchCall,request:HostedOutboundRequest,signal:AbortSignal):Promise<true>=>{
  try{
   const s=call.scope;
   if(s.kind!=='cleanup'||s.method!==null||s.path!==null||signal.aborted||clock()>=s.expiresAt)return fail();
   const {approval:a,bound:b}=await jobs.bound(s.leaseId);
   if(b.fence!==s.fence||b.expiresAt!==s.expiresAt||a.actor.principalId!==s.principalId||a.actor.sessionId!==s.sessionId||
    a.manifestDigest!==s.manifestDigest||clock()>=a.expiresAt||await liveSession(a.actor,a.jobId)!==true)return fail();
   // Exact broker v1 field order, independent of ledger canonical order.
   const metadata={authorityId:s.authorityId,epoch:s.epoch,leaseId:s.leaseId,fence:s.fence,principalId:s.principalId,
    sessionId:s.sessionId,kind:s.kind,method:s.method,path:s.path,manifestDigest:s.manifestDigest,expiresAt:s.expiresAt};
   const expected=createHmac('sha256',key).update(JSON.stringify(['tw-cleanup-v1',metadata,[a.jobId,a.kind,a.targetId]])).digest('hex');
   if(!hash(s.intentDigest)||!timingSafeEqual(Buffer.from(expected,'hex'),Buffer.from(s.intentDigest,'hex')))return fail();
   const u=new URL(request.url),prefix='/rest/v1/rpc/';
   if(u.origin===project&&u.pathname.startsWith(prefix)){
    const name=u.pathname.slice(prefix.length);
    if(!machineOperationalRpcAllowed('cleanup',name)||request.method!=='POST'||!request.body||request.body.byteLength>16384)return fail();
    const args=JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(request.body));
    if(!args||typeof args!=='object'||Array.isArray(args)||args.p_destination!==a.destinationId||args.p_fingerprint!==a.fingerprint)return fail();
    if(a.kind==='multipart'){
     if(!name.startsWith('tw_attachment_http_multipart_')||args.p_session!==a.targetId)return fail();
    }else if(!name.startsWith('tw_attachment_http_cleanup_'+a.kind+'_')||args.p_res!==a.targetId)return fail();
   }
   if(signal.aborted||clock()>=s.expiresAt||await verifyCanonicalTarget(a,call,request,signal)!==true||signal.aborted||clock()>=s.expiresAt)return fail();
   return true;
  }catch{return fail();}
 };
}
