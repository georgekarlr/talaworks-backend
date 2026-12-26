import {createHmac,randomUUID} from 'node:crypto';
import {managedKey,matchesManagedBucket} from '../storage/managed-application-key.ts';
import {destinationFingerprint} from '../storage/destination-manifest.ts';
import {prepareNewStorageDestination} from '../storage/new-destination-preflight.ts';
import {normalizeIdentityPost} from './json-request.ts';
import {storageRoute} from './storage-routes.ts';

const endpoint='/api/v1/group-storage-setup';
const uuid=x=>typeof x==='string'&&/^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/.test(x);
const mode='talaworks_managed';
const storageReview=JSON.stringify({enabled:true,reviewed:true,fileLifecycle:true,multipart:false,
 releasedDownloads:true,releasedPages:true,staffMultipart:false,staffPages:true,staffTransfers:true});
class Rejected extends Error{
 constructor(status,code){super(code);this.status=status;}
}
function rpc(env,bearer,http){
 const proof=env.TALAWORKS_USER_STORAGE_PROOF_KEY;
 if(!/^[0-9a-f]{64}$/.test(proof)||!/^https:\/\/[a-z0-9]+\.supabase\.co$/.test(env.SUPABASE_URL)||
    !env.SUPABASE_PUBLISHABLE_KEY?.startsWith('sb_publishable_'))throw Error();
 // The JWT fields only bind the signature. PostgREST and the database verify the caller independently.
 const {sub,session_id}=JSON.parse(Buffer.from(bearer.split('.')[1],'base64url').toString());
 if(!uuid(sub)||!uuid(session_id))throw new Rejected(401,'SIGN_IN_REQUIRED');
 return async (op,payload)=>{
  const body=JSON.stringify({...payload,op,actor:sub,session:session_id,expires:Math.floor(Date.now()/1000)+45,nonce:randomUUID()});
  const mac=createHmac('sha256',Buffer.from(proof,'hex')).update('group-setup-v1\n'+body).digest('hex');
  const r=await http(env.SUPABASE_URL+'/rest/v1/rpc/tw_group_storage_setup',{method:'POST',redirect:'manual',cache:'no-store',
   headers:{authorization:bearer,apikey:env.SUPABASE_PUBLISHABLE_KEY,'content-type':'application/json'},
   signal:AbortSignal.timeout(10000),body:JSON.stringify({p_body:body,p_mac:mac})});
  const data=await r.json();
  if(r.status!==200){
   if(r.status===401)throw new Rejected(401,'SIGN_IN_REQUIRED');
   if(data?.code==='42501')throw new Rejected(403,'ACCESS_DENIED');
   if(['40001','23505'].includes(data?.code))throw new Rejected(409,'CONFLICT_REFRESH_AND_RETRY');
   if(data?.code==='23514')throw new Rejected(409,'CAPACITY_EXCEEDED');
   if(data?.code==='22023')throw new Rejected(400,'INVALID_REQUEST');
   throw Error();
  }
  return data;
 };
}
function binding(row,env){
 const {accountId,bucketId,org,dst}=row;
 if(!uuid(org)||!uuid(dst)||!matchesManagedBucket(accountId,bucketId,'talaworks-production',env.TALAWORKS_B2_BUCKET_PIN))throw Error();
 const config={accountId,bucketId,prefix:'org-'+org+'/',destinationId:dst};
 const entry={destinationId:dst,mode,fingerprint:destinationFingerprint(mode,config)};
 return {config,entry};
}
async function setup(request,env,http,call){
 const normalized=await normalizeIdentityPost(request);
 if('status' in normalized)throw new Rejected(normalized.status,'INVALID_REQUEST');
 const input=await normalized.request.json().catch(()=>null);
 const activating=input?.action==='enable';
 if(!input||!['enable','check'].includes(input.action)||!uuid(input.org)||!uuid(input.grp)||
   !Number.isSafeInteger(input.revision)||input.revision<1||
   Object.keys(input).sort().join(',')!==(activating?'action,amount,confirm,grp,org,revision,slots':'action,grp,org,revision')||
   activating&&(input.confirm!==true||!Array.isArray(input.slots)||!input.slots.length||input.slots.length>5||
               !Number.isSafeInteger(input.amount)||input.amount<1000000))throw new Rejected(400,'INVALID_REQUEST');
 const {org,grp,revision}=input;
 const scope={org,grp,revision},checkedAt=Math.floor(Date.now()/1000);
 const row=await call('prepare',scope);
 if(row.org!==org||row.grp!==grp||!/^\d{1,16}$/.test(row.availableBytes))throw Error();
 const {config,entry}=binding(row,env),key=managedKey(env);
 if(!key)throw Error();
 const amount=activating?input.amount:1000000;
 if(amount>Number(row.availableBytes))throw new Rejected(409,'CAPACITY_EXCEEDED');
 const verify=()=>prepareNewStorageDestination(mode,{...config,...key},entry,AbortSignal.timeout(15000),http);
 const intent={...scope,dst:row.dst,fingerprint:entry.fingerprint,amount,checkedAt,confirmed:true};
 await verify();
 const trial=await call('trial',intent);
 if(trial.checked!==true)throw Error();
 if(!activating)return {organizationId:org,groupId:grp,revision,availableBytes:row.availableBytes,checked:true};
 await verify();
 const plan=await call('activate',{...intent,slots:input.slots});
 if(plan.organizationId!==org||plan.groupId!==grp||plan.destinationId!==row.dst||plan.mode!==mode||plan.revision!==revision+1)throw Error();
 return plan;
}
export function guidedStorage(env,original,makeAdapter,http=fetch){
 const base=(r,b,c)=>original.fetch(r,b,c);
 // Keep admission counters per verified group. Each request resolves its current DB binding first.
 const adapters=new Map();
 return {async fetch(request,bindings,ctx){
  const u=new URL(request.url),path=u.pathname,setting=path===endpoint,discovery=path==='/api/v1/capabilities',route=storageRoute(path);
  if(!setting&&!discovery&&!route)return base(request,bindings,ctx);
  if(discovery&&request.method!=='GET')return base(request,bindings,ctx);
  const origin=request.headers.get('origin'),headers=new Headers({'cache-control':'no-store',vary:'Origin','x-content-type-options':'nosniff'});
  const fail=(status,code)=>Response.json({error:code},{status,headers});
  if(u.origin!=='https://talaworks-api.ceintelly.com'||!origin||origin!==env.FRONTEND_ORIGIN||setting&&u.search)
   return discovery?base(request,bindings,ctx):fail(403,'ACCESS_DENIED');
  headers.set('access-control-allow-origin',origin);
  if(route&&!['base','staffPages','staffTransfers','releasedPages'].includes(route.feature))return base(request,bindings,ctx);
  const methods=setting?['POST']:route?.methods??['GET'];
  if(request.method==='OPTIONS'){
   const method=request.headers.get('access-control-request-method');
   if(!methods.includes(method))return fail(405,'METHOD_NOT_ALLOWED');
   const allow=['authorization','x-talaworks-contract'];
   if(method==='POST')allow.push('content-type');
   if(route?.framing==='binary')allow.push('x-talaworks-draft-revision');
   headers.set('access-control-allow-methods',methods.join(', '));
   headers.set('access-control-allow-headers',allow.join(', '));
   return new Response(null,{status:204,headers});
  }
  if(!methods.includes(request.method))return fail(405,'METHOD_NOT_ALLOWED');
  try{
   const auth=request.headers.get('authorization');
   if(!auth||!/^Bearer [A-Za-z0-9_.-]{20,8192}$/.test(auth))throw new Rejected(401,'SIGN_IN_REQUIRED');
   if(request.headers.get('x-talaworks-contract')!=='2026-11-30.v1')throw new Rejected(400,'INVALID_REQUEST');
   if(env.TALAWORKS_WORKER_PUBLIC_API_REVIEWED!=='true'||env.TALAWORKS_WORKER_ATTACHMENT_PLANNING_REVIEWED!=='true'||
    env.TALAWORKS_GROUP_STORAGE_RELEASE!=='guided-v1'||!managedKey(env))throw Error();
   const ip=request.headers.get('cf-connecting-ip');
   if(!ip||!(await env.TALAWORKS_STORAGE_RATE_LIMITER.limit({key:(setting?'setup:':discovery?'discovery:':'scope:')+ip})).success)
    throw new Rejected(429,'TRY_AGAIN_LATER');
   const call=rpc(env,auth,http);
   if(setting)return Response.json(await setup(request,env,http,call),{headers});
   const p=path.split('/');
   const row=await call(discovery?'discover':'route',discovery?{}:p[3]==='data-submissions'?{submission:p[4]}:
     {org:p[4],grp:p[3]==='file-intake'?p[5]:p[6]});
   if(row?.available!==true)return discovery?base(request,bindings,ctx):fail(403,'ACCESS_DENIED');
   const {config,entry}=binding(row,env);
   if(row.fingerprint!==entry.fingerprint)throw Error();
   let adapter=adapters.get(entry.fingerprint);
   if(!adapter){
    adapter=makeAdapter({...env,TALAWORKS_WORKER_STORAGE_ROUTES_REVIEWED:'true',
     TALAWORKS_USER_STORAGE_RELEASE:'user-session-v1',TALAWORKS_USER_STORAGE_INTEGRATION_REVIEWED:'true',
     TALAWORKS_CANONICAL_STORAGE_REVIEW:storageReview,TALAWORKS_CANONICAL_MANAGED_DESTINATIONS:JSON.stringify([config]),
     TALAWORKS_CANONICAL_BYOS_DESTINATIONS:'[]',TALAWORKS_CANONICAL_DESTINATION_MANIFEST:JSON.stringify([entry])});
    if(adapters.size>=64)adapters.delete(adapters.keys().next().value);
    adapters.set(entry.fingerprint,adapter);
   }
   return adapter.fetch(request,bindings,ctx);
  }catch(e){
   if(discovery)return base(request,bindings,ctx);
   return e instanceof Rejected?fail(e.status,e.message):fail(503,'SERVICE_UNAVAILABLE');
  }
 }};
}
