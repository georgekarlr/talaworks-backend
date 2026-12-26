// Isolated checkout rehearsal. No network access or real payment credentials.
import assert from 'node:assert/strict';
import {randomBytes,createHmac} from 'node:crypto';
import {fixture} from './annual-checkout-fixture.mjs';
import {annualOwnerEdge} from '../tests/fixtures/annual-owner-edge.ts';
import {monitorAnnualClaims} from '../src/billing/annual-monitor.ts';
import {reviewExpiredAnnualCheckout} from '../src/billing/annual-expiry-review.ts';
import {recoverAnnualNotifications,reviewAnnualNotification} from '../src/billing/annual-notification-recovery.ts';
import {reviewAnnualCheckout} from '../src/billing/annual-evidence.ts';
import {reviewLateRefund} from '../src/billing/annual-late-review.ts';
import {ownerOperation} from '../tests/fixtures/annual-owner-db.mjs';

export async function ownerFixture({loseFirstResponse,storage=false}={}){
const f=await fixture(true,true);
const {db,sql,org,origin,inbox}=f;
const secret=randomBytes(32);
const sign=fields=>{
  const envelope=JSON.stringify(fields);
  const mac=createHmac('sha256',secret).update('tw-owner-v1:'+envelope).digest('hex');
  return {envelope,mac};
};
const privateEnv={TALAWORKS_STORAGE_CHECKOUT_REVIEWED:String(storage),TALAWORKS_ANNUAL_CHECKOUT_REVIEWED:'true',TALAWORKS_MONITOR_REVIEWED:'true',TALAWORKS_BILLING_DB:{}};
const client=()=>({
  on(){},connect:()=>db.exec('set session authorization tw_annual_monitor'),
  query:(query,args)=>db.query(query,args),end:()=>db.exec('set session authorization postgres')
});
const step=(value,env=privateEnv)=>ownerOperation(env,'step',value,client);
const binding={ownerStep:step,submitEvidence:value=>ownerOperation(privateEnv,'submit',value,client)};
const env={
  TALAWORKS_STORAGE_CHECKOUT_REVIEWED:String(storage),
  SUPABASE_URL:'https://local.supabase.co',SUPABASE_PUBLISHABLE_KEY:'sb_publishable_fixture',FRONTEND_ORIGIN:origin,
  TALAWORKS_WORKER_API_REVIEWED:'true',TALAWORKS_WORKER_PUBLIC_API_REVIEWED:'true',TALAWORKS_WORKER_ORGANIZATION_REVIEWED:'true',
  TALAWORKS_ANNUAL_CHECKOUT_REVIEWED:'true',TALAWORKS_ANNUAL_BILLING:binding,
  TALAWORKS_AUTH_PRIVATE_KEY_PEM:'fixture',TALAWORKS_AUTH_KEY_ID:'fixture',TALAWORKS_AUTH_CHALLENGE_SECRET:randomBytes(32).toString('hex'),
  TALAWORKS_AUTH_RATE_LIMITER:{limit:async()=>({success:true})},TALAWORKS_ANNUAL_PROOF_KEY:secret.toString('hex'),
  PAYMONGO_NOTIFICATIONS:inbox,PAYMONGO_METHODS:'qrph',PAYMONGO_SECRET_KEY:'sk_live_'+'offline_fixture'
};
const headers={origin,'content-type':'application/json',authorization:'Bearer synthetic-access-token-owner',
  'x-talaworks-contract':'2026-11-30.v1','cf-connecting-ip':'192.0.2.2'};
const http=async(url,init)=>{
 const host=new URL(url).hostname;
 if(host==='local.supabase.co')return f.auth(url,init);
 assert.equal(host,'api.paymongo.com');
 const response=await f.provider(url,init);
 if(loseFirstResponse===init.method){
   loseFirstResponse=undefined;
   await response.body.cancel();
   throw Error('Simulated response loss');
 }
 return response;
};
const call=(body,changes={},h={})=>annualOwnerEdge(new Request('https://talaworks-api.ceintelly.com/api/v1/organizations/'+org+
  (body?'/annual-checkout':'/annual-payment'),{headers:{...headers,...h},...body?{method:'POST',body:JSON.stringify(body)}:{}}),{...env,...changes},http);
const ok=async(body)=>{
 const r=await call(body);const value=await r.json();
 assert.equal(r.status,200,JSON.stringify(value));return value;
};
 await db.exec('create schema extensions;create extension pgcrypto with schema extensions;');
 for(const name of ['annual-monitor','annual-evidence','annual-owner-command'])await db.exec(sql(name));
 await db.query('insert into tw_annual_monitoring.verifier_v1(secret) values($1)',[secret]);
 if(storage){
  const source=sql('independent-storage');
  // Install the actual storage ledger, capacity and settlement functions
  // without unrelated account and file transfer dependencies.
  const part=(from,to)=>{
    const a=source.indexOf('CREATE OR REPLACE FUNCTION tw_billing_private.'+from);
    const b=source.indexOf('CREATE OR REPLACE FUNCTION '+to,a);
    if(a<0||b<a)throw Error('Unexpected storage migration');
    return source.slice(a,b);
  };
  await db.exec('drop function tw_billing_private.storage_schedule_v1(uuid,timestamptz);'+
   'alter table tw_billing_private.organization_invoices add unique(invoice_id,org_id);'+
   source.slice(0,source.indexOf('CREATE OR REPLACE FUNCTION tw_billing_private.access_v1'))+
   part('annual_term_v1','tw_billing_private.paid_managed_bytes_v3')+
   part('apply_confirmed_payment_v4','tw_identity.account_database_quota_v1'));
  await db.exec(sql('storage-checkout'));
 }
 const enable=async()=>{
 if(storage)await db.exec('grant execute on function tw_annual_monitoring.storage_claim_v1(text,text) to tw_annual_monitor');
 await db.exec('grant execute on function tw_annual_monitoring.owner_command_v1(text,text) to tw_annual_monitor');
 };
 // Reconcile without an owner session. Keep the proof key inside the
 // reader and run the scan as the restricted monitor, just as in the Worker.
 const reviewPayment=target=>reviewAnnualCheckout(env,target,http);
 const monitor=async()=>{
   const connection=client();
   await connection.connect();
   try{
     return await monitorAnnualClaims(inbox,connection.query,{
       reviewAnnualCheckout:reviewPayment
     });
   }finally{await connection.end();}
 };
 const recover=async(change=proof=>proof,read=http)=>{
   const connection=client();
   await connection.connect();
   try{
    return await recoverAnnualNotifications(inbox,connection.query,{
     async reviewAnnualNotification(target){
      return change(await reviewAnnualNotification({...env,PAYMONGO_WEBHOOK_SECRET:f.notificationKey},target,read));
     }
    });
   }finally{await connection.end();}
 };
 const process=()=>db.exec('select tw_annual_monitoring.process_v1()');
 const reviewExpiry=(target,review,clock=Date.now,read=http)=>reviewExpiredAnnualCheckout(env,target,review,read,clock);
 const interruptNext=method=>{loseFirstResponse=method;};
 const edge=request=>annualOwnerEdge(request,env,http);
 const reviewRefund=(target,caseId,read,clock)=>reviewLateRefund(env,target,caseId,read,clock);
 return {...f,reviewRefund,headers,sign,step,privateEnv,call,ok,enable,monitor,recover,process,edge,interruptNext,reviewExpiry,reviewPayment};
}
