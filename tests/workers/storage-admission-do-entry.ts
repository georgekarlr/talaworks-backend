// CI-only, never imported by the production entrypoint. Three local Durable
// Objects model admission, its prepared journal, and synthetic execution proof.
import {DurableObject} from 'cloudflare:workers';
import {durableAdmissionPersistence,type AdmissionObjectStorage} from '../../src/workers/durable-admission-persistence.ts';
import {createAdmissionAuthority,initialAdmissionRecord} from '../../src/workers/distributed-admission-authority.ts';
import {createPreparedCheckpointJournal,initialPreparedJournal,type PreparedTicket} from '../../src/workers/prepared-admission-journal.ts';
import {admissionCheckpoint,type Head} from '../../src/workers/admission-checkpoint.ts';
import {preparedAdmissionPersistence} from '../../src/workers/prepared-admission-persistence.ts';
import {createStorageEdgeAdmission} from '../../src/workers/storage-edge-admission.ts';
import {createStorageEdgeDispatcher} from '../../src/workers/storage-edge-policy.ts';
import type {AdmissionLease} from '../../src/workers/distributed-storage-admission.ts';
import type {VerifiedActor} from '../../src/storage/transfer-repository.ts';
type Authority=ReturnType<typeof createAdmissionAuthority>;
type Ordinary=Parameters<Authority['apply']>[0];
type Settlement=Parameters<Authority['settle']>[0];
const uid=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const config={authorityId:uid(100),policy:{storageLimit:1,cleanupLimit:1,leaseMs:300000}};
const seed=initialAdmissionRecord(config,100),clock=()=>100;
const name='edge-admission-ci',frontend='https://app.example.test';
const caps={fileLifecycle:true,attachmentTransfer:true,attachmentDownload:true,staffOutputPages:true,staffOutputTransfers:true,releasedOutputPages:true,approvalOutputDownloads:true,attachmentMultipart:true,staffMultipart:true};
type Mode='normal'|'hold'|'deny';
type Evidence={mode:Mode;released:boolean;calls:number;checks:number;active:boolean;lease?:AdmissionLease;complete:boolean;recovery?:AdmissionLease};
type RecoveryVariant='exact'|'fence'|'actor'|'session'|'kind'|'id'|'settled';
type JournalStub={provision:()=>Promise<void>;claim:(id:string)=>Promise<PreparedTicket>;prepare:(t:PreparedTicket,h:Head)=>Promise<boolean>;advance:(t:PreparedTicket,h:Head)=>Promise<boolean>;status:()=>Promise<unknown>};
type AdmissionStub={applyCommand:Authority['apply'];settleCommand:Authority['settle'];inspect:Authority['inspect'];provision:()=>Promise<void>};
type EvidenceStub={provision:()=>Promise<void>;configure:(mode:Mode)=>Promise<void>;release:()=>Promise<void>;perform:(lease:AdmissionLease)=>Promise<void>;verify:(command:Settlement,lease:AdmissionLease)=>Promise<boolean>;stageRecovery:()=>Promise<void>;recoveryCommand:(variant:RecoveryVariant)=>Promise<Settlement>;replayExecution:()=>Promise<void>;stats:()=>Promise<{calls:number;checks:number;active:boolean;complete:boolean}>};
type Namespace<T>={getByName:(name:string)=>T};
type Env=Record<string,unknown>&{ADMISSION:Namespace<AdmissionStub>;JOURNAL:Namespace<JournalStub>;EVIDENCE:Namespace<EvidenceStub>;EDGE_A?:{fetch:(r:Request)=>Promise<Response>};EDGE_B?:{fetch:(r:Request)=>Promise<Response>}};
const unavailable=()=>Response.json({error:'FIXTURE_UNAVAILABLE'},{status:503});
const port=(ctx:{storage:unknown})=>durableAdmissionPersistence(ctx.storage as AdmissionObjectStorage);
async function provision(ctx:{storage:unknown},raw:string){
 const s=ctx.storage as AdmissionObjectStorage;
 s.transactionSync(()=>{
  s.sql.exec('CREATE TABLE IF NOT EXISTS admission (id INTEGER PRIMARY KEY CHECK(id=1), value TEXT NOT NULL)');
  s.sql.exec('INSERT INTO admission VALUES(1,?)',raw);
 });
 await s.sync();
}
export class EdgeJournalFixture extends DurableObject<Env>{
 provision(){return provision(this.ctx,initialPreparedJournal(admissionCheckpoint(seed,config.authorityId)));}
 private journal(){return createPreparedCheckpointJournal(config.authorityId,port(this.ctx),async()=>{throw Error('fixture recovery disabled');}).journal;}
 claim(id:string){return this.journal().claim(id);}
 prepare(t:PreparedTicket,h:Head){return this.journal().prepare(t,h);}
 advance(t:PreparedTicket,h:Head){return this.journal().advance(t,h);}
 async status(){
  const s=this.ctx.storage as unknown as AdmissionObjectStorage;
  const rows=s.sql.exec('SELECT value FROM admission WHERE id=1').toArray();
  if(rows.length!==1||typeof rows[0].value!=='string')throw Error('fixture journal missing');
  const r=JSON.parse(rows[0].value);return {revision:r.head.revision,pending:r.pending!==null};
 }
}
export class EdgeAdmissionFixture extends DurableObject<Env>{
 provision(){return provision(this.ctx,seed);}
 private authority(){
  const stub=this.env.JOURNAL.getByName(name);
  return createAdmissionAuthority(config,preparedAdmissionPersistence(config.authorityId,port(this.ctx),{
   claim:id=>stub.claim(id),prepare:(t,h)=>stub.prepare(t,h),advance:(t,h)=>stub.advance(t,h)
  }),clock,async(c,l)=>{
   if(this.env.FIXTURE_PROVIDER_SETTLEMENT!=='true')return this.env.EVIDENCE.getByName(name).verify(c,l);
   // Separate local outbound fixture observes provider/RPC outcomes. Never
   // infer settlement from bridge success or from this Worker clock.
   const binding=this.env.SETTLEMENT as {fetch:(r:Request)=>Promise<Response>}|undefined;
   if(!binding||typeof binding.fetch!=='function')throw Error('fixture settlement binding unavailable');
   // The pinned July 2026 runtime supports manual, not redirect:error.
   // The exact status check below rejects every redirect without following it.
   const r=await binding.fetch(new Request('https://settlement.fixture.invalid/verify',{method:'POST',redirect:'manual',headers:{'content-type':'application/json'},body:JSON.stringify({command:c,lease:l})}));
   console.log('BRIDGE PROOF verifier status',r.status);
   return r.status===200&&(await r.json() as {verified?:boolean}).verified===true;
  });
 }
 async applyCommand(c:Ordinary){
  try{const r=await this.authority().apply(c);console.log('EDGE ADMISSION AUTHORITY',c.type,r.code);return r;}
  catch{console.log('EDGE ADMISSION AUTHORITY',c.type,'unavailable');throw Error('fixture authority unavailable');}
 }
 async settleCommand(c:Settlement){
  try{const r=await this.authority().settle(c);console.log('EDGE ADMISSION SETTLEMENT',r.code);return r;}
  catch{console.log('EDGE ADMISSION SETTLEMENT unavailable');throw Error('fixture settlement unavailable');}
 }
 inspect(){return this.authority().inspect();}
}
// This is a separate synthetic execution ledger, not a production cessation
// oracle. It records completion of its own fixture work, not an edge status.
export class EdgeEvidenceFixture extends DurableObject<Env>{
 private async read(){
  const s=await this.ctx.storage.get<Evidence>('execution');
  if(!s)throw Error('fixture evidence missing');
  return s;
 }
 async provision(){
  if(await this.ctx.storage.get('execution'))throw Error('fixture already provisioned');
  await this.ctx.storage.put('execution',{mode:'normal',released:false,calls:0,checks:0,active:false,complete:false} satisfies Evidence);
 }
 async configure(mode:Mode){
  const s=await this.read();if(s.active||!['normal','hold','deny'].includes(mode))throw Error('fixture configure');
  await this.ctx.storage.put('execution',{...s,mode,released:false});
 }
 async release(){
  const s=await this.read();if(!s.active||s.mode!=='hold')throw Error('fixture not held');
  await this.ctx.storage.put('execution',{...s,released:true});
 }
 async perform(lease:AdmissionLease){
  const s=await this.read();
  if(s.active||lease.phase!=='active'||!['read','write'].includes(lease.kind)||s.lease&&lease.fence<=s.lease.fence)throw Error('fixture lease');
  await this.ctx.storage.put('execution',{...s,calls:s.calls+1,active:true,complete:false,lease});
  const deadline=Date.now()+15000;
  let current=await this.read();
  while(current.mode==='hold'&&!current.released){
   if(Date.now()>=deadline)throw Error('fixture hold deadline');
   await new Promise<void>(r=>setTimeout(r,10));current=await this.read();
  }
  if(!current.active||current.lease?.leaseId!==lease.leaseId)throw Error('fixture drift');
  await this.ctx.storage.put('execution',{...current,active:false,complete:true});
 }
 async verify(c:Settlement,lease:AdmissionLease){
  const s=await this.read();
  await this.ctx.storage.put('execution',{...s,checks:s.checks+1});
  const keys=['leaseId','fence','principalId','sessionId','kind'] as const;
  if(!s.lease||s.active||!s.complete||!keys.every(k=>s.lease![k]===lease[k]&&c[k]===lease[k])||s.lease.expiresAt!==lease.expiresAt)return false;
  if(c.type==='reconciled'){
   // Explicit synthetic evidence only. Completion is irreversible in this
   // fixture, and perform() refuses old fences. Never generalize this to
   // remote provider cessation or hosted recovery authorization.
   const proof=s.recovery;
   return s.mode==='deny'&&lease.phase==='quarantined'&&s.lease.phase==='active'&&!!proof&&keys.every(k=>proof[k]===lease[k])&&proof.expiresAt===lease.expiresAt&&proof.phase==='active';
  }
  return c.type==='settled'&&s.mode!=='deny'&&s.lease.phase===lease.phase;
 }
 async stageRecovery(){
  const s=await this.read();
  if(s.active||!s.complete||s.mode!=='deny'||!s.lease||s.recovery)throw Error('fixture recovery unavailable');
  await this.ctx.storage.put('execution',{...s,recovery:{...s.lease}});
 }
 async recoveryCommand(variant:RecoveryVariant):Promise<Settlement>{
  const s=await this.read(),l=s.recovery??s.lease;
  if(!l||!['exact','fence','actor','session','kind','id','settled'].includes(variant))throw Error('fixture recovery reference');
  return {type:variant==='settled'?'settled':'reconciled',leaseId:variant==='id'?uid(999):l.leaseId,fence:variant==='fence'?l.fence+1:l.fence,principalId:variant==='actor'?uid(998):l.principalId,sessionId:variant==='session'?uid(997):l.sessionId,kind:variant==='kind'?(l.kind==='read'?'write':'read'):l.kind};
 }
 async replayExecution(){
  const s=await this.read();if(!s.recovery)throw Error('fixture recovery missing');
  // Explicitly test that a delayed old execution cannot resume.
  await this.perform(s.recovery);
 }
 async stats(){const {calls,checks,active,complete}=await this.read();return {calls,checks,active,complete};}
}
const verify=async(token:string):Promise<VerifiedActor>=>{
 const match=/^fixture-edge-actor-([123])-000000000000$/.exec(token);
 if(!match)throw Error('fixture actor');const n=Number(match[1]);
 return {principalId:uid(n),sessionId:uid(n+10)};
};
let dispatch:ReturnType<typeof createStorageEdgeDispatcher>|undefined;
function edge(env:Env){
 if(dispatch)return dispatch;
 // Only private fixture bindings select the authority. No caller lease fields.
 // Resolve a new stub in each RPC call; never retain a request-scoped
 // stub inside the isolate-local dispatcher.
 const authority={
  async apply(c:Ordinary){try{return await env.ADMISSION.getByName(name).applyCommand(c);}catch{console.log('EDGE RPC apply unavailable',c.type);throw Error('fixture apply unavailable');}},
  async settle(c:Settlement){try{return await env.ADMISSION.getByName(name).settleCommand(c);}catch{console.log('EDGE RPC settle unavailable');throw Error('fixture settle unavailable');}}
 };
 dispatch=createStorageEdgeDispatcher(frontend,caps,async token=>{const actor=await verify(token);console.log('EDGE ACTOR verified');return actor;},async(req,actor,lease)=>{
  const path=new URL(req.url).pathname;
  if(path.endsWith('/attachments')){
   if(lease)throw Error('unexpected local lease');return Response.json({items:[]});
  }
  const kind=path.endsWith('/transfer')?'write':'read';
  if(!lease||lease.principalId!==actor.principalId||lease.sessionId!==actor.sessionId||lease.kind!==kind)throw Error('fixture scope');
  if(kind==='write'){
   const bytes=new Uint8Array(await req.arrayBuffer());
   if(bytes.length!==1||bytes[0]!==42)throw Error('fixture request bytes');
  }
  await env.EVIDENCE.getByName(name).perform(lease);
  if(path.endsWith('/download'))return new Response(Uint8Array.of(42),{headers:{'content-type':'application/octet-stream','content-disposition':'attachment','x-talaworks-verified-length':'1'}});
  return Response.json({ok:true});
 },createStorageEdgeAdmission(authority,clock));
 return dispatch;
}
export default{
 async fetch(request:Request,env:Env){
  try{
   const u=new URL(request.url);
   // Operator fixture only, accessible solely through the local authority worker.
   if(env.FIXTURE_ROLE==='authority'){
    // CI-only ingress selects a named edge using fixed private service
    // bindings. Strip fixture routing metadata before the exact edge policy.
    // Separate loopback transport diagnostic. The fixed opt-in CI binding
    // allows a real local HTTP client to disconnect; the production origin
    // is reconstructed only here, never in the candidate or live policy.
    const loopback=env.FIXTURE_LOOPBACK_CANCEL==='true'&&u.protocol==='http:'&&u.hostname==='127.0.0.1'&&request.method==='POST'&&!u.search&&u.pathname.startsWith('/__fixture_cancel/api/v1/data-submissions/')&&u.pathname.endsWith('/transfer');
    if(u.origin==='https://talaworks-api.ceintelly.com'||loopback){
     const target=request.headers.get('x-fixture-edge');
     const binding=target==='a'?env.EDGE_A:target==='b'?env.EDGE_B:undefined;
     if(!binding)return unavailable();
     const headers=new Headers(request.headers);headers.delete('x-fixture-edge');
     if(loopback){
      const canonical='https://talaworks-api.ceintelly.com'+u.pathname.slice('/__fixture_cancel'.length);
      const forwarded=new Request(canonical,request);
      return binding.fetch(new Request(forwarded,{headers}));
     }
     return binding.fetch(new Request(request,{headers}));
    }
    if(u.origin!=='https://ci.invalid'||u.pathname!=='/fixture'||request.method!=='POST')return unavailable();
    const input=await request.json() as {action:string;mode?:Mode;variant?:RecoveryVariant};
    const a=env.ADMISSION.getByName(name),j=env.JOURNAL.getByName(name),e=env.EVIDENCE.getByName(name);
    switch(input.action){
     case 'provision':await a.provision();await j.provision();await e.provision();return Response.json({ok:true});
     case 'configure':await e.configure(input.mode!);return Response.json({ok:true});
     case 'release':await e.release();return Response.json({ok:true});
     case 'stats':return Response.json(await e.stats());
     // Dedicated local-only operator fixture; disabled for actual HTTP
     // provider fixtures. No public storage route or caller lease fields.
     case 'stageRecovery':
      if(env.FIXTURE_RECOVERY!=='true'||env.FIXTURE_PROVIDER_SETTLEMENT==='true')return unavailable();
      await e.stageRecovery();return Response.json({ok:true});
     case 'reconcile':
      if(env.FIXTURE_RECOVERY!=='true'||env.FIXTURE_PROVIDER_SETTLEMENT==='true')return unavailable();
      return Response.json(await a.settleCommand(await e.recoveryCommand(input.variant??'exact')));
     case 'replayExecution':
      if(env.FIXTURE_RECOVERY!=='true'||env.FIXTURE_PROVIDER_SETTLEMENT==='true')return unavailable();
      await e.replayExecution();return Response.json({ok:true});
     case 'reconcileProvider':
     case 'reconcileProviderLostAck': {
      // Only the private synthetic provider fixture constructs this command.
      // Do not expose lease references or an operator API in production.
      if(env.FIXTURE_PROVIDER_RECOVERY!=='true'||env.FIXTURE_PROVIDER_SETTLEMENT!=='true')return unavailable();
      const binding=env.SETTLEMENT as {fetch:(r:Request)=>Promise<Response>}|undefined;
      if(!binding||typeof binding.fetch!=='function')return unavailable();
      const r=await binding.fetch(new Request('https://settlement.fixture.invalid/recovery-command',{method:'POST',redirect:'manual',headers:{'content-type':'application/json'},body:JSON.stringify({variant:input.variant??'exact'})}));
      if(r.status!==200)return unavailable();
      const c=await r.json() as Settlement;
      if(c?.type!=='reconciled')return unavailable();
      const result=await a.settleCommand(c);
      // Simulate a lost acknowledgement only after the prepared release
      // has returned; never undo or retry the committed release.
      if(input.action==='reconcileProviderLostAck'&&result.code==='released')return unavailable();
      return Response.json(result);
     }
     case 'inspect':return Response.json(await a.inspect());
     case 'journal':return Response.json(await j.status());
     default:return unavailable();
    }
   }
   if(env.FIXTURE_ROLE!=='edge')return unavailable();
   const result=await edge(env)(request,env);
   console.log('EDGE RESULT',result.status,'canonicalOrigin',u.origin==='https://talaworks-api.ceintelly.com','ipPresent',request.headers.has('cf-connecting-ip'));
   return result;
  }catch{console.log('EDGE FIXTURE unavailable');return unavailable();}
 }
};
