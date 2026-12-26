// Offline-only integration fixture. No credentials, external fetches or production database.
import {nativeSession} from '../tests/fixtures/native-session.ts';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {createRequire} from 'node:module';
import {createHmac,randomUUID} from 'node:crypto';
import {once} from 'node:events';
import {DatabaseSync} from 'node:sqlite';
import {reviewedAnnualCheckout} from '../src/workers/annual-billing-boundary.ts';
import {bindCheckout} from '../src/http/annual-checkout.ts';
import {createApp} from '../src/http/app.ts';
import {privateCheckout,scheduledReconciliation} from '../tests/fixtures/private-annual-runtime.ts';
import {annualStore} from '../src/billing/annual-store.ts';
import {createAnnualCheckoutService} from '../src/billing/annual-checkout-service.ts';
import {receivePaymongo,paymongoPath} from '../tests/fixtures/paymongo-webhook.mjs';

const require=createRequire(import.meta.url);
const {PGlite}=require(process.env.TALAWORKS_TEST_PGLITE||'@electric-sql/pglite');
const sql=name=>readFileSync(new URL('../docs/sql/'+name+'.sql',import.meta.url),'utf8');
const origin='https://app.example.test';
const user=randomUUID(),org=randomUUID();
const settings={url:'https://provider.example.test',publishableKey:'sb_publishable_fixture',allowedOrigin:origin};
const key=randomUUID();
async function prepare(db){
  const renewals=sql('annual-renewals');
  // Minimal dependencies for the unmodified review, claim and settlement procedures.
  await db.exec(`
    create role anon; create role authenticated; create role service_role;
    create schema tw_identity; create schema tw_billing_private;
    create table tw_identity.organizations(id uuid primary key,owner_id uuid,status text);
    create table tw_identity.memberships(org_id uuid,principal_id uuid,status text);
    create table tw_identity.organization_database_quota_v1(org_id uuid primary key,additional_gb int);
    insert into tw_identity.organizations values('${org}','${user}','active');
    insert into tw_identity.memberships values('${org}','${user}','active');
    insert into tw_identity.organization_database_quota_v1 values('${org}',0);
    create function tw_identity.actor() returns uuid language sql as $$select '${user}'::uuid$$;
    create function tw_billing_private.deny_invoice_history_change() returns trigger language plpgsql as $$begin raise exception 'immutable';end$$;
    create table tw_billing_private.organization_invoices(invoice_id uuid primary key,org_id uuid,payer_id uuid,request_key uuid,
      billable_members int,additional_database_gb int,managed_storage_tb int,period_start timestamptz,period_end timestamptz,
      interval_months int,payable_currency text,payable_minor bigint,approved_quote_reference text,merchant_reference text,created_at timestamptz);
    create table tw_billing_private.organization_checkout_binding(invoice_id uuid primary key,merchant_reference text,checkout_id text unique);
    create function tw_billing_private.bind_approved_checkout(uuid,text,text) returns void language sql as
      $$insert into tw_billing_private.organization_checkout_binding values ($1,$2,$3)$$;
    create table tw_billing_private.organization_payment_receipts(invoice_id uuid primary key,provider text,merchant_reference text,
      provider_payment_id text unique,provider_checkout_id text unique,provider_event_id text unique,paid_minor bigint,currency text,paid_at timestamptz);
    create table tw_billing_private.organization_entitlement(org_id uuid primary key,invoice_id uuid);
    create function tw_billing_private.storage_schedule_v1(uuid,timestamptz) returns jsonb language sql as $$select '[]'::jsonb$$;
    ${sql('annual-order-review')}
    ${sql('annual-php-prices')}
    insert into tw_billing_private.annual_php_prices_v1(base_minor,seat_minor,database_minor,file_minor) values(2234160,77040,77040,770400);
    ${sql('annual-checkout')}
    ${renewals.slice(0,renewals.indexOf('CREATE OR REPLACE FUNCTION tw_billing_private.paid_database_term_matches_v2'))}
    ${renewals.slice(renewals.indexOf('CREATE OR REPLACE FUNCTION tw_billing_private.annual_checkout_step_v1'),renewals.indexOf('CREATE OR REPLACE FUNCTION tw_billing_private.subscription_summary_v1'))}
    ${sql('pending-annual-plan')}
  `);
}

export async function annualTestStore(monitor=false){
  const lib=process.env.TALAWORKS_TEST_PGLITE||'@electric-sql/pglite';
  const db=monitor?new PGlite({extensions:{pgcrypto:require(lib+(lib.startsWith('/')?'/dist/contrib/pgcrypto.cjs':'/contrib/pgcrypto')).pgcrypto}}):new PGlite();
  await prepare(db);
  const sqlite=new DatabaseSync(':memory:');
  sqlite.exec(sql('paymongo-notifications.d1'));
  sqlite.exec(sql('annual-notification-links.d1'));
  sqlite.exec(sql('annual-reconciliation.d1'));
  const inbox={
    prepare:statement=>({bind:(...values)=>({
      all:async()=>({success:true,results:sqlite.prepare(statement).all(...values)}),
      first:async()=>sqlite.prepare(statement).get(...values)??null,
      run:async()=>({success:true,meta:sqlite.prepare(statement).run(...values)})
    })}),
    batch:commands=>Promise.all(commands.map(c=>c.all()))
  };
  const query=(s,args)=>db.query(s,[...args]);
  const value=async(s,args=[])=>(await query(s,args)).rows[0].value;
  const close=async()=>{sqlite.close();await db.close();};
  return {org,user,db,inbox,query,value,close};
}

export async function fixture(enabled=true,monitor=false){
  const {db,inbox,query,value,close}=await annualTestStore(monitor);
  const merchant=monitor?'talaworks-annual-v1':'local';
  const auth=async(url,init)=>{
    const path=new URL(url).pathname;
    if(path==='/auth/v1/user')return Response.json({id:user,email:'owner@example.test',email_confirmed_at:'2026-01-01'});
    if(path.endsWith('/tw_c2_session'))return Response.json(nativeSession(user,'local'));
    const input=JSON.parse(init.body);
    if(input.p_org!==org)return Response.json({}, {status:403});
    if(path.endsWith('/tw_c2_annual_payment_status'))return Response.json(await value('select public.tw_c2_annual_payment_status($1) as value',[org]));
    if(path.endsWith('/tw_c2_php_review'))return Response.json(await value('select public.tw_c2_php_review($1,$2,$3,$4,$5,$6) as value',
      [org,input.p_revision,input.p_staff,input.p_db,input.p_tb,input.p_version]));
    throw Error('Unexpected auth request');
  };
  let posts=0,reference,amount,checkoutId,attempts=[],state='active';
  const provider=async(url,init)=>{
    if(init.method==='POST'){
      assert.equal(url,'https://api.paymongo.com/v2/checkout_sessions');
      // Each new checkout has independent provider identifiers and attempts.
      // Retrieving an existing checkout must leave its payment history intact.
      posts++;
      checkoutId='cs_local_'+posts;
      attempts=[];
      state='active';
      const attrs=JSON.parse(init.body).data.attributes;
      assert.deepEqual(attrs.payment_method_types,['qrph']);
      assert.equal(attrs.success_url,'https://talaworks.ceintelly.com/app/settings?tab=billing');
      reference=attrs.reference_number;
      amount=attrs.line_items[0].amount;
    }else assert.equal(url,'https://api.paymongo.com/v1/checkout_sessions/'+checkoutId);
    return Response.json({data:{id:checkoutId,type:'checkout_session',attributes:{
      reference_number:reference,status:state,checkout_url:'https://checkout.paymongo.com/fixture',
      livemode:true,payment_method_types:['qrph'],line_items:[{amount,quantity:1,currency:'PHP'}],payments:attempts}}});
  };
  const billing=createAnnualCheckoutService({merchantReference:merchant,secretKey:'sk_live_'+'offline_fixture',
    paymentMethods:['qrph']},query,inbox,provider);
  const runtime={
    TALAWORKS_ANNUAL_STORE:annualStore(merchant,query),PAYMONGO_NOTIFICATIONS:inbox,
    PAYMONGO_MERCHANT_REFERENCE:merchant,PAYMONGO_METHODS:'qrph',PAYMONGO_SECRET_KEY:'sk_live_'+'offline_fixture',
    TALAWORKS_RECONCILIATION_REVIEWED:'true',TALAWORKS_ANNUAL_CHECKOUT_REVIEWED:enabled?'true':'false'
  };
  const scheduled=()=>scheduledReconciliation({...runtime,TALAWORKS_ANNUAL_CHECKOUT_REVIEWED:'false'},provider);
  const port=reviewedAnnualCheckout({TALAWORKS_WORKER_API_REVIEWED:'true',TALAWORKS_WORKER_PUBLIC_API_REVIEWED:'true',
    TALAWORKS_WORKER_ORGANIZATION_REVIEWED:'true',TALAWORKS_ANNUAL_CHECKOUT_REVIEWED:enabled?'true':'false',
    TALAWORKS_ANNUAL_BILLING:{annualCheckout:(owner,command)=>privateCheckout(runtime,owner,command,provider)}});
  const app=createApp(settings,auth,undefined,undefined,undefined,undefined,bindCheckout(port));
  app.listen(0,'127.0.0.1');await once(app,'listening');
  const base='http://127.0.0.1:'+app.address().port+'/api/v1/organizations/'+org;
  function attempt(status,patch={}){
    const attrs={source:{type:'qrph'},amount,currency:'PHP',status,livemode:true,paid_at:Math.floor(Date.now()/1000),disputed:false,refunds:[],...patch};
    const payment={id:'pay_'+posts+'_'+status,type:'payment',attributes:attrs};
    attempts=attempts.filter(p=>p.id!==payment.id).concat(payment);
    return payment;
  }
  async function notify(payment,live=true,hosted=false,options={}){
    const t=Math.floor(Date.now()/1000);
    const data=hosted?{id:options.checkoutId??checkoutId,type:'checkout_session',attributes:{
      reference_number:options.reference??reference,livemode:live,payment_method_types:['qrph'],
      payments:attempts.map(p=>({...p,attributes:{...p.attributes,livemode:live}}))}}:
      {...payment,attributes:{...payment.attributes,livemode:live}};
    const body=JSON.stringify({data:{id:options.eventId??(hosted?'evt_session_':'evt_')+(live?'':'test_')+payment.id,type:'event',
      attributes:{type:hosted?'checkout_session.payment.paid':'payment.'+payment.attributes.status,
        created_at:payment.attributes.paid_at,livemode:live,data}}});
    const mac=createHmac('sha256',key).update(t+'.'+body).digest('hex');
    const signature='t='+t+',te='+(live?'':mac)+',li='+(live?mac:'');
    const result=await receivePaymongo(new Request('https://talaworks-api.ceintelly.com'+paymongoPath,{
      method:'POST',body,headers:{'Paymongo-Signature':signature,'Content-Type':'application/json'}}),{
      TALAWORKS_WORKER_API_REVIEWED:'true',TALAWORKS_WORKER_PUBLIC_API_REVIEWED:'true',
      PAYMONGO_WEBHOOK_SECRET:key,PAYMONGO_NOTIFICATIONS:inbox});
    assert.equal(result.status,204);
  }
  return {org,user,origin,base,billing,scheduled,attempt,notify,...monitor?{db,inbox,provider,sql,query,auth,notificationKey:key}:{},posts:()=>posts,amount:()=>amount,expire:()=>{state='expired';},
    access:()=>value('select (select to_jsonb(t) from tw_billing_private.annual_term_v1($1) t) as value',[org]),
    close:async()=>{await new Promise(resolve=>app.close(resolve));await close();}};
}
