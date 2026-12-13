// Executed only by the disposable PG17 review harness, never a server entrypoint.
// No DSN, environment-derived connection options, actual credentials or live transport.
import assert from 'node:assert/strict';
import {lstatSync,realpathSync} from 'node:fs';
import {networkInterfaces} from 'node:os';
import pg from 'pg';
import {createBillingFixtureAdapter,BillingFixtureError,type BillingFixtureConnection} from '../src/http/billing-review-fixture-adapter.ts';
import {createBillingReviewService} from '../src/http/billing-review-service.ts';

const socket=process.argv[2];
assert.equal(process.argv.length,3);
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
function newClient(){
 return new pg.Client({host:socket,port:5432,user:'supabase_admin',database:'postgres',password:'',ssl:false,application_name:app,connectionTimeoutMillis:3000,query_timeout:15000});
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
type Fault={afterCommit?:boolean;afterQuote?:()=>void};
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
    if(statement.includes('fixture_api.quote('))fault.afterQuote?.();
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
async function main(){
 await observer.connect();
 const endpoint=await observer.query("SELECT current_setting('data_directory') AS data,current_setting('tw_review.disposable',true) AS marker,current_setting('listen_addresses') AS listen,current_setting('server_version_num')::int AS version,inet_server_addr() IS NULL AS unix,session_user AS role");
 const ep=endpoint.rows[0];assert.equal(ep.data,socket.slice(0,-7)+'/data');assert.equal(ep.marker,'d3-fixture-v1');assert.equal(ep.listen,'');assert.ok(ep.version>=170000&&ep.version<=179999);assert.equal(ep.unix,true);assert.equal(ep.role,'supabase_admin');
 assert.equal(await count('quote_drafts'),0);assert.equal(await count('invoice_drafts'),0);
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
 // Fresh transaction after committed session deletion, not an overlapping deletion race.
 await observer.query('DELETE FROM auth.sessions WHERE id=$1::uuid',[actor.sessionId]);
 await assert.rejects(service.execute(quoteCommand(75),async()=>actor,signal()),failKind('denied'));
 await assert.rejects(a.discover(actor,org,signal()),failKind('denied'));
 assert.equal(await count('quote_drafts'),2);assert.equal(await count('invoice_drafts'),1);
 const gates=await observer.query("SELECT (SELECT count(*) FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value='true'::jsonb)=0 AND NOT EXISTS(SELECT 1 FROM tw_attachment_http_private.registry) AND NOT EXISTS(SELECT 1 FROM tw_billing_private.invoice_drafts WHERE state<>'review-draft') AS closed");
 assert.equal(gates.rows[0].closed,true);
 await drain();
 console.log('PASS: fresh deleted-session denial and connection disposal; no payment or workflow activation');
}
try{await main();}finally{await Promise.all(closings);await observer.end();}
