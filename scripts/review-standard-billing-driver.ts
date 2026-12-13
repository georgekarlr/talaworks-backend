// Executed only by the disposable PG17 review harness, never a server entrypoint.
// No DSN, environment-derived connection options, actual credentials or live transport.
import assert from 'node:assert/strict';
import {lstatSync,realpathSync} from 'node:fs';
import {networkInterfaces} from 'node:os';
import pg from 'pg';
import {createBillingFixtureAdapter,BillingFixtureError,type BillingFixtureConnection} from '../src/http/billing-review-fixture-adapter.ts';
import {createBillingReviewService} from '../src/http/billing-review-service.ts';
import {createBillingReadService} from '../src/http/billing-review-read-service.ts';
import {BILLING_COMMAND_PATH,createBillingQuoteCommandService,createBillingInvoiceCommandService,createBillingClosureCommandService,createSuccessorQuoteCommandService,createSuccessorInvoiceCommandService,createSuccessorClosureCommandService} from '../src/http/billing-review-command-service.ts';
import {createOriginalLifecycleCommandCandidate,createBillingLifecycleCommandCandidate,createBillingInvoiceLifecycleCommandCandidate,createCompleteBillingLifecycleCommandCandidate} from '../src/workers/billing-command-candidate.ts';
import {createBillingReadCandidate} from '../src/workers/billing-read-candidate.ts';
import {BILLING_READ_PATH} from '../src/http/billing-review-read-service.ts';

const socket=process.argv[2];
const successorDiscovery=process.argv[3]==='--successor-discovery';
const successorClosure=process.argv[3]==='--successor-closure'||successorDiscovery;
const successorInvoice=process.argv[3]==='--successor-invoice'||successorClosure;
const successorCycle=process.argv[3]==='--successor-cycle'||successorInvoice;
const cycleClosure=process.argv[3]==='--cycle-closure'||successorCycle;
const invoiceJournal=process.argv[3]==='--invoice-journal'||cycleClosure;
const journalEnforcement=process.argv[3]==='--journal-enforcement'||invoiceJournal;
const journalReview=process.argv[3]==='--journal-review'||journalEnforcement;
const allocationReview=process.argv[3]==='--allocation-review'||journalReview;
const identityEligibility=process.argv[3]==='--identity-eligibility'||allocationReview;
const eligibility=process.argv[3]==='--eligibility'||identityEligibility;
const staffRecovery=process.argv[3]==='--staff-recovery'||eligibility;
const authorization=process.argv[3]==='--authorization'||staffRecovery;
assert.equal(process.argv.length,authorization?4:3);
assert.ok(typeof process.getuid==='function'&&process.getuid()!==0,'Unprivileged scratch process required');
assert.deepEqual(Object.keys(networkInterfaces()).sort(),['lo']);
assert.match(socket,/^\/tmp\/tw-d3-review-[A-Za-z0-9_]+\/socket$/);
assert.equal(realpathSync(socket),socket);
for(const path of [socket,socket.slice(0,-7)]){
 const st=lstatSync(path);assert.ok(st.isDirectory());assert.equal(st.uid,process.getuid());assert.equal(st.mode&0o077,0);
}
const socketStat=lstatSync(socket+'/.s.PGSQL.5432');
assert.ok(socketStat.isSocket());assert.equal(socketStat.uid,process.getuid());assert.equal(socketStat.mode&0o077,0);
const app='tw-billing-driver-fixture';
function newClient(applicationName=app){
 return new pg.Client({host:socket,port:5432,user:'supabase_admin',database:'postgres',password:'',ssl:false,application_name:applicationName,connectionTimeoutMillis:3000,query_timeout:15000});
}
const observer=newClient();
const id=(n:number)=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
const actor=Object.freeze({principalId:id(1),sessionId:id(101)});
const org=id(11),account=id(31),contract=id(41);
const quoteCommand=(n:number)=>({kind:'quote',organizationId:org,accountId:account,contractId:contract,requestId:id(n),additionalDatabaseGb:5,managedStorageTb:1,interval:'annual'});
const signal=()=>new AbortController().signal;
const failKind=(kind:string)=>(e:unknown)=>e instanceof BillingFixtureError&&e.kind===kind;
const closings:Promise<void>[]=[],closeErrors:unknown[]=[];
let opened=0,released=0;
type Fault={afterCommit?:boolean;afterQuote?:()=>void|Promise<void>;afterSuccessorReserve?:()=>Promise<void>;afterInvoice?:()=>Promise<void>;afterClose?:()=>Promise<void>};
function adapter(fault:Fault={}){
 return createBillingFixtureAdapter({async connect(){
  const client=newClient();
  try{await client.connect();}catch(e){await client.end().catch(()=>{});throw e;}
  opened++;
  let ended=false;
  const c:BillingFixtureConnection={
   async query(statement,parameters){
    assert.equal(ended,false);
    const r=await client.query(statement,parameters===undefined?undefined:[...parameters]);
    if((statement.includes('fixture_api.quote(')||statement.includes('fixture_api.journal_quote(')||statement.includes('fixture_api.successor_quote('))&&fault.afterQuote)await fault.afterQuote();
    if((statement.includes('fixture_api.successor_reserve(')||statement.includes('fixture_api.successor_invoice_reserve('))&&fault.afterSuccessorReserve)await fault.afterSuccessorReserve();
    if((statement.includes('fixture_api.invoice(')||statement.includes('fixture_api.journal_invoice(')||statement.includes('fixture_api.successor_invoice('))&&fault.afterInvoice)await fault.afterInvoice();
    if((statement.includes('fixture_api.close_cycle(')||statement.includes('fixture_api.successor_close('))&&fault.afterClose)await fault.afterClose();
    if(statement==='COMMIT'&&fault.afterCommit)throw Error('synthetic lost commit acknowledgment');
    return {rows:r.rows};
   },
   release(destroy){
    assert.equal(destroy,true);assert.equal(ended,false);ended=true;released++;
    closings.push(client.end().catch(e=>{closeErrors.push(e);}));
   }
  };
  return c;
 }});
}
async function drain(){
 await Promise.all(closings.splice(0));
 assert.equal(closeErrors.length,0);assert.equal(opened,released);
 const r=await observer.query("SELECT count(*)::int AS n FROM pg_stat_activity WHERE application_name=$1 AND pid<>pg_backend_pid()",[app]);
 assert.equal(r.rows[0].n,0,'No fixture connection may remain');
}
async function count(table:'quote_drafts'|'quote_scope_evidence'|'invoice_drafts'){
 const r=await observer.query('SELECT count(*)::int AS n FROM tw_billing_private.'+table);
 return r.rows[0].n;
}
// Bound every wait on an actual observed PostgreSQL session, not sleep alone.
async function waitActivity(applicationName:string,queryPart:string,blocked:boolean){
 const deadline=Date.now()+3500;
 while(Date.now()<deadline){
  const r=await observer.query("SELECT count(*)::int AS n FROM pg_stat_activity WHERE application_name=$1 AND position($2 in query)>0 AND CASE WHEN $3::boolean THEN wait_event_type='Lock' ELSE state='idle in transaction' END",[applicationName,queryPart,blocked]);
  if(r.rows[0].n===1)return;
  await new Promise(resolve=>setTimeout(resolve,20));
 }
 throw Error('Expected database transaction state not observed');
}
async function reverseRevocation(service:ReturnType<typeof createBillingReviewService>){
 const q=await service.execute(quoteCommand(76),async()=>actor,signal());
 const command={kind:'confirm-invoice',organizationId:org,accountId:account,quoteId:q.draftId,requestId:id(77),confirm:true};
 let resume!:()=>void;
 const hold=new Promise<void>(resolve=>{resume=resolve;});
 const heldService=createBillingReviewService(adapter({afterInvoice:()=>hold}));
 // Attach rejection handlers immediately; never leave a rejected background promise.
 const confirmed=heldService.execute(command,async()=>actor,signal()).then(value=>({value}),error=>({error}));
 const writer=newClient('tw-billing-revocation-writer');
 let revoke:Promise<{ok:boolean;error?:unknown}>|undefined;
 try{
  await waitActivity(app,'fixture_api.invoice(',false);
  await writer.connect();
  await writer.query('BEGIN');
  await writer.query("SET LOCAL lock_timeout='5s'");
  revoke=(async()=>{
   await writer.query('SELECT 1 FROM tw_identity.organizations WHERE id=$1::uuid FOR UPDATE',[org]);
   const r=await writer.query("UPDATE tw_identity.memberships SET status='revoked' WHERE org_id=$1::uuid AND principal_id=$2::uuid",[org,actor.principalId]);
   assert.equal(r.rowCount,1);
   await writer.query('COMMIT');
  })().then(()=>({ok:true}),error=>({ok:false,error}));
  await waitActivity('tw-billing-revocation-writer','FOR UPDATE',true);
  resume();
  const result=await confirmed;
  if('error' in result)throw result.error;
  assert.equal(result.value.payable,false);
  const revoked=await revoke;
  if(!revoked.ok)throw revoked.error;
  assert.equal(await count('invoice_drafts'),2);
  await assert.rejects(service.execute(command,async()=>actor,signal()),failKind('denied'));
  assert.equal(await count('invoice_drafts'),2);
  // Restore the synthetic fixture solely for the independent deletion-first race.
  const restored=await observer.query("UPDATE tw_identity.memberships SET status='active' WHERE org_id=$1::uuid AND principal_id=$2::uuid AND status='revoked'",[org,actor.principalId]);
  assert.equal(restored.rowCount,1);
  console.log('PASS: confirmation-first overlap; revocation waited, committed draft preserved, fresh revoked replay denied');
 }finally{
  resume();
  await confirmed;
  if(revoke)await revoke;
  await writer.end();
 }
}
async function staffChangeFirst(service:ReturnType<typeof createBillingReviewService>){
 const q=await service.execute(quoteCommand(79),async()=>actor,signal());
 const command={kind:'confirm-invoice',organizationId:org,accountId:account,quoteId:q.draftId,requestId:id(80),confirm:true};
 const writer=newClient('tw-billing-staff-writer');
 let contender:Promise<{ok:boolean;error?:unknown}>|undefined;
 try{
  await writer.connect();await writer.query('BEGIN');
  await writer.query("SET LOCAL lock_timeout='5s'");
  await writer.query('SELECT 1 FROM tw_identity.organizations WHERE id=$1::uuid FOR UPDATE',[org]);
  await writer.query("INSERT INTO tw_identity.group_grants(org_id,group_id,principal_id,preset) VALUES($1::uuid,$2::uuid,$3::uuid,'Viewer')",[org,id(21),id(3)]);
  contender=service.execute(command,async()=>actor,signal()).then(()=>({ok:true}),error=>({ok:false,error}));
  await waitActivity(app,'fixture_api.invoice(',true);
  await writer.query('COMMIT');
  const result=await contender;
  assert.equal(result.ok,false);assert.ok(failKind('conflict')(result.error));
  await assert.rejects(service.execute(command,async()=>actor,signal()),failKind('unavailable'));
  assert.equal(await count('invoice_drafts'),2);
  const current=await service.execute(quoteCommand(81),async()=>actor,signal());
  assert.ok('billableMembers' in current);assert.equal(current.billableMembers,3);assert.equal(current.monthlyTotalCents,4600);
  await observer.query('DELETE FROM tw_identity.group_grants WHERE org_id=$1::uuid AND group_id=$2::uuid AND principal_id=$3::uuid',[org,id(21),id(3)]);
  console.log('PASS: staff addition-first overlap; stale confirmation blocked, fresh quote counts added staff, synthetic grant removed');
 }finally{await writer.end();if(contender)await contender;}
}
// Each case starts from the same two-staff fixture and uses a distinct request.
// Group-grant replacement changes the exact staff set without changing its count.
async function eligibilityChanges(service:ReturnType<typeof createBillingReviewService>){
 const group=id(21),staff=id(2),replacement=id(3);
 const cases=[
  {name:'staff removal',request:84,mutation:"DELETE FROM tw_identity.group_grants WHERE org_id=$1::uuid AND group_id=$2::uuid AND principal_id=$3::uuid",args:[org,group,staff],
   restore:"INSERT INTO tw_identity.group_grants(org_id,group_id,principal_id,preset) VALUES($1::uuid,$2::uuid,$3::uuid,'Viewer')",restoreArgs:[org,group,staff],expected:1},
  {name:'same-count staff replacement',request:87,mutation:"UPDATE tw_identity.group_grants SET principal_id=$4::uuid WHERE org_id=$1::uuid AND group_id=$2::uuid AND principal_id=$3::uuid",args:[org,group,staff,replacement],
   restore:"UPDATE tw_identity.group_grants SET principal_id=$4::uuid WHERE org_id=$1::uuid AND group_id=$2::uuid AND principal_id=$3::uuid",restoreArgs:[org,group,replacement,staff],expected:2},
  {name:'staff membership revocation',request:90,mutation:"UPDATE tw_identity.memberships SET status='revoked' WHERE org_id=$1::uuid AND principal_id=$2::uuid",args:[org,staff],
   restore:"UPDATE tw_identity.memberships SET status='active' WHERE org_id=$1::uuid AND principal_id=$2::uuid",restoreArgs:[org,staff],expected:1},
  {name:'sponsored group archival',request:93,mutation:"UPDATE tw_identity.groups SET status='archived' WHERE org_id=$1::uuid AND id=$2::uuid",args:[org,group],
   restore:"UPDATE tw_identity.groups SET status='active' WHERE org_id=$1::uuid AND id=$2::uuid",restoreArgs:[org,group],expected:null},
  ...(identityEligibility?[
   {name:'staff principal lock',request:96,mutation:"UPDATE tw_identity.principals SET state='locked' WHERE id=$1::uuid",args:[staff],
    restore:"UPDATE tw_identity.principals SET state='active' WHERE id=$1::uuid",restoreArgs:[staff],expected:1},
   {name:'staff Auth soft deletion',request:99,mutation:"UPDATE auth.users SET deleted_at=clock_timestamp() WHERE id=$1::uuid",args:[staff],
    restore:"UPDATE auth.users SET deleted_at=NULL WHERE id=$1::uuid",restoreArgs:[staff],expected:1,auth:true},
   {name:'staff Auth ban',request:102,mutation:"UPDATE auth.users SET banned_until=clock_timestamp()+interval '1 day' WHERE id=$1::uuid",args:[staff],
    restore:"UPDATE auth.users SET banned_until=NULL WHERE id=$1::uuid",restoreArgs:[staff],expected:1,auth:true},
  ]:[]),
 ] as const;
 for(const scenario of cases){
  const q=await service.execute(quoteCommand(scenario.request),async()=>actor,signal());
  assert.ok('billableMembers' in q);assert.equal(q.billableMembers,2);
  const command={kind:'confirm-invoice',organizationId:org,accountId:account,quoteId:q.draftId,requestId:id(scenario.request+1),confirm:true};
  const prior=await count('invoice_drafts');
  const before=await observer.query('SELECT revision::text AS value FROM tw_billing_staff_fixture.revision WHERE org_id=$1::uuid',[org]);
  const writer=newClient('tw-billing-eligibility-writer');
  let contender:Promise<{ok:boolean;error?:unknown}>|undefined;
  try{
   await writer.connect();await writer.query('BEGIN');
   await writer.query("SET LOCAL lock_timeout='5s'");
   await writer.query('SELECT 1 FROM tw_identity.organizations WHERE id=$1::uuid FOR UPDATE',[org]);
   if('auth' in scenario&&scenario.auth)await writer.query('SET LOCAL ROLE supabase_auth_admin');
   const changed=await writer.query(scenario.mutation,[...scenario.args]);assert.equal(changed.rowCount,1);
   contender=service.execute(command,async()=>actor,signal()).then(()=>({ok:true}),error=>({ok:false,error}));
   await waitActivity(app,'fixture_api.invoice(',true);
   await writer.query('COMMIT');
   const result=await contender;assert.equal(result.ok,false);assert.ok(failKind('conflict')(result.error),scenario.name+' must serialize');
   const after=await observer.query('SELECT revision::text AS value FROM tw_billing_staff_fixture.revision WHERE org_id=$1::uuid',[org]);
   assert.equal(BigInt(after.rows[0].value),BigInt(before.rows[0].value)+1n);
   await assert.rejects(service.execute(command,async()=>actor,signal()),failKind('unavailable'));
   assert.equal(await count('invoice_drafts'),prior);
   if(scenario.expected===null){
    await assert.rejects(service.execute(quoteCommand(scenario.request+2),async()=>actor,signal()),failKind('unavailable'));
   }else{
    const fresh=await service.execute(quoteCommand(scenario.request+2),async()=>actor,signal());
    assert.ok('billableMembers' in fresh);assert.equal(fresh.billableMembers,scenario.expected);
    assert.equal(fresh.monthlyTotalCents,4400+100*(scenario.expected-1));
   }
   const restored=await observer.query(scenario.restore,[...scenario.restoreArgs]);assert.equal(restored.rowCount,1);
   const restoredRevision=await observer.query('SELECT revision::text AS value FROM tw_billing_staff_fixture.revision WHERE org_id=$1::uuid',[org]);
   assert.equal(BigInt(restoredRevision.rows[0].value),BigInt(after.rows[0].value)+1n);
   console.log('PASS: '+scenario.name+' first overlap; observed lock, stale confirmation rejected, fresh eligibility checked, revision advanced');
  }finally{await writer.end();if(contender)await contender;}
  await drain();
 }
}
async function allocationChangeFirst(service:ReturnType<typeof createBillingReviewService>){
 const q=await service.execute(quoteCommand(105),async()=>actor,signal());
 assert.ok('billableMembers' in q);assert.equal(q.billableMembers,2);
 const command={kind:'confirm-invoice',organizationId:org,accountId:account,quoteId:q.draftId,requestId:id(106),confirm:true};
 const before=await observer.query('SELECT revision::text AS value FROM tw_billing_staff_fixture.revision WHERE org_id=$1::uuid',[org]);
 const writer=newClient('tw-billing-allocation-writer');
 let contender:Promise<{ok:boolean;error?:unknown}>|undefined;
 const insert="INSERT INTO tw_billing_private.group_allocations(org_id,account_id,group_id,review_reference) VALUES($1::uuid,$2::uuid,$3::uuid,$4::uuid)";
 try{
  await writer.connect();await writer.query('BEGIN');await writer.query("SET LOCAL lock_timeout='5s'");
  await writer.query('SELECT 1 FROM tw_identity.organizations WHERE id=$1::uuid FOR UPDATE',[org]);
  const added=await writer.query(insert,[org,account,id(22),id(108)]);assert.equal(added.rowCount,1);
  contender=service.execute(command,async()=>actor,signal()).then(()=>({ok:true}),error=>({ok:false,error}));
  await waitActivity(app,'fixture_api.invoice(',true);
  await writer.query('COMMIT');
  const result=await contender;assert.equal(result.ok,false);assert.ok(failKind('conflict')(result.error));
  const after=await observer.query('SELECT revision::text AS value FROM tw_billing_staff_fixture.revision WHERE org_id=$1::uuid',[org]);
  assert.equal(BigInt(after.rows[0].value),BigInt(before.rows[0].value)+1n);
  await assert.rejects(service.execute(command,async()=>actor,signal()),failKind('unavailable'));
  const fresh=await service.execute(quoteCommand(107),async()=>actor,signal());
  assert.ok('billableMembers' in fresh);assert.equal(fresh.billableMembers,2);assert.equal(fresh.monthlyTotalCents,q.monthlyTotalCents);
  const evidence=await observer.query('SELECT quote_id::text AS id,cardinality(group_ids)::int AS groups,cardinality(staff_ids)::int AS staff FROM tw_billing_private.quote_scope_evidence WHERE quote_id IN ($1::uuid,$2::uuid)',[q.draftId,fresh.draftId]);
  assert.equal(evidence.rows.length,2);
  assert.deepEqual(evidence.rows.find(row=>row.id===q.draftId),{id:q.draftId,groups:1,staff:2});
  assert.deepEqual(evidence.rows.find(row=>row.id===fresh.draftId),{id:fresh.draftId,groups:2,staff:2});
  await assert.rejects(observer.query(insert,[org,account,id(22),id(109)]),(e:unknown)=>!!e&&typeof e==='object'&&'code' in e&&e.code==='23505');
  for(const statement of ["UPDATE tw_billing_private.group_allocations SET review_reference=$1::uuid WHERE group_id=$2::uuid","DELETE FROM tw_billing_private.group_allocations WHERE review_reference=$1::uuid AND group_id=$2::uuid"]){
   await assert.rejects(observer.query(statement,[id(108),id(22)]),(e:unknown)=>!!e&&typeof e==='object'&&'code' in e&&e.code==='23514');
  }
  assert.equal(await count('invoice_drafts'),2);
  const final=await observer.query('SELECT count(*)::int AS n FROM tw_billing_private.group_allocations');assert.equal(final.rows[0].n,2);
  const unchanged=await observer.query('SELECT revision::text AS value FROM tw_billing_staff_fixture.revision WHERE org_id=$1::uuid',[org]);assert.equal(unchanged.rows[0].value,after.rows[0].value);
  console.log('PASS: allocation insertion-first overlap; same staff count, changed group evidence, stale confirmation rejected, immutable allocation retained');
 }finally{await writer.end();if(contender)await contender;}
 await drain();
}
async function durableJournalReview(service:ReturnType<typeof createBillingReviewService>){
 const command=quoteCommand(110) as Parameters<ReturnType<typeof adapter>['journalReserve']>[1];
 const fresh=adapter();
 assert.equal(await fresh.journalLoad(actor,org,account,signal()),null);
 const prior=await count('quote_drafts');
 // A real committed reservation with a deliberately lost acknowledgment.
 await assert.rejects(adapter({afterCommit:true}).journalReserve(actor,command,signal()),failKind('unknown-outcome'));
 await drain();
 const recovered=adapter();
 const entry=await recovered.journalLoad(actor,org,account,signal());assert.ok(entry);
 assert.deepEqual(entry.command,command);assert.equal(entry.outcome.status,'not-observed');assert.equal(entry.outcome.draftId,null);
 assert.equal(await recovered.journalReserve(actor,command,signal()),'existing-reservation');
 assert.equal(await recovered.journalReserve(actor,{...command,requestId:id(111)},signal()),'blocked');
 assert.equal(await count('quote_drafts'),prior);
 await assert.rejects(recovered.journalLoad({principalId:id(2),sessionId:id(101)},org,account,signal()),failKind('denied'));
 const q=await service.execute(command,async()=>actor,signal());
 await drain();
 const historical=await adapter().journalLoad(actor,org,account,signal());assert.ok(historical);
 assert.deepEqual(historical.command,command);assert.equal(historical.outcome.status,'committed-review-draft');assert.equal(historical.outcome.draftId,q.draftId);assert.equal(historical.outcome.payable,false);
 assert.equal(await recovered.journalReserve(actor,command,signal()),'existing-reservation');
 assert.equal(await count('quote_drafts'),prior+1);
 const rows=await observer.query('SELECT count(*)::int AS n FROM tw_billing_journal_fixture.reservations');assert.equal(rows.rows[0].n,1);
 await assert.rejects(observer.query("UPDATE tw_billing_journal_fixture.reservations SET request_id=$1::uuid",[id(112)]),(e:unknown)=>!!e&&typeof e==='object'&&'code' in e&&e.code==='23514');
 await drain();
 console.log('PASS: durable synthetic journal reservation survives disconnected clients and lost commit acknowledgment; exact historical draft recovered without resubmission');
}
async function reconcileCommitted(a:ReturnType<typeof adapter>,invoice:Parameters<typeof a.reconcile>[1]){
 const committed=await a.reconcile(actor,quoteCommand(74) as Parameters<typeof a.reconcile>[1],signal());
 assert.equal(committed.status,'committed-review-draft');assert.equal(committed.payable,false);
 const stored=await observer.query('SELECT id::text AS id FROM tw_billing_private.quote_drafts WHERE request_id=$1::uuid',[id(74)]);
 assert.equal(committed.draftId,stored.rows[0].id);
 const missing=await a.reconcile(actor,quoteCommand(73) as Parameters<typeof a.reconcile>[1],signal());
 assert.equal(missing.status,'not-observed');assert.equal(missing.draftId,null);
 const confirmed=await a.reconcile(actor,invoice,signal());assert.equal(confirmed.status,'committed-review-draft');
 await assert.rejects(a.reconcile(actor,{...quoteCommand(74),additionalDatabaseGb:6} as Parameters<typeof a.reconcile>[1],signal()),failKind('unavailable'));
 await assert.rejects(a.reconcile({principalId:id(2),sessionId:id(101)},invoice,signal()),failKind('denied'));
 assert.equal(await count('quote_drafts'),2);assert.equal(await count('invoice_drafts'),1);
 console.log('PASS: scoped historical request reconciliation; exact committed identity, not-observed is nonterminal, no new draft');
}
async function invoiceDeletionFirst(service:ReturnType<typeof createBillingReviewService>){
 const q=await service.execute(quoteCommand(82),async()=>actor,signal());
 const command={kind:'confirm-invoice',organizationId:org,accountId:account,quoteId:q.draftId,requestId:id(83),confirm:true};
 const writer=newClient('tw-billing-session-delete-writer');
 let contender:Promise<{ok:boolean;error?:unknown}>|undefined;
 try{
  await writer.connect();await writer.query('BEGIN');await writer.query("SET LOCAL lock_timeout='5s'");
  const deleted=await writer.query('DELETE FROM auth.sessions WHERE id=$1::uuid',[actor.sessionId]);assert.equal(deleted.rowCount,1);
  contender=service.execute(command,async()=>actor,signal()).then(()=>({ok:true}),error=>({ok:false,error}));
  await waitActivity(app,'fixture_api.invoice(',true);await writer.query('COMMIT');
  const result=await contender;assert.equal(result.ok,false);assert.ok(failKind('conflict')(result.error)||failKind('denied')(result.error));
  await assert.rejects(service.execute(command,async()=>actor,signal()),failKind('denied'));
  assert.equal(await count('invoice_drafts'),2);
  console.log('PASS: session deletion-first invoice confirmation overlap; no additional invoice');
 }finally{await writer.end();if(contender)await contender;}
}
async function deletionFirst(service:ReturnType<typeof createBillingReviewService>){
 const writer=newClient('tw-billing-session-delete-writer');
 let contender:Promise<{ok:boolean;error?:unknown}>|undefined;
 try{
  await writer.connect();
  await writer.query('BEGIN');
  await writer.query("SET LOCAL lock_timeout='5s'");
  const deleted=await writer.query('DELETE FROM auth.sessions WHERE id=$1::uuid',[actor.sessionId]);
  assert.equal(deleted.rowCount,1);
  contender=service.execute(quoteCommand(78),async()=>actor,signal()).then(()=>({ok:true}),error=>({ok:false,error}));
  await waitActivity(app,'fixture_api.quote(',true);
  await writer.query('COMMIT');
  const result=await contender;
  assert.equal(result.ok,false,'A session deleted before confirmation may not authorize a draft');
  assert.ok(failKind('conflict')(result.error)||failKind('denied')(result.error));
  assert.equal(await count('quote_drafts'),3);assert.equal(await count('quote_scope_evidence'),3);
  console.log('PASS: session-deletion-first overlap; actual lock wait, denial or serialization conflict, no new draft');
 }finally{
  await writer.end();
  if(contender)await contender;
 }
}
// Independent 90-source mode. Baseline 89 mode still runs every earlier race.
async function journalEnforcementReview(){
 const a=adapter();
 const command=quoteCommand(113) as Parameters<typeof a.journalReserve>[1];
 const bound=createBillingReviewService({runCommitted:(who,cmd,abort)=>a.journalQuote(who,cmd,abort)});
 const unbound=createBillingReviewService(a);
 const execute=(raw:unknown)=>bound.execute(raw,async()=>actor,signal());
 assert.equal(await a.journalLoad(actor,org,account,signal()),null);
 await assert.rejects(execute(command),failKind('denied'));
 await assert.rejects(unbound.execute(command,async()=>actor,signal()),failKind('denied'));
 assert.equal(await count('quote_drafts'),0);
 assert.equal(await a.journalReserve(actor,command,signal()),'reserved');
 await assert.rejects(execute({...command,requestId:id(114)}),failKind('denied'));
 await assert.rejects(execute({...command,additionalDatabaseGb:6}),failKind('denied'));
 await assert.rejects(execute({...command,interval:'monthly'}),failKind('denied'));
 await assert.rejects(execute({...command,contractId:id(99)}),failKind('denied'));
 await assert.rejects(bound.execute(command,async()=>({principalId:id(2),sessionId:id(101)}),signal()),failKind('denied'));
 assert.equal(await count('quote_drafts'),0);
 // Real cancellation after insert rolls back both draft and scope evidence.
 const cancel=new AbortController();
 const cancelled=adapter({afterQuote:()=>cancel.abort()});
 const cancelService=createBillingReviewService({runCommitted:(who,cmd,abort)=>cancelled.journalQuote(who,cmd,abort)});
 await assert.rejects(cancelService.execute(command,async()=>actor,cancel.signal));
 assert.equal(await count('quote_drafts'),0);assert.equal(await count('quote_scope_evidence'),0);
 assert.equal((await a.journalLoad(actor,org,account,signal()))?.outcome.status,'not-observed');
 // Lose the actual successful COMMIT acknowledgment, then reconcile without writes.
 const uncertain=adapter({afterCommit:true});
 const unknownService=createBillingReviewService({runCommitted:(who,cmd,abort)=>uncertain.journalQuote(who,cmd,abort)});
 await assert.rejects(unknownService.execute(command,async()=>actor,signal()),failKind('unknown-outcome'));
 const entry=await a.journalLoad(actor,org,account,signal());assert.ok(entry);
 assert.equal(entry.outcome.status,'committed-review-draft');assert.equal(entry.outcome.payable,false);
 const replay=await execute(command);assert.equal(replay.draftId,entry.outcome.draftId);
 assert.equal(await count('quote_drafts'),1);assert.equal(await count('quote_scope_evidence'),1);
 const rows=await observer.query('SELECT count(*)::int AS n FROM tw_billing_journal_fixture.reservations');assert.equal(rows.rows[0].n,1);
 const invoice={kind:'confirm-invoice',organizationId:org,accountId:account,quoteId:replay.draftId,requestId:id(115),confirm:true};
 await assert.rejects(unbound.execute(invoice,async()=>actor,signal()),failKind('denied'));
 await assert.rejects(execute(invoice),failKind('unavailable'));
 assert.equal(await count('invoice_drafts'),0);
 await observer.query('DELETE FROM auth.sessions WHERE id=$1::uuid',[actor.sessionId]);
 await assert.rejects(execute(command),failKind('denied'));
 await assert.rejects(a.journalLoad(actor,org,account,signal()),failKind('denied'));
 const gates=await observer.query("SELECT (SELECT count(*) FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value='true'::jsonb)=0 AND NOT EXISTS(SELECT 1 FROM tw_attachment_http_private.registry) AS closed");assert.equal(gates.rows[0].closed,true);
 await drain();
 console.log('PASS: exact reserved quote enforcement; unbound and changed commands denied; cancellation rollback; lost commit recovered; invoice closed; deleted-session denial');
}

// Independent 91-source invoice handoff. The 90-source mode remains closed.
// Both orderings use real lock waits in the existing isolated 92-source mode.
// The first closure is deliberately cancelled, so the second can commit without
// deleting or resetting any immutable history. No new database grants or pins.
async function closureOverlap(command:Parameters<ReturnType<typeof adapter>['journalInvoice']>[1],quoteId:string,invoiceId:string){
 const a=adapter();
 const before=await observer.query('SELECT revision::text AS revision FROM tw_billing_staff_fixture.revision WHERE org_id=$1::uuid',[org]);
 let resumeInvoice!:()=>void;
 const holdInvoice=new Promise<void>(resolve=>{resumeInvoice=resolve;});
 const replay=adapter({afterInvoice:()=>holdInvoice}).journalInvoice(actor,command,signal()).then(value=>({value}),error=>({error}));
 const cancel=new AbortController();
 let closure:Promise<{value:unknown}|{error:unknown}>|undefined;
 try{
  await waitActivity(app,'fixture_api.journal_invoice(',false);
  closure=adapter({afterClose:async()=>{cancel.abort();}}).closeCycle(actor,org,account,quoteId,invoiceId,true,cancel.signal).then(value=>({value}),error=>({error}));
  await waitActivity(app,'fixture_api.close_cycle(',true);
  resumeInvoice();
  const executed=await replay;if('error' in executed)throw executed.error;
  assert.deepEqual(executed.value,{draftId:invoiceId});
  const result=await closure;assert.ok('error' in result,'Cancelled closure cannot succeed');
 }finally{resumeInvoice();await replay;if(closure)await closure;}
 await drain();
 assert.equal(await a.cycleLoad(actor,org,account,signal()),null);
 const rolledBack=await observer.query('SELECT revision::text AS revision FROM tw_billing_staff_fixture.revision WHERE org_id=$1::uuid',[org]);
 assert.equal(rolledBack.rows[0].revision,before.rows[0].revision);
 console.log('PASS: execution-first closure overlap; observed lock wait, replay preserved, cancelled closure and revision rolled back');
 let resumeClose!:()=>void;
 const holdClose=new Promise<void>(resolve=>{resumeClose=resolve;});
 const closing=adapter({afterClose:()=>holdClose,afterCommit:true}).closeCycle(actor,org,account,quoteId,invoiceId,true,signal()).then(value=>({value}),error=>({error}));
 let contender:Promise<{value:unknown}|{error:unknown}>|undefined;
 try{
  await waitActivity(app,'fixture_api.close_cycle(',false);
  contender=a.journalInvoice(actor,command,signal()).then(value=>({value}),error=>({error}));
  await waitActivity(app,'fixture_api.journal_invoice(',true);
  resumeClose();
  const lost=await closing;assert.ok('error' in lost&&failKind('unknown-outcome')(lost.error));
  const result=await contender;assert.ok('error' in result&&failKind('conflict')(result.error),'Stale execution must serialize after closure');
 }finally{resumeClose();await closing;if(contender)await contender;}
 await drain();
 assert.equal(await count('quote_drafts'),1);assert.equal(await count('invoice_drafts'),1);
 console.log('PASS: closure-first execution overlap; observed lock wait, stale execution conflicted, lost closure acknowledgment recovered by following checks');
}

// Observe both the held transaction and the contender's real lock wait.
// Always release the hold and await both settled operations on assertion failure.
async function successorOverlap<T,U>(part:string,first:(hold:Promise<void>)=>Promise<T>,second:()=>Promise<U>){
 let resume!:()=>void;
 const hold=new Promise<void>(resolve=>{resume=resolve;});
 const winner=first(hold).then(value=>({value}),error=>({error}));
 let contender:Promise<{value:U}|{error:unknown}>|undefined;
 try{
  await waitActivity(app,part,false);
  contender=second().then(value=>({value}),error=>({error}));
  await waitActivity(app,part,true);
  resume();
  const lost=await winner;assert.ok('error' in lost&&failKind('unknown-outcome')(lost.error));
  const result=await contender;assert.ok('error' in result&&failKind('conflict')(result.error),'Overlapping stale snapshot must conflict');
 }finally{resume();await winner;if(contender)await contender;}
 await drain();
}
async function readDiscoveredSuccessor(q:string|null,i:string|null,closed:boolean){
 if(!successorDiscovery)return;
 const result=await createBillingReadService(adapter()).read({kind:'cycle-history',organizationId:org,accountId:account,contractId:contract},async()=>actor,signal());
 assert.ok('successor' in result.payload);
 if(q===null){assert.equal(result.payload.successor,null);return;}
 const next=result.payload.successor;assert.ok(next);assert.equal(next.quote.cycleId,id(119));
 assert.equal(next.quote.outcome.status,q);assert.equal(next.invoice?.outcome.status??null,i);assert.equal(next.closure!==null,closed);
}
async function successorReview(priorQuoteId:string,priorInvoiceId:string){
 const a=adapter(),cycle=id(119);
 await readDiscoveredSuccessor(null,null,false);
 const command=quoteCommand(120) as Parameters<typeof a.journalReserve>[1];
 const reserveOp=(cycleId=cycle,raw=command)=>({kind:'reserve-successor-quote',confirm:true,cycleId,priorQuoteId,priorInvoiceId,command:raw});
 const executeOp=(raw:unknown=command,cycleId=cycle)=>({kind:'execute-successor-quote',confirm:true,cycleId,command:raw});
 const candidate=createBillingLifecycleCommandCandidate({apiOrigin:'https://api.fixture.test',frontendOrigin:'https://app.fixture.test',candidateReviewed:true,port:a,verify:async()=>actor,limit:async()=>true});
 const post=(raw:unknown)=>candidate(new Request('https://api.fixture.test'+BILLING_COMMAND_PATH,{method:'POST',headers:{authorization:'Bearer a.b.c',origin:'https://app.fixture.test','content-type':'application/json'},body:JSON.stringify(raw)}));
 const reserve=(x:ReturnType<typeof adapter>,cycleId=cycle,raw=command)=>successorDiscovery?createSuccessorQuoteCommandService(x).run(reserveOp(cycleId,raw),async()=>actor,signal()).then(v=>(v.payload as {status:string}).status):x.successorReserve(actor,cycleId,priorQuoteId,priorInvoiceId,raw,true,signal());
 const execute=(x:ReturnType<typeof adapter>,raw:unknown=command,abort=signal())=>createBillingReviewService({runCommitted:(who,cmd,s)=>x.successorQuote(who,cycle,cmd,s)}).execute(raw,async()=>actor,abort);
 if(successorDiscovery){assert.equal((await post(executeOp())).status,503);const bad=await post({...reserveOp(),priorInvoiceId:id(99)});assert.equal(bad.status,200);assert.equal((await bad.json()).payload.status,'blocked');}
 if(successorDiscovery)assert.equal((await post(reserveOp(id(121),{...command,requestId:id(121)}))).status,400);
 await assert.rejects(execute(a),failKind('denied'));
 assert.equal(await a.successorReserve(actor,cycle,priorQuoteId,id(99),command,true,signal()),'blocked');
 assert.equal(await reserve(a,cycle,{...command,requestId:id(116)}),'blocked');
 const revisionBefore=await observer.query('SELECT revision::text AS revision FROM tw_billing_staff_fixture.revision WHERE org_id=$1::uuid',[org]);
 await successorOverlap('fixture_api.successor_reserve(',hold=>reserve(adapter({afterSuccessorReserve:()=>hold,afterCommit:true})),()=>reserve(a,id(121),{...command,requestId:successorDiscovery?id(124):id(121)}));
 const revisionAfter=await observer.query('SELECT revision::text AS revision FROM tw_billing_staff_fixture.revision WHERE org_id=$1::uuid',[org]);
 assert.equal(BigInt(revisionAfter.rows[0].revision),BigInt(revisionBefore.rows[0].revision)+1n);
 const reservedRows=await observer.query('SELECT count(*)::int AS n FROM tw_billing_journal_fixture.successor_cycles');
 assert.equal(reservedRows.rows[0].n,1);
 await readDiscoveredSuccessor('not-observed',null,false);
 console.log('PASS: concurrent different successor reservations; observed lock wait, stale contender conflicted, exactly one reservation and revision increment');
 const stored=await a.successorLoad(actor,org,account,cycle,signal());
 assert.deepEqual(stored.command,command);assert.equal(stored.priorQuoteId,priorQuoteId);assert.equal(stored.priorInvoiceId,priorInvoiceId);assert.equal(stored.outcome.status,'not-observed');
 assert.equal(await reserve(a),'existing-reservation');
 if(successorDiscovery){const ack=await post(reserveOp());assert.equal(ack.status,200);const v=await ack.json();assert.equal(v.payload.status,'existing-reservation');assert.equal(v.cycleId,cycle);assert.equal(v.priorQuoteId,priorQuoteId);assert.equal(v.priorInvoiceId,priorInvoiceId);assert.equal((await post(executeOp(command,id(121)))).status,503);}
 assert.equal(await reserve(a,id(121)),'blocked');
 assert.equal(await reserve(a,cycle,{...command,additionalDatabaseGb:6}),'blocked');
 await assert.rejects(a.successorLoad(actor,org,account,id(121),signal()),failKind('denied'));
 await assert.rejects(execute(a,{...command,requestId:id(121)}),failKind('denied'));
 const cancel=new AbortController();
 await assert.rejects(execute(adapter({afterQuote:()=>cancel.abort()}),command,cancel.signal));
 assert.equal(await count('quote_drafts'),1);
 assert.equal((await a.successorLoad(actor,org,account,cycle,signal())).outcome.status,'not-observed');
 await successorOverlap('fixture_api.successor_quote(',hold=>successorDiscovery?createSuccessorQuoteCommandService(adapter({afterQuote:()=>hold,afterCommit:true})).run(executeOp(),async()=>actor,signal()):execute(adapter({afterQuote:()=>hold,afterCommit:true})),()=>execute(a));
 console.log('PASS: concurrent exact successor quotation; observed lock wait, stale contender conflicted, historical outcome recovered');
 const recovered=await adapter().successorLoad(actor,org,account,cycle,signal());
 assert.equal(recovered.outcome.status,'committed-review-draft');assert.equal(recovered.outcome.payable,false);assert.notEqual(recovered.outcome.draftId,priorQuoteId);
 assert.equal((await execute(a)).draftId,recovered.outcome.draftId);
 if(successorDiscovery){const response=await post(executeOp());assert.equal(response.status,200);const v=await response.json();assert.equal(v.cycleId,cycle);assert.equal(v.payload.draftId,recovered.outcome.draftId);assert.equal(v.payload.payable,false);console.log('PASS: explicit successor quotation HTTP transport and exact recovery without duplicate draft');}
 assert.equal(await count('quote_drafts'),2);assert.equal(await count('quote_scope_evidence'),2);assert.equal(await count('invoice_drafts'),1);
 assert.equal((await a.cycleLoad(actor,org,account,signal()))?.quoteId,priorQuoteId);
 assert.equal((await a.invoiceLoad(actor,org,account,signal()))?.outcome.draftId,priorInvoiceId);
 await assert.rejects(a.journalQuote(actor,command,signal()),failKind('denied'));
 await assert.rejects(a.invoiceReserve(actor,{kind:'confirm-invoice',organizationId:org,accountId:account,quoteId:recovered.outcome.draftId!,requestId:id(122),confirm:true},signal()),failKind('denied'));
 await assert.rejects(observer.query('DELETE FROM tw_billing_journal_fixture.successor_cycles'),(e:unknown)=>!!e&&typeof e==='object'&&'code' in e&&e.code==='23514');
 await drain();
 await readDiscoveredSuccessor('committed-review-draft',null,false);
 console.log('PASS: immutable successor quotation; exact predecessor retained, alternate cycle denied, rollback and lost commit recovery, no successor invoice yet');
 if(successorInvoice)await successorInvoiceReview(cycle,priorQuoteId,priorInvoiceId,recovered.outcome.draftId!);
}
async function successorInvoiceReview(cycle:string,priorQuoteId:string,priorInvoiceId:string,quoteId:string){
 const a=adapter();
 const cmd={kind:'confirm-invoice',organizationId:org,accountId:account,quoteId,requestId:id(122),confirm:true} as const;
 const reserveOp=(raw=cmd,cycleId=cycle)=>({kind:'reserve-successor-invoice',confirm:true,cycleId,command:raw});
 const executeOp=(raw:unknown=cmd,cycleId=cycle)=>({kind:'execute-successor-invoice',confirm:true,cycleId,command:raw});
 const candidate=createBillingInvoiceLifecycleCommandCandidate({apiOrigin:'https://api.fixture.test',frontendOrigin:'https://app.fixture.test',candidateReviewed:true,port:a,verify:async()=>actor,limit:async()=>true});
 const post=(raw:unknown)=>candidate(new Request('https://api.fixture.test'+BILLING_COMMAND_PATH,{method:'POST',headers:{authorization:'Bearer a.b.c',origin:'https://app.fixture.test','content-type':'application/json'},body:JSON.stringify(raw)}));
 const reserve=(x:ReturnType<typeof adapter>,raw=cmd)=>successorDiscovery?createSuccessorInvoiceCommandService(x).run(reserveOp(raw),async()=>actor,signal()).then(v=>(v.payload as {status:string}).status):x.successorInvoiceReserve(actor,cycle,raw,signal());
 const execute=(x:ReturnType<typeof adapter>,raw:unknown=cmd,abort=signal())=>createBillingReviewService({runCommitted:(who,c,s)=>x.successorInvoice(who,cycle,c,s)}).execute(raw,async()=>actor,abort);
 const load=()=>adapter().successorInvoiceLoad(actor,org,account,cycle,signal());
 if(successorDiscovery){assert.equal((await post(executeOp())).status,503);assert.equal((await post(reserveOp({...cmd,quoteId:priorQuoteId}))).status,503);assert.equal((await post(reserveOp(cmd,id(99)))).status,503);}
 assert.equal(await load(),null);
 if(successorClosure){
  assert.equal(await a.successorClosureLoad(actor,org,account,cycle,signal()),null);
  assert.equal(await a.successorClose(actor,org,account,cycle,quoteId,id(99),true,signal()),'blocked');
 }
 await assert.rejects(execute(a),failKind('denied'));
 await assert.rejects(reserve(a,{...cmd,quoteId:priorQuoteId}),failKind('denied'));
 await assert.rejects(a.successorInvoiceReserve(actor,id(99),cmd,signal()),failKind('denied'));
 for(const requestId of [id(116),id(117),id(120)])assert.equal(await reserve(a,{...cmd,requestId}),'blocked');
 const before=await observer.query('SELECT revision::text AS revision FROM tw_billing_staff_fixture.revision WHERE org_id=$1::uuid',[org]);
 await successorOverlap('fixture_api.successor_invoice_reserve(',hold=>reserve(adapter({afterSuccessorReserve:()=>hold,afterCommit:true})),()=>reserve(a,{...cmd,requestId:id(123)}));
 const after=await observer.query('SELECT revision::text AS revision FROM tw_billing_staff_fixture.revision WHERE org_id=$1::uuid',[org]);
 assert.equal(BigInt(after.rows[0].revision),BigInt(before.rows[0].revision)+1n);
 await readDiscoveredSuccessor('committed-review-draft','not-observed',false);
 const pending=await load();assert.ok(pending);assert.deepEqual(pending.command,cmd);assert.equal(pending.contractId,contract);assert.equal(pending.outcome.status,'not-observed');assert.equal(pending.priorInvoiceId,priorInvoiceId);
 assert.equal(await reserve(a),'existing-reservation');
 if(successorDiscovery){const ack=await post(reserveOp());assert.equal(ack.status,200);const v=await ack.json();assert.equal(v.cycleId,cycle);assert.equal(v.payload.status,'existing-reservation');assert.deepEqual(v.command,cmd);}
 assert.equal(await reserve(a,{...cmd,requestId:id(123)}),'blocked');
 await assert.rejects(execute(a,{...cmd,requestId:id(123)}),failKind('denied'));
 await assert.rejects(a.successorInvoiceLoad({principalId:id(2),sessionId:actor.sessionId},org,account,cycle,signal()),failKind('denied'));
 await observer.query("UPDATE tw_identity.principals SET state='locked' WHERE id=$1::uuid",[id(2)]);
 await assert.rejects(execute(a),failKind('unavailable'));
 assert.equal(await count('invoice_drafts'),1);
 await observer.query("UPDATE tw_identity.principals SET state='active' WHERE id=$1::uuid",[id(2)]);
 const cancel=new AbortController();
 await assert.rejects(execute(adapter({afterInvoice:async()=>{cancel.abort();}}),cmd,cancel.signal));
 assert.equal(await count('invoice_drafts'),1);assert.equal((await load())?.outcome.status,'not-observed');
 await successorOverlap('fixture_api.successor_invoice(',hold=>successorDiscovery?createSuccessorInvoiceCommandService(adapter({afterInvoice:()=>hold,afterCommit:true})).run(executeOp(),async()=>actor,signal()):execute(adapter({afterInvoice:()=>hold,afterCommit:true})),()=>execute(a));
 const committed=await load();assert.ok(committed);assert.equal(committed.outcome.status,'committed-review-draft');assert.equal(committed.outcome.payable,false);
 assert.notEqual(committed.outcome.draftId,priorInvoiceId);
 assert.equal((await execute(a)).draftId,committed.outcome.draftId);
 if(successorDiscovery){const ack=await post(executeOp());assert.equal(ack.status,200);const v=await ack.json();assert.equal(v.cycleId,cycle);assert.equal(v.payload.draftId,committed.outcome.draftId);assert.equal(v.payload.payable,false);assert.equal((await post(executeOp({...cmd,requestId:id(123)}))).status,503);console.log('PASS: successor invoice HTTP exact cycle and parent recovery without duplicate draft');}
 assert.equal(await count('invoice_drafts'),2);assert.equal(await count('quote_drafts'),2);
 assert.equal((await a.cycleLoad(actor,org,account,signal()))?.invoiceId,priorInvoiceId);
 assert.equal((await a.invoiceLoad(actor,org,account,signal()))?.outcome.draftId,priorInvoiceId);
 assert.equal((await a.successorLoad(actor,org,account,cycle,signal())).outcome.draftId,quoteId);
 const rows=await observer.query('SELECT count(*)::int AS n FROM tw_billing_journal_fixture.successor_invoice_reservations');assert.equal(rows.rows[0].n,1);
 await assert.rejects(observer.query('DELETE FROM tw_billing_journal_fixture.successor_invoice_reservations'),(e:unknown)=>!!e&&typeof e==='object'&&'code' in e&&e.code==='23514');
 await drain();
 await readDiscoveredSuccessor('committed-review-draft','committed-review-draft',false);
 console.log('PASS: successor invoice reservation and execution lock waits, exact replay, cancellation, stale eligibility, lost acknowledgment and distinct immutable nonpayable invoice history');
 if(successorClosure)await successorClosureReview(cycle,priorQuoteId,priorInvoiceId,quoteId,committed.outcome.draftId!,cmd);
}
async function successorClosureReview(cycle:string,priorQuoteId:string,priorInvoiceId:string,quoteId:string,invoiceId:string,cmd:Parameters<ReturnType<typeof adapter>['successorInvoice']>[2]){
 const a=adapter();
 const closeOp=(q=quoteId,i=invoiceId,c=cycle)=>({kind:'close-successor-cycle',confirm:true,cycleId:c,command:{organizationId:org,accountId:account,quoteId:q,invoiceId:i}});
 const candidate=createCompleteBillingLifecycleCommandCandidate({apiOrigin:'https://api.fixture.test',frontendOrigin:'https://app.fixture.test',candidateReviewed:true,port:a,verify:async()=>actor,limit:async()=>true});
 const post=(raw:unknown)=>candidate(new Request('https://api.fixture.test'+BILLING_COMMAND_PATH,{method:'POST',headers:{authorization:'Bearer a.b.c',origin:'https://app.fixture.test','content-type':'application/json'},body:JSON.stringify(raw)}));
 const close=(x:ReturnType<typeof adapter>,abort=signal())=>successorDiscovery?createSuccessorClosureCommandService(x).run(closeOp(),async()=>actor,abort).then(v=>v.payload.status):x.successorClose(actor,org,account,cycle,quoteId,invoiceId,true,abort);
 const load=()=>adapter().successorClosureLoad(actor,org,account,cycle,signal());
 assert.equal(await load(),null);
 await assert.rejects(a.successorClose(actor,org,account,cycle,quoteId,invoiceId,false as true,signal()),failKind('unavailable'));
 assert.equal(await a.successorClose(actor,org,account,cycle,quoteId,priorInvoiceId,true,signal()),'blocked');
 await assert.rejects(a.successorClose(actor,org,account,id(99),quoteId,invoiceId,true,signal()),failKind('denied'));
 if(successorDiscovery){assert.equal((await post({...closeOp(),confirm:false})).status,400);const wrong=await post(closeOp(quoteId,priorInvoiceId));assert.equal(wrong.status,200);assert.equal((await wrong.json()).payload.status,'blocked');assert.equal((await post(closeOp(quoteId,invoiceId,id(99)))).status,503);}
 const before=await observer.query('SELECT revision::text AS revision FROM tw_billing_staff_fixture.revision WHERE org_id=$1::uuid',[org]);
 const cancel=new AbortController();
 await assert.rejects(close(adapter({afterClose:async()=>{cancel.abort();}}),cancel.signal));
 assert.equal(await load(),null);
 const afterCancel=await observer.query('SELECT revision::text AS revision FROM tw_billing_staff_fixture.revision WHERE org_id=$1::uuid',[org]);
 assert.equal(afterCancel.rows[0].revision,before.rows[0].revision);
 await successorOverlap('fixture_api.successor_close(',hold=>close(adapter({afterClose:()=>hold,afterCommit:true})),()=>close(a));
 const closed=await load();
 assert.deepEqual(closed,{status:'closed',organizationId:org,accountId:account,cycleId:cycle,priorQuoteId,priorInvoiceId,quoteId,invoiceId,payable:false});
 assert.equal(await close(a),'already-closed');
 if(successorDiscovery){await readDiscoveredSuccessor('committed-review-draft','committed-review-draft',true);const ack=await post(closeOp());assert.equal(ack.status,200);const v=await ack.json();assert.equal(v.cycleId,cycle);assert.deepEqual(v.payload,{status:'already-closed',payable:false});}
 const after=await observer.query('SELECT revision::text AS revision FROM tw_billing_staff_fixture.revision WHERE org_id=$1::uuid',[org]);
 assert.equal(BigInt(after.rows[0].revision),BigInt(before.rows[0].revision)+1n);
 assert.equal(await a.successorClose(actor,org,account,cycle,quoteId,priorInvoiceId,true,signal()),'blocked');
 const q=quoteCommand(120) as Parameters<typeof a.journalReserve>[1];
 await assert.rejects(a.successorReserve(actor,cycle,priorQuoteId,priorInvoiceId,q,true,signal()),failKind('denied'));
 await assert.rejects(a.successorQuote(actor,cycle,q,signal()),failKind('denied'));
 await assert.rejects(a.successorInvoiceReserve(actor,cycle,cmd,signal()),failKind('denied'));
 await assert.rejects(a.successorInvoice(actor,cycle,cmd,signal()),failKind('denied'));
 if(successorDiscovery){for(const op of [{kind:'reserve-successor-quote',confirm:true,cycleId:cycle,priorQuoteId,priorInvoiceId,command:q},{kind:'execute-successor-quote',confirm:true,cycleId:cycle,command:q},{kind:'reserve-successor-invoice',confirm:true,cycleId:cycle,command:cmd},{kind:'execute-successor-invoice',confirm:true,cycleId:cycle,command:cmd}])assert.equal((await post(op)).status,503);console.log('PASS: terminal successor closure HTTP exact recovery and all later mutation denial');}
 assert.equal((await a.cycleLoad(actor,org,account,signal()))?.invoiceId,priorInvoiceId);
 assert.equal((await a.successorLoad(actor,org,account,cycle,signal())).outcome.draftId,quoteId);
 assert.equal((await a.successorInvoiceLoad(actor,org,account,cycle,signal()))?.outcome.draftId,invoiceId);
 await assert.rejects(a.successorClosureLoad({principalId:id(2),sessionId:actor.sessionId},org,account,cycle,signal()),failKind('denied'));
 await assert.rejects(observer.query('DELETE FROM tw_billing_journal_fixture.successor_closed_cycles'),(e:unknown)=>!!e&&typeof e==='object'&&'code' in e&&e.code==='23514');
 assert.equal(await count('quote_drafts'),2);assert.equal(await count('invoice_drafts'),2);
 await drain();
 const reader=createBillingReadService(a),verify=async()=>actor;
 const discovered=await reader.read({kind:'discover',organizationId:org},verify,signal());
 assert.ok(discovered.payload.references.some(r=>r.accountId===account&&r.contractId===contract));
 const readRequest={kind:'completed-history',organizationId:org,accountId:account,contractId:contract,cycleId:cycle} as const;
 const history=await reader.read(readRequest,verify,signal());
 assert.equal(history.kind,'completed-history');assert.ok('successor' in history.payload&&history.payload.successor);
 assert.equal(history.payload.successor.closure.invoiceId,invoiceId);assert.equal(history.payload.closure.invoiceId,priorInvoiceId);
 await assert.rejects(reader.read({...readRequest,contractId:id(99)},verify,signal()),failKind('denied'));
 await assert.rejects(reader.read(readRequest,async()=>({principalId:id(2),sessionId:actor.sessionId}),signal()),failKind('denied'));
 await drain();
 console.log('PASS: authorized single-transaction completed billing history and exact contract/payer denial');
 await readDiscoveredSuccessor('committed-review-draft','committed-review-draft',true);
 if(successorDiscovery){
  const q={kind:'cycle-history',organizationId:org,accountId:account,contractId:contract} as const;
  await assert.rejects(reader.read(q,async()=>({principalId:id(2),sessionId:actor.sessionId}),signal()),failKind('denied'));
  await assert.rejects(reader.read({...q,contractId:id(99)},verify,signal()),failKind('denied'));
  await assert.rejects(observer.query("SET ROLE tw_billing_review_fixture; SELECT * FROM tw_billing_journal_fixture.successor_cycles"),(e:unknown)=>!!e&&typeof e==='object'&&'code' in e&&e.code==='42501');
  await observer.query('RESET ROLE');
  console.log('PASS: authorized successor discovery and incomplete history through all stages without caller cycle ID');
 }
 console.log('PASS: terminal successor closure contention, cancellation, lost acknowledgment, immutable read-only histories and denial of further writes');
}
async function invoiceJournalReview(){
 const a=adapter();
 const quote=quoteCommand(116) as Parameters<typeof a.journalReserve>[1];
 const originalRead=async()=>createBillingReadService(a).read({kind:'journal-history',organizationId:org,accountId:account,contractId:contract},async()=>actor,signal());
 const expectOriginal=async(quoteStatus:string|null,invoiceStatus:string|null,closed:boolean)=>{
  if(!successorClosure)return;
  const result=await originalRead();assert.equal(result.kind,'journal-history');assert.ok('quote' in result.payload);
  assert.equal(result.payload.quote?.outcome.status??null,quoteStatus);
  assert.equal(result.payload.invoice?.outcome.status??null,invoiceStatus);
  assert.equal(result.payload.closure!==null,closed);
 };
 const makeService=(x:ReturnType<typeof adapter>)=>createBillingReviewService({runCommitted:(who,cmd,abort)=>cmd.kind==='quote'?x.journalQuote(who,cmd,abort):x.journalInvoice(who,cmd,abort)});
 const bound=makeService(a);
 const execute=(raw:unknown)=>bound.execute(raw,async()=>actor,signal());
 assert.equal(await a.invoiceLoad(actor,org,account,signal()),null);
 await expectOriginal(null,null,false);
 const operation=(kind:'reserve-quote'|'execute-quote',command=quote)=>({kind,confirm:true,command});
 const nativeCommand=(x:ReturnType<typeof adapter>)=>createBillingQuoteCommandService(x);
 const throughHttp=createOriginalLifecycleCommandCandidate({apiOrigin:'https://api.fixture.test',frontendOrigin:'https://app.fixture.test',candidateReviewed:true,port:a,verify:async()=>actor,limit:async()=>true});
 const post=(raw:unknown)=>throughHttp(new Request('https://api.fixture.test'+BILLING_COMMAND_PATH,{method:'POST',headers:{authorization:'Bearer a.b.c',origin:'https://app.fixture.test','content-type':'application/json'},body:JSON.stringify(raw)}));
 const readHttp=createBillingReadCandidate({apiOrigin:'https://api.fixture.test',frontendOrigin:'https://app.fixture.test',candidateReviewed:true,port:a,verify:async()=>actor,limit:async()=>true});
 const readCycle=async()=>{
  const res=await readHttp(new Request('https://api.fixture.test'+BILLING_READ_PATH,{method:'POST',headers:{authorization:'Bearer a.b.c',origin:'https://app.fixture.test','content-type':'application/json'},body:JSON.stringify({kind:'cycle-history',organizationId:org,accountId:account,contractId:contract})}));
  assert.equal(res.status,200);return (await res.json()).payload;
 };
 if(successorDiscovery){
  assert.equal((await readCycle()).quote,null);
  await assert.rejects(nativeCommand(a).run(operation('execute-quote'),async()=>actor,signal()),failKind('denied'));
  await assert.rejects(nativeCommand(adapter({afterCommit:true})).run(operation('reserve-quote'),async()=>actor,signal()),failKind('unknown-outcome'));
  await expectOriginal('not-observed',null,false);
  const pending=await readCycle();assert.deepEqual(pending.quote.command,quote);assert.equal(pending.quote.outcome.status,'not-observed');
  const replay=await post(operation('reserve-quote'));assert.equal(replay.status,200);assert.equal((await replay.json()).payload.status,'existing-reservation');
  await assert.rejects(nativeCommand(a).run(operation('execute-quote',{...quote,requestId:id(999)}),async()=>actor,signal()),failKind('denied'));
  await assert.rejects(nativeCommand(adapter({afterCommit:true})).run(operation('execute-quote'),async()=>actor,signal()),failKind('unknown-outcome'));
  await expectOriginal('committed-review-draft',null,false);
  const exact=await post(operation('execute-quote'));assert.equal(exact.status,200);
  const recovered=await exact.json();assert.equal(recovered.payload.payable,false);assert.equal(recovered.payload.requestId,quote.requestId);
  const observed=await readCycle();assert.equal(observed.quote.outcome.draftId,recovered.payload.draftId);assert.equal(observed.quote.outcome.status,'committed-review-draft');
  assert.equal(await count('quote_drafts'),1);
  console.log('PASS: HTTP journal refresh and exact command handoff after lost acknowledgment');
  console.log('PASS: authorized quote command candidate, exact journal reservation, lost acknowledgments recovered without duplicate draft');
 }else{
  assert.equal(await a.journalReserve(actor,quote,signal()),'reserved');
 }
 if(!successorDiscovery)await expectOriginal('not-observed',null,false);
 const q=await execute(quote);
 await expectOriginal('committed-review-draft',null,false);
 if(cycleClosure){
  assert.equal(await a.cycleLoad(actor,org,account,signal()),null);
  assert.equal(await a.closeCycle(actor,org,account,q.draftId,id(99),true,signal()),'blocked');
 }
 if(successorCycle)assert.equal(await a.successorReserve(actor,id(119),q.draftId,id(99),quoteCommand(120) as Parameters<typeof a.journalReserve>[1],true,signal()),'blocked');
 const command={kind:'confirm-invoice',organizationId:org,accountId:account,quoteId:q.draftId,requestId:id(117),confirm:true} as const;
 const closeOp=(invoiceId:string,quoteId=q.draftId)=>({kind:'close-original-cycle',confirm:true,command:{organizationId:org,accountId:account,quoteId,invoiceId}});
 if(successorDiscovery){const premature=await post(closeOp(id(99)));assert.equal(premature.status,200);assert.equal((await premature.json()).payload.status,'blocked');}
 await assert.rejects(execute(command),failKind('denied'));
 await assert.rejects(a.invoiceReserve(actor,{...command,quoteId:id(99)},signal()),failKind('denied'));
 // Missing explicit confirmation is rejected by the command parser.
 const connectionsBeforeInvalid=opened;
 assert.throws(()=>a.invoiceReserve(actor,{...command,confirm:false} as unknown as typeof command,signal()),RangeError);
 assert.equal(opened,connectionsBeforeInvalid,'Invalid confirmation must not connect');
 assert.equal(await a.invoiceLoad(actor,org,account,signal()),null);
 const unbound=createBillingReviewService(a);
 await assert.rejects(unbound.execute(command,async()=>actor,signal()),failKind('denied'));
 assert.equal(await count('invoice_drafts'),0);
 // An actual committed reservation survives a lost acknowledgment.
 const invoiceOp=(kind:'reserve-invoice'|'execute-invoice',c=command)=>({kind,confirm:true,command:c});
 const invoiceService=(x:ReturnType<typeof adapter>)=>createBillingInvoiceCommandService(x);
 if(successorDiscovery){
  await assert.rejects(invoiceService(a).run(invoiceOp('execute-invoice'),async()=>actor,signal()),failKind('denied'));
  await assert.rejects(invoiceService(a).run(invoiceOp('reserve-invoice',{...command,quoteId:id(99)}),async()=>actor,signal()),failKind('denied'));
  await assert.rejects(invoiceService(adapter({afterCommit:true})).run(invoiceOp('reserve-invoice'),async()=>actor,signal()),failKind('unknown-outcome'));
  const pending=await readCycle();assert.deepEqual(pending.invoice.command,command);assert.equal(pending.invoice.outcome.status,'not-observed');
  const response=await post(invoiceOp('reserve-invoice'));assert.equal(response.status,200);assert.equal((await response.json()).payload.status,'existing-reservation');
 }else await assert.rejects(adapter({afterCommit:true}).invoiceReserve(actor,command,signal()),failKind('unknown-outcome'));
 const entry=await a.invoiceLoad(actor,org,account,signal());assert.ok(entry);
 assert.equal(entry.contractId,contract);assert.deepEqual(entry.command,command);assert.equal(entry.outcome.status,'not-observed');
 await expectOriginal('committed-review-draft','not-observed',false);
 assert.equal(await a.invoiceReserve(actor,command,signal()),'existing-reservation');
 assert.equal(await a.invoiceReserve(actor,{...command,requestId:id(118)},signal()),'blocked');
 await assert.rejects(execute({...command,requestId:id(118)}),failKind('denied'));
 await assert.rejects(execute({...command,quoteId:id(99)}),failKind('denied'));
 await assert.rejects(a.invoiceLoad({principalId:id(2),sessionId:id(101)},org,account,signal()),failKind('denied'));
 // A changed staff scope must still deny execution after reservation.
 await observer.query("UPDATE tw_identity.principals SET state='locked' WHERE id=$1::uuid",[id(2)]);
 await assert.rejects(execute(command),failKind('unavailable'));
 if(successorDiscovery){assert.equal((await post(invoiceOp('execute-invoice'))).status,503);assert.equal((await readCycle()).invoice.outcome.status,'not-observed');}
 assert.equal(await count('invoice_drafts'),0);
 await observer.query("UPDATE tw_identity.principals SET state='active' WHERE id=$1::uuid",[id(2)]);
 const cancel=new AbortController();
 const cancelled=makeService(adapter({afterInvoice:async()=>{cancel.abort();}}));
 if(successorDiscovery)await assert.rejects(invoiceService(adapter({afterInvoice:async()=>{cancel.abort();}})).run(invoiceOp('execute-invoice'),async()=>actor,cancel.signal));
 else await assert.rejects(cancelled.execute(command,async()=>actor,cancel.signal));
 assert.equal(await count('invoice_drafts'),0);
 assert.equal((await a.invoiceLoad(actor,org,account,signal()))?.outcome.status,'not-observed');
 if(successorDiscovery)await assert.rejects(invoiceService(adapter({afterCommit:true})).run(invoiceOp('execute-invoice'),async()=>actor,signal()),failKind('unknown-outcome'));
 else await assert.rejects(makeService(adapter({afterCommit:true})).execute(command,async()=>actor,signal()),failKind('unknown-outcome'));
 const historical=await adapter().invoiceLoad(actor,org,account,signal());assert.ok(historical);
 assert.equal(historical.outcome.status,'committed-review-draft');assert.equal(historical.outcome.payable,false);
 assert.equal(historical.contractId,contract);assert.deepEqual(historical.command,command);
 const replay=await execute(command);assert.equal(replay.draftId,historical.outcome.draftId);assert.equal(replay.payable,false);
 if(successorDiscovery){
  const response=await post(invoiceOp('execute-invoice'));assert.equal(response.status,200);
  const out=await response.json();assert.equal(out.payload.draftId,replay.draftId);assert.equal(out.payload.payable,false);assert.deepEqual(out.command,command);
  const observed=await readCycle();assert.equal(observed.invoice.outcome.draftId,replay.draftId);
  assert.equal((await post(invoiceOp('execute-invoice',{...command,requestId:id(118)}))).status,503);
  console.log('PASS: invoice workspace handoff rejects changed staff scope and recovers cancelled or lost acknowledgment without duplicate invoice');
  console.log('PASS: invoice command transport exact parent, lost acknowledgments and single nonpayable draft');
 }
 await expectOriginal('committed-review-draft','committed-review-draft',false);
 assert.equal(await count('invoice_drafts'),1);assert.equal(await count('quote_drafts'),1);
 assert.equal((await a.journalLoad(actor,org,account,signal()))?.outcome.draftId,q.draftId);
 const rows=await observer.query('SELECT count(*)::int AS n FROM tw_billing_journal_fixture.invoice_reservations');assert.equal(rows.rows[0].n,1);
 await assert.rejects(observer.query('DELETE FROM tw_billing_journal_fixture.invoice_reservations'),(e:unknown)=>!!e&&typeof e==='object'&&'code' in e&&e.code==='23514');
 if(cycleClosure){
  assert.equal(await a.cycleLoad(actor,org,account,signal()),null);
  await assert.rejects(a.closeCycle(actor,org,account,q.draftId,replay.draftId,false as true,signal()),failKind('unavailable'));
  assert.equal(await a.closeCycle(actor,org,account,q.draftId,id(99),true,signal()),'blocked');
  const before=await observer.query('SELECT revision::text AS revision FROM tw_billing_staff_fixture.revision WHERE org_id=$1::uuid',[org]);
  if(successorDiscovery){
   const abort=new AbortController();const close=createBillingClosureCommandService(adapter({afterClose:async()=>{abort.abort();}}));
   await assert.rejects(close.run(closeOp(replay.draftId),async()=>actor,abort.signal));
   assert.equal((await readCycle()).closure,null);
   const bad=await post(closeOp(id(99)));assert.equal(bad.status,200);assert.equal((await bad.json()).payload.status,'blocked');
  }
  await closureOverlap(command,q.draftId,replay.draftId);
  const closed=await adapter().cycleLoad(actor,org,account,signal());
  assert.deepEqual(closed,{status:'closed',organizationId:org,accountId:account,quoteId:q.draftId,invoiceId:replay.draftId,payable:false});
  assert.equal(await a.closeCycle(actor,org,account,q.draftId,replay.draftId,true,signal()),'already-closed');
  if(successorDiscovery){
   const recovered=await readCycle();assert.equal(recovered.closure.invoiceId,replay.draftId);assert.equal(recovered.closure.quoteId,q.draftId);assert.equal(recovered.successor,null);
   const retry=await post(closeOp(replay.draftId));assert.equal(retry.status,200);assert.deepEqual((await retry.json()).payload,{status:'already-closed',payable:false});
   const wrong=await post(closeOp(id(99)));assert.equal(wrong.status,200);assert.equal((await wrong.json()).payload.status,'blocked');
   console.log('PASS: original lifecycle command closure cancellation, exact HTTP recovery and no implicit successor');
  }
  assert.equal(await a.closeCycle(actor,org,account,q.draftId,id(99),true,signal()),'blocked');
  const after=await observer.query('SELECT revision::text AS revision FROM tw_billing_staff_fixture.revision WHERE org_id=$1::uuid',[org]);
  assert.equal(BigInt(after.rows[0].revision),BigInt(before.rows[0].revision)+1n);
  await assert.rejects(execute(quote),failKind('denied'));
  await assert.rejects(execute(command),failKind('denied'));
  await assert.rejects(a.journalReserve(actor,quote,signal()),failKind('denied'));
  await assert.rejects(a.invoiceReserve(actor,command,signal()),failKind('denied'));
  if(successorDiscovery){assert.equal((await post(invoiceOp('reserve-invoice'))).status,503);assert.equal((await post(invoiceOp('execute-invoice'))).status,503);}
  assert.equal((await a.journalLoad(actor,org,account,signal()))?.outcome.draftId,q.draftId);
  assert.equal((await a.invoiceLoad(actor,org,account,signal()))?.outcome.draftId,replay.draftId);
  await assert.rejects(a.cycleLoad({principalId:id(2),sessionId:id(101)},org,account,signal()),failKind('denied'));
  await assert.rejects(observer.query('DELETE FROM tw_billing_journal_fixture.closed_cycles'),(e:unknown)=>!!e&&typeof e==='object'&&'code' in e&&e.code==='23514');
  assert.equal(await count('quote_drafts'),1);assert.equal(await count('invoice_drafts'),1);
  await expectOriginal('committed-review-draft','committed-review-draft',true);
  if(successorClosure)console.log('PASS: authorized original journal reads across empty, unresolved, committed and closed stages');
  console.log('PASS: immutable cycle closure; lost acknowledgment recovered; exact historical drafts preserved; further writes denied');
  if(successorCycle)await successorReview(q.draftId,replay.draftId);
 }
 await observer.query('DELETE FROM auth.sessions WHERE id=$1::uuid',[actor.sessionId]);
 await assert.rejects(execute(command),failKind('denied'));
 await assert.rejects(a.invoiceLoad(actor,org,account,signal()),failKind('denied'));
 if(cycleClosure)await assert.rejects(a.cycleLoad(actor,org,account,signal()),failKind('denied'));
 if(successorCycle)await assert.rejects(a.successorLoad(actor,org,account,id(119),signal()),failKind('denied'));
 if(successorInvoice)await assert.rejects(a.successorInvoiceLoad(actor,org,account,id(119),signal()),failKind('denied'));
 if(successorClosure)await assert.rejects(originalRead(),failKind('denied'));
 if(successorDiscovery){await assert.rejects(createBillingReadService(a).read({kind:'cycle-history',organizationId:org,accountId:account,contractId:contract},async()=>actor,signal()),failKind('denied'));assert.equal((await post(closeOp(replay.draftId))).status,503);}
 if(successorClosure){await assert.rejects(a.successorClosureLoad(actor,org,account,id(119),signal()),failKind('denied'));await assert.rejects(createBillingReadService(a).read({kind:'completed-history',organizationId:org,accountId:account,contractId:contract,cycleId:id(119)},async()=>actor,signal()),failKind('denied'));}
 const gates=await observer.query("SELECT (SELECT count(*) FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value='true'::jsonb)=0 AND NOT EXISTS(SELECT 1 FROM tw_attachment_http_private.registry) AND NOT EXISTS(SELECT 1 FROM tw_billing_private.invoice_drafts WHERE state<>'review-draft') AS closed");assert.equal(gates.rows[0].closed,true);
 await drain();
 console.log('PASS: exact invoice reservation handoff; original quote preserved; stale scope denied; cancellation rollback; lost acknowledgment recovery; deleted-session denial');
}

// Rollback-only database dispatcher experiment; function does not exist after
// this transaction. Existing 96 pinned SQL sources and fixture ACLs unchanged.
async function hostedDispatcherReview(){
 const version='2026.12-hosted-billing-transaction-v1';
 const claims=(who=actor)=>JSON.stringify({sub:who.principalId,session_id:who.sessionId,role:'authenticated',is_anonymous:false});
 await observer.query('BEGIN ISOLATION LEVEL SERIALIZABLE');
 try{
  await observer.query("SET LOCAL statement_timeout='10s'; SET LOCAL lock_timeout='5s'; SET LOCAL ROLE postgres");
  await observer.query(`CREATE FUNCTION tw_billing_review_fixture_api.hosted_dispatch(p_version text,p_operation jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $body$
DECLARE a uuid;s uuid;o uuid;b uuid;t uuid;cy uuid;rq uuid;qi uuid;ii uuid;pq uuid;pi uuid;
 k text;typ text;interval_name text;db integer;tb integer;
 x jsonb;c jsonb;expected jsonb;cmd jsonb;refs jsonb;q jsonb;i jsonb;cl jsonb;nq jsonb;ni jsonb;nc jsonb;next jsonb;result jsonb;
BEGIN
 PERFORM tw_billing_review_fixture_api.guard();
 IF p_version IS DISTINCT FROM '2026.12-hosted-billing-transaction-v1'
 OR jsonb_typeof(p_operation) IS DISTINCT FROM 'object'
 OR octet_length(p_operation::text)>2048
 THEN RAISE EXCEPTION 'Invalid billing operation' USING ERRCODE='22023'; END IF;
 a:=tw_identity.actor();
 s:=(current_setting('request.jwt.claims',true)::jsonb->>'session_id')::uuid;
 IF a IS NULL OR s IS NULL THEN RAISE EXCEPTION 'Billing access denied' USING ERRCODE='42501'; END IF;
 typ:=p_operation->>'kind';
 IF typ='read' THEN
  x:=p_operation->'request';k:=x->>'kind';o:=(x->>'organizationId')::uuid;
  expected:=jsonb_build_object('kind',k,'organizationId',o);
  IF k IN ('journal-history','cycle-history','completed-history') THEN
   b:=(x->>'accountId')::uuid;t:=(x->>'contractId')::uuid;
   expected:=expected||jsonb_build_object('accountId',b,'contractId',t);
   IF b IS NULL OR t IS NULL THEN RAISE EXCEPTION 'Invalid selection' USING ERRCODE='22023'; END IF;
   IF k='completed-history' THEN cy:=(x->>'cycleId')::uuid;expected:=expected||jsonb_build_object('cycleId',cy); END IF;
  ELSIF k IS DISTINCT FROM 'discover' THEN RAISE EXCEPTION 'Invalid read kind' USING ERRCODE='22023'; END IF;
  IF o IS NULL OR p_operation IS DISTINCT FROM jsonb_build_object('kind','read','request',expected) THEN RAISE EXCEPTION 'Invalid read envelope' USING ERRCODE='22023'; END IF;
  refs:=tw_billing_review_fixture_api.accounts(o);
  IF k='discover' THEN result:=refs;
  ELSE
   IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(refs) v WHERE v->>'accountId'=b::text AND v->>'contractId'=t::text)
   THEN RAISE EXCEPTION 'Billing access denied' USING ERRCODE='42501'; END IF;
   q:=tw_billing_review_fixture_api.journal_load(o,b);i:=tw_billing_review_fixture_api.invoice_load(o,b);cl:=tw_billing_review_fixture_api.cycle_load(o,b);
   result:=jsonb_build_object('references',refs,'quote',q,'invoice',i,'closure',cl);
   IF k='cycle-history' THEN
    nq:=tw_billing_review_fixture_api.successor_discover(o,b,t);
    IF nq IS NOT NULL AND nq<>'null'::jsonb THEN
     IF cl IS NULL OR cl='null'::jsonb OR nq->'command'->>'contractId' IS DISTINCT FROM t::text THEN RAISE EXCEPTION 'Invalid predecessor' USING ERRCODE='42501'; END IF;
     cy:=(nq->>'cycleId')::uuid;
     IF nq->'outcome'->>'status'='committed-review-draft' THEN ni:=tw_billing_review_fixture_api.successor_invoice_load(o,b,cy); END IF;
     IF ni IS NOT NULL AND ni<>'null'::jsonb THEN nc:=tw_billing_review_fixture_api.successor_closure_load(o,b,cy); END IF;
     next:=jsonb_build_object('quote',nq,'invoice',ni,'closure',nc);
    END IF;
    result:=result||jsonb_build_object('successor',next);
   ELSIF k='completed-history' THEN
    IF cl IS NULL OR cl='null'::jsonb THEN RAISE EXCEPTION 'Closure unavailable' USING ERRCODE='42501'; END IF;
    IF cy IS NOT NULL THEN
     nq:=tw_billing_review_fixture_api.successor_load(o,b,cy);ni:=tw_billing_review_fixture_api.successor_invoice_load(o,b,cy);nc:=tw_billing_review_fixture_api.successor_closure_load(o,b,cy);
     IF nc IS NULL OR nc='null'::jsonb THEN RAISE EXCEPTION 'Closure unavailable' USING ERRCODE='42501'; END IF;
     next:=jsonb_build_object('quote',nq,'invoice',ni,'closure',nc);
    END IF;
    result:=result||jsonb_build_object('successor',next);
   END IF;
  END IF;
 ELSIF typ='command' THEN
  x:=p_operation->'operation';k:=x->>'kind';c:=x->'command';
  o:=(c->>'organizationId')::uuid;b:=(c->>'accountId')::uuid;
  IF o IS NULL OR b IS NULL OR x->'confirm' IS DISTINCT FROM 'true'::jsonb THEN RAISE EXCEPTION 'Invalid command' USING ERRCODE='22023'; END IF;
  cmd:=jsonb_build_object('organizationId',o,'accountId',b);
  IF k IN ('reserve-quote','execute-quote','reserve-successor-quote','execute-successor-quote') THEN
   t:=(c->>'contractId')::uuid;rq:=(c->>'requestId')::uuid;db:=(c->>'additionalDatabaseGb')::integer;tb:=(c->>'managedStorageTb')::integer;interval_name:=c->>'interval';
   IF t IS NULL OR rq IS NULL OR db IS NULL OR db NOT BETWEEN 0 AND 100000 OR tb IS NULL OR tb NOT BETWEEN 0 AND 100000 OR interval_name IS NULL OR interval_name NOT IN ('monthly','annual') THEN RAISE EXCEPTION 'Invalid quote' USING ERRCODE='22023'; END IF;
   cmd:=cmd||jsonb_build_object('kind','quote','contractId',t,'requestId',rq,'additionalDatabaseGb',db,'managedStorageTb',tb,'interval',interval_name);
  ELSIF k IN ('reserve-invoice','execute-invoice','reserve-successor-invoice','execute-successor-invoice') THEN
   qi:=(c->>'quoteId')::uuid;rq:=(c->>'requestId')::uuid;
   IF qi IS NULL OR rq IS NULL OR qi=rq THEN RAISE EXCEPTION 'Invalid invoice' USING ERRCODE='22023'; END IF;
   cmd:=cmd||jsonb_build_object('kind','confirm-invoice','quoteId',qi,'requestId',rq,'confirm',true);
  ELSIF k IN ('close-original-cycle','close-successor-cycle') THEN
   qi:=(c->>'quoteId')::uuid;ii:=(c->>'invoiceId')::uuid;
   IF qi IS NULL OR ii IS NULL OR qi=ii THEN RAISE EXCEPTION 'Invalid closure' USING ERRCODE='22023'; END IF;
   cmd:=cmd||jsonb_build_object('quoteId',qi,'invoiceId',ii);
  ELSE RAISE EXCEPTION 'Invalid command kind' USING ERRCODE='22023'; END IF;
  expected:=jsonb_build_object('kind',k,'confirm',true,'command',cmd);
  IF k IN ('reserve-successor-quote','execute-successor-quote','reserve-successor-invoice','execute-successor-invoice','close-successor-cycle') THEN
   cy:=(x->>'cycleId')::uuid;
   IF cy IS NULL OR cy=rq OR cy=qi OR cy=ii THEN RAISE EXCEPTION 'Invalid cycle' USING ERRCODE='22023'; END IF;
   expected:=expected||jsonb_build_object('cycleId',cy);
   IF k='reserve-successor-quote' THEN
    pq:=(x->>'priorQuoteId')::uuid;pi:=(x->>'priorInvoiceId')::uuid;
    IF pq IS NULL OR pi IS NULL OR pq=pi OR pq IN (cy,rq) OR pi IN (cy,rq) THEN RAISE EXCEPTION 'Invalid predecessor' USING ERRCODE='22023'; END IF;
    expected:=expected||jsonb_build_object('priorQuoteId',pq,'priorInvoiceId',pi);
   END IF;
  END IF;
  IF p_operation IS DISTINCT FROM jsonb_build_object('kind','command','operation',expected) THEN RAISE EXCEPTION 'Invalid command envelope' USING ERRCODE='22023'; END IF;
  IF tw_billing_private.require_payer(o,b) IS DISTINCT FROM a THEN RAISE EXCEPTION 'Billing access denied' USING ERRCODE='42501'; END IF;
  CASE k
   WHEN 'reserve-quote' THEN result:=tw_billing_review_fixture_api.journal_reserve(o,b,rq,'quote',t,db,tb,interval_name,NULL::uuid)->'status';
   WHEN 'execute-quote' THEN result:=tw_billing_review_fixture_api.journal_quote(o,b,t,rq,db,tb,interval_name);
   WHEN 'reserve-invoice' THEN result:=tw_billing_review_fixture_api.invoice_reserve(o,b,qi,rq,true)->'status';
   WHEN 'execute-invoice' THEN result:=tw_billing_review_fixture_api.journal_invoice(o,b,qi,rq,true);
   WHEN 'close-original-cycle' THEN result:=tw_billing_review_fixture_api.close_cycle(o,b,qi,ii,true)->'status';
   WHEN 'reserve-successor-quote' THEN result:=tw_billing_review_fixture_api.successor_reserve(o,b,cy,pq,pi,t,rq,db,tb,interval_name,true)->'status';
   WHEN 'execute-successor-quote' THEN result:=tw_billing_review_fixture_api.successor_quote(o,b,cy,t,rq,db,tb,interval_name);
   WHEN 'reserve-successor-invoice' THEN result:=tw_billing_review_fixture_api.successor_invoice_reserve(o,b,cy,qi,rq,true)->'status';
   WHEN 'execute-successor-invoice' THEN result:=tw_billing_review_fixture_api.successor_invoice(o,b,cy,qi,rq,true);
   WHEN 'close-successor-cycle' THEN result:=tw_billing_review_fixture_api.successor_close(o,b,cy,qi,ii,true)->'status';
  END CASE;
 ELSE RAISE EXCEPTION 'Invalid operation' USING ERRCODE='22023'; END IF;
 IF result IS NULL OR octet_length(result::text)>64000 OR tw_identity.actor() IS DISTINCT FROM a
 OR (current_setting('request.jwt.claims',true)::jsonb->>'session_id')::uuid IS DISTINCT FROM s
 THEN RAISE EXCEPTION 'Billing result unavailable' USING ERRCODE='42501'; END IF;
 RETURN jsonb_build_object('version',p_version,'actor',jsonb_build_object('principalId',a,'sessionId',s),'operation',p_operation,'result',result);
END $body$;`);
  // Scratch RPC facade: caller role may reach only the gated boundary.
  // Neither a real authenticated grant nor a persistent gate is installed.
  await observer.query(`
REVOKE ALL ON FUNCTION tw_billing_review_fixture_api.hosted_dispatch(text,jsonb) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_billing_review_fixture;
CREATE TABLE tw_billing_journal_fixture.hosted_rpc_gate(singleton boolean PRIMARY KEY DEFAULT true CHECK(singleton),enabled boolean NOT NULL DEFAULT false);
INSERT INTO tw_billing_journal_fixture.hosted_rpc_gate(singleton) VALUES(true);
ALTER TABLE tw_billing_journal_fixture.hosted_rpc_gate ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE tw_billing_journal_fixture.hosted_rpc_gate FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_billing_review_fixture;
CREATE FUNCTION tw_billing_review_fixture_api.hosted_gated(p_version text,p_operation jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $gate$
DECLARE allowed boolean;
BEGIN
 PERFORM tw_billing_review_fixture_api.guard();
 PERFORM tw_identity.actor();
 SELECT enabled INTO allowed FROM tw_billing_journal_fixture.hosted_rpc_gate WHERE singleton FOR SHARE;
 IF allowed IS DISTINCT FROM true THEN RAISE EXCEPTION 'Billing RPC disabled' USING ERRCODE='42501'; END IF;
 RETURN tw_billing_review_fixture_api.hosted_dispatch(p_version,p_operation);
END $gate$;
CREATE FUNCTION public.tw_billing_review_transaction_v1(p_version text,p_operation jsonb) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path='' AS $rpc$
 SELECT tw_billing_review_fixture_api.hosted_gated(p_version,p_operation)
$rpc$;
REVOKE ALL ON FUNCTION tw_billing_review_fixture_api.hosted_gated(text,jsonb),public.tw_billing_review_transaction_v1(text,jsonb) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin;
GRANT USAGE ON SCHEMA public TO tw_billing_review_fixture;
GRANT EXECUTE ON FUNCTION tw_billing_review_fixture_api.hosted_gated(text,jsonb),public.tw_billing_review_transaction_v1(text,jsonb) TO tw_billing_review_fixture;
`);
  const acl=await observer.query(`SELECT
 NOT EXISTS(SELECT 1 FROM pg_roles r WHERE NOT r.rolsuper AND r.rolname<>'postgres' AND has_function_privilege(r.oid,'tw_billing_review_fixture_api.hosted_dispatch(text,jsonb)','EXECUTE'))
 AND NOT EXISTS(SELECT 1 FROM pg_roles r WHERE NOT r.rolsuper AND r.rolname NOT IN ('postgres','tw_billing_review_fixture') AND (has_function_privilege(r.oid,'tw_billing_review_fixture_api.hosted_gated(text,jsonb)','EXECUTE') OR has_function_privilege(r.oid,'public.tw_billing_review_transaction_v1(text,jsonb)','EXECUTE')))
 AND NOT EXISTS(SELECT 1 FROM pg_roles r WHERE NOT r.rolsuper AND r.rolname NOT IN ('postgres','pg_read_all_data','pg_write_all_data') AND (has_table_privilege(r.oid,'tw_billing_journal_fixture.hosted_rpc_gate','SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') OR has_any_column_privilege(r.oid,'tw_billing_journal_fixture.hosted_rpc_gate','SELECT,INSERT,UPDATE,REFERENCES')))
 AND (SELECT relrowsecurity FROM pg_class WHERE oid='tw_billing_journal_fixture.hosted_rpc_gate'::regclass)
 AND (SELECT NOT prosecdef FROM pg_proc WHERE oid='public.tw_billing_review_transaction_v1(text,jsonb)'::regprocedure)
 AND (SELECT prosecdef FROM pg_proc WHERE oid='tw_billing_review_fixture_api.hosted_gated(text,jsonb)'::regprocedure)
 AND (SELECT NOT enabled FROM tw_billing_journal_fixture.hosted_rpc_gate WHERE singleton)
 AS closed`);
  assert.equal(acl.rows[0].closed,true);
  await observer.query('RESET ROLE; SET LOCAL ROLE tw_billing_review_fixture');
  const bind=async(who=actor)=>observer.query("SELECT set_config('request.jwt.claims',$1,true),set_config('request.jwt.claim',$1,true),set_config('request.jwt.claim.sub',$2,true)",[claims(who),who.principalId]);
  await bind();
  const invoke=async(operation:unknown,v=version)=>{
   const response=await observer.query('SELECT public.tw_billing_review_transaction_v1($1::text,$2::jsonb) AS value',[v,JSON.stringify(operation)]);
   const value=response.rows[0].value;assert.equal(value.version,version);assert.deepEqual(value.actor,actor);assert.deepEqual(value.operation,operation);return value.result;
  };
  const read=(kind:string,extra:Record<string,unknown>={})=>invoke({kind:'read',request:{kind,organizationId:org,...(kind==='discover'?{}:{accountId:account,contractId:contract}),...extra}});
  const command=(kind:string,c:unknown,extra:Record<string,unknown>={})=>invoke({kind:'command',operation:{kind,confirm:true,command:c,...extra}});
  const deny=async(work:()=>Promise<unknown>)=>{
   await observer.query('SAVEPOINT dispatcher_negative');
   try{await assert.rejects(work);}finally{await observer.query('ROLLBACK TO SAVEPOINT dispatcher_negative; RELEASE SAVEPOINT dispatcher_negative');}
  };
  const denied=(e:unknown)=>!!e&&typeof e==='object'&&'code' in e&&e.code==='42501';
  const assertDenied=async(work:()=>Promise<unknown>)=>{
   await observer.query('SAVEPOINT permission_negative');
   try{await assert.rejects(work,denied);}finally{await observer.query('ROLLBACK TO SAVEPOINT permission_negative; RELEASE SAVEPOINT permission_negative');}
  };
  const discovery={kind:'read',request:{kind:'discover',organizationId:org}};
  const direct=(name:'hosted_dispatch'|'hosted_gated')=>observer.query(name==='hosted_dispatch'?'SELECT tw_billing_review_fixture_api.hosted_dispatch($1::text,$2::jsonb)':'SELECT tw_billing_review_fixture_api.hosted_gated($1::text,$2::jsonb)',[version,JSON.stringify(discovery)]);
  await assertDenied(()=>read('discover'));
  await assertDenied(()=>direct('hosted_gated'));
  await assertDenied(()=>direct('hosted_dispatch'));
  await assertDenied(()=>observer.query('UPDATE tw_billing_journal_fixture.hosted_rpc_gate SET enabled=true'));
  for(const role of ['anon','authenticated','service_role','authenticator','supabase_auth_admin'] as const){
   await assertDenied(async()=>{await observer.query('RESET ROLE; SET LOCAL ROLE '+role);await read('discover');});
  }
  // Explicitly enable only inside the enclosing scratch transaction; no
  // authenticated role acquires execution rights even during this positive test.
  await observer.query('RESET ROLE; SET LOCAL ROLE postgres; UPDATE tw_billing_journal_fixture.hosted_rpc_gate SET enabled=true WHERE singleton; RESET ROLE; SET LOCAL ROLE tw_billing_review_fixture');
  await assertDenied(()=>direct('hosted_dispatch'));
  await assertDenied(async()=>{await observer.query('RESET ROLE; SET LOCAL ROLE authenticated');await read('discover');});
  const q=quoteCommand(180),cy=id(181),sq=quoteCommand(182);
  assert.deepEqual(await read('discover'),[{accountId:account,contractId:contract,pricingVersion:'2026.12-standard-v1'}]);
  assert.equal((await read('cycle-history')).quote,null);
  await deny(()=>invoke({kind:'read',request:{kind:'discover',organizationId:org}},'wrong'));
  await deny(()=>read('cycle-history',{contractId:id(99)}));
  await deny(()=>command('reserve-quote',q,{confirm:false}));
  await deny(()=>command('reserve-quote',{...q,principalId:actor.principalId}));
  await deny(()=>command('execute-quote',q));
  await deny(async()=>{await bind({...actor,sessionId:id(999)});await read('discover');});
  assert.equal(await command('reserve-quote',q),'reserved');
  assert.equal((await read('journal-history')).quote.outcome.status,'not-observed');
  const qr=await command('execute-quote',q);
  const i={kind:'confirm-invoice',organizationId:org,accountId:account,quoteId:qr.draftId,requestId:id(183),confirm:true};
  assert.equal(await command('reserve-invoice',i),'reserved');
  const ir=await command('execute-invoice',i);
  const pair={organizationId:org,accountId:account,quoteId:qr.draftId,invoiceId:ir.draftId};
  assert.equal(await command('close-original-cycle',pair),'closed');
  assert.equal((await read('completed-history',{cycleId:null})).closure.invoiceId,ir.draftId);
  assert.equal((await read('cycle-history')).successor,null);
  await deny(()=>command('reserve-successor-quote',sq,{cycleId:sq.requestId,priorQuoteId:qr.draftId,priorInvoiceId:ir.draftId}));
  assert.equal(await command('reserve-successor-quote',sq,{cycleId:cy,priorQuoteId:qr.draftId,priorInvoiceId:ir.draftId}),'reserved');
  const sr=await command('execute-successor-quote',sq,{cycleId:cy});
  const si={...i,quoteId:sr.draftId,requestId:id(184)};
  assert.equal(await command('reserve-successor-invoice',si,{cycleId:cy}),'reserved');
  const sir=await command('execute-successor-invoice',si,{cycleId:cy});
  const sp={...pair,quoteId:sr.draftId,invoiceId:sir.draftId};
  assert.equal(await command('close-successor-cycle',sp,{cycleId:cy}),'closed');
  assert.equal(await command('close-successor-cycle',sp,{cycleId:cy}),'already-closed');
  const history=await read('cycle-history');
  assert.equal(history.closure.invoiceId,ir.draftId);assert.equal(history.successor.closure.invoiceId,sir.draftId);
  assert.deepEqual((await read('completed-history',{cycleId:cy})).successor.closure,history.successor.closure);
  await deny(()=>command('execute-successor-invoice',si,{cycleId:cy}));
  await deny(()=>command('execute-quote',q));
  await observer.query('RESET ROLE; SET LOCAL ROLE postgres; UPDATE tw_billing_journal_fixture.hosted_rpc_gate SET enabled=false WHERE singleton; RESET ROLE; SET LOCAL ROLE tw_billing_review_fixture');
  await assertDenied(()=>read('cycle-history'));
  await assertDenied(()=>command('close-successor-cycle',sp,{cycleId:cy}));
  console.log('PASS: scratch RPC default-disabled gate, exact ACL, direct bypass denial, enabled fixture lifecycle and reclosure');
 }finally{await observer.query('ROLLBACK');}
 assert.equal(await count('quote_drafts'),0);assert.equal(await count('invoice_drafts'),0);
 const absent=await observer.query("SELECT to_regprocedure('tw_billing_review_fixture_api.hosted_dispatch(text,jsonb)') IS NULL AND to_regprocedure('tw_billing_review_fixture_api.hosted_gated(text,jsonb)') IS NULL AND to_regprocedure('public.tw_billing_review_transaction_v1(text,jsonb)') IS NULL AND to_regclass('tw_billing_journal_fixture.hosted_rpc_gate') IS NULL AS absent");
 assert.equal(absent.rows[0].absent,true);
 console.log('PASS: rollback-only database dispatcher all read and command variants, canonical session, exact confirmation, ACL and terminal denial');
}

async function main(){
 await observer.connect();
 const endpoint=await observer.query("SELECT current_setting('data_directory') AS data,current_setting('tw_review.disposable',true) AS marker,current_setting('listen_addresses') AS listen,current_setting('server_version_num')::int AS version,inet_server_addr() IS NULL AS unix,session_user AS role");
 const ep=endpoint.rows[0];assert.equal(ep.data,socket.slice(0,-7)+'/data');assert.equal(ep.marker,'d3-fixture-v1');assert.equal(ep.listen,'');assert.ok(ep.version>=170000&&ep.version<=179999);assert.equal(ep.unix,true);assert.equal(ep.role,'supabase_admin');
 assert.equal(await count('quote_drafts'),0);assert.equal(await count('invoice_drafts'),0);
 if(successorDiscovery)await hostedDispatcherReview();
 if(invoiceJournal){await invoiceJournalReview();return;}
 if(journalEnforcement){await journalEnforcementReview();return;}
 const a=adapter(),service=createBillingReviewService(a);
 assert.deepEqual(await a.discover(actor,org,signal()),[{accountId:account,contractId:contract,pricingVersion:'2026.12-standard-v1'}]);
 await assert.rejects(a.discover(actor,id(99),signal()),failKind('denied'));
 await assert.rejects(a.discover({principalId:id(2),sessionId:id(101)},org,signal()),failKind('denied'));
 const q=await service.execute(quoteCommand(71),async()=>actor,signal());
 assert.equal(q.kind,'quote');assert.equal(q.payable,false);assert.ok('monthlyTotalCents' in q);
 assert.equal(q.monthlyTotalCents,4500);assert.equal(q.intervalTotalCents,54000);assert.equal(q.billableMembers,2);
 assert.deepEqual(await service.execute(quoteCommand(71),async()=>actor,signal()),q);
 await assert.rejects(service.execute({...quoteCommand(71),additionalDatabaseGb:6},async()=>actor,signal()),failKind('unavailable'));
 const invoice={kind:'confirm-invoice',organizationId:org,accountId:account,quoteId:q.draftId,requestId:id(72),confirm:true};
 const i=await service.execute(invoice,async()=>actor,signal());
 assert.equal(i.payable,false);assert.deepEqual(await service.execute(invoice,async()=>actor,signal()),i);
 assert.equal(await count('quote_drafts'),1);assert.equal(await count('quote_scope_evidence'),1);assert.equal(await count('invoice_drafts'),1);
 await drain();
 console.log('PASS: actual pg driver discovery, scoped quote projection, exact replay and invoice draft');
 // The transaction has genuinely inserted a draft when cancellation occurs.
 const controller=new AbortController();
 const cancelService=createBillingReviewService(adapter({afterQuote:()=>controller.abort()}));
 await assert.rejects(cancelService.execute(quoteCommand(73),async()=>actor,controller.signal));
 assert.equal(await count('quote_drafts'),1);assert.equal(await count('quote_scope_evidence'),1);
 // Inject acknowledgment loss only AFTER the real PostgreSQL COMMIT returns.
 const unknownService=createBillingReviewService(adapter({afterCommit:true}));
 await assert.rejects(unknownService.execute(quoteCommand(74),async()=>actor,signal()),failKind('unknown-outcome'));
 assert.equal(await count('quote_drafts'),2);assert.equal(await count('quote_scope_evidence'),2);
 const recovered=await service.execute(quoteCommand(74),async()=>actor,signal());
 const persisted=await observer.query('SELECT id::text AS id FROM tw_billing_private.quote_drafts WHERE request_id=$1::uuid',[id(74)]);
 assert.equal(persisted.rows.length,1);assert.equal(recovered.draftId,persisted.rows[0].id);assert.equal(await count('quote_drafts'),2);
 await drain();
 console.log('PASS: actual rollback on cancellation; injected lost acknowledgment after commit; exact replay recovers single draft');
 if(authorization){
  if(staffRecovery)await reconcileCommitted(a,invoice as Parameters<typeof a.reconcile>[1]);
  await reverseRevocation(service);
  await drain();
  if(staffRecovery){
   await staffChangeFirst(service);await drain();
   if(eligibility)await eligibilityChanges(service);
   if(allocationReview)await allocationChangeFirst(service);
   if(journalReview)await durableJournalReview(service);
   await invoiceDeletionFirst(service);
   if(journalReview)await assert.rejects(a.journalLoad(actor,org,account,signal()),failKind('denied'));
   await assert.rejects(a.reconcile(actor,invoice as Parameters<typeof a.reconcile>[1],signal()),failKind('denied'));
  }else await deletionFirst(service);
 }else{
  // Original independent baseline: fresh deletion, not an overlapping race.
  await observer.query('DELETE FROM auth.sessions WHERE id=$1::uuid',[actor.sessionId]);
 }
 await assert.rejects(service.execute(quoteCommand(75),async()=>actor,signal()),failKind('denied'));
 await assert.rejects(a.discover(actor,org,signal()),failKind('denied'));
 assert.equal(await count('quote_drafts'),journalReview?22:allocationReview?21:identityEligibility?19:eligibility?13:staffRecovery?6:authorization?3:2);assert.equal(await count('invoice_drafts'),authorization?2:1);
 const gates=await observer.query("SELECT (SELECT count(*) FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value='true'::jsonb)=0 AND NOT EXISTS(SELECT 1 FROM tw_attachment_http_private.registry) AND NOT EXISTS(SELECT 1 FROM tw_billing_private.invoice_drafts WHERE state<>'review-draft') AS closed");
 assert.equal(gates.rows[0].closed,true);
 await drain();
 console.log('PASS: fresh deleted-session denial and connection disposal; no payment or workflow activation');
}
try{await main();}finally{await Promise.all(closings);await observer.end();}
