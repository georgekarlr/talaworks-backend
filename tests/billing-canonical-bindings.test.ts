import test from 'node:test';
import assert from 'node:assert/strict';
import {readCanonicalBillingBindings} from '../src/workers/billing-canonical-bindings.ts';
import {BILLING_RELEASE} from '../src/workers/billing-release-policy.ts';

function fixture(){
 const calls:string[]=[];
 const makeLimiter=(name:string)=>({name,async limit(this:{name:string},input:{key:string}){
  assert.equal(this.name,name);calls.push(name+':'+input.key);return {success:true};
 }});
 const env:Record<string,unknown>={
  TALAWORKS_BILLING_RELEASE:BILLING_RELEASE,
  TALAWORKS_BILLING_INTEGRATION_REVIEWED:'true',
  TALAWORKS_WORKER_API_REVIEWED:'true',
  TALAWORKS_WORKER_PUBLIC_API_REVIEWED:'true',
  TALAWORKS_WORKER_ACCEPTANCE_REVIEWED:'false',
  TALAWORKS_WORKER_PROBE_REVIEWED:'false',
  SUPABASE_URL:'https://fixture.supabase.co',
  SUPABASE_PUBLISHABLE_KEY:'sb_publishable_fixture',
  FRONTEND_ORIGIN:'https://talaworks.ceintelly.com',
  TALAWORKS_AUTH_PRIVATE_KEY_PEM:'fixture-nonfunctional-auth-key',
  TALAWORKS_AUTH_KEY_ID:'fixture',
  TALAWORKS_AUTH_CHALLENGE_SECRET:'11'.repeat(32),
  TALAWORKS_CANONICAL_INTENT_KEY:'22'.repeat(32),
  TALAWORKS_USER_STORAGE_PROOF_KEY:'33'.repeat(32),
  TALAWORKS_BILLING_PROJECT_ORIGIN:'https://fixture.supabase.co',
  TALAWORKS_BILLING_USER_MERCHANT_REFERENCE:'fixture-merchant',
  TALAWORKS_BILLING_PROVIDER_MERCHANT_REFERENCE:'fixture-merchant',
  TALAWORKS_BILLING_USER_PROOF_KEY:'44'.repeat(32),
  TALAWORKS_BILLING_PROVIDER_ADMISSION_KEY:'55'.repeat(32),
  TALAWORKS_BILLING_PROVIDER_INGRESS_KEY:'66'.repeat(32),
  TALAWORKS_BILLING_USER_PROVIDER_KEY:'sk_live_synthetic_fixture',
  TALAWORKS_BILLING_PROVIDER_WEBHOOK_SECRET:'synthetic-webhook-fixture-only',
  TALAWORKS_BILLING_USER_PAYMENT_METHODS:'["qrph","card"]',
  TALAWORKS_BILLING_USER_RATE_LIMITER:makeLimiter('user'),
  TALAWORKS_BILLING_PROVIDER_RATE_LIMITER:makeLimiter('provider'),
  TALAWORKS_AUTH_RATE_LIMITER:makeLimiter('auth'),
  TALAWORKS_STORAGE_RATE_LIMITER:makeLimiter('storage'),
 };
 return {env,calls};
}
const denied=(env:Record<string,unknown>)=>assert.throws(()=>readCanonicalBillingBindings(env),{message:'BILLING_BINDINGS_UNAVAILABLE'});

test('disabled or missing gates never read billing credentials',()=>{
 const {env}=fixture();
 for(const name of ['TALAWORKS_BILLING_RELEASE','TALAWORKS_BILLING_INTEGRATION_REVIEWED','TALAWORKS_WORKER_API_REVIEWED','TALAWORKS_WORKER_PUBLIC_API_REVIEWED','TALAWORKS_WORKER_ACCEPTANCE_REVIEWED','TALAWORKS_WORKER_PROBE_REVIEWED']){
  const off={...env,[name]:undefined};
  Object.defineProperty(off,'TALAWORKS_BILLING_USER_PROVIDER_KEY',{get(){throw Error('unexpected read');}});
  assert.equal(readCanonicalBillingBindings(off),undefined);
 }
 assert.equal(readCanonicalBillingBindings({}),undefined);
});
test('exact lane projections omit opposite secrets, raw env and auth private credentials',()=>{
 const {env,calls}=fixture(),c=readCanonicalBillingBindings(env)!;
 assert.deepEqual(Object.keys(c).sort(),['provider','user']);
 assert.deepEqual(Object.keys(c.user).sort(),['base','billing','edgeLimiter']);
 assert.deepEqual(Object.keys(c.user.base).sort(),['allowedOrigin','publishableKey','url']);
 assert.deepEqual(Object.keys(c.user.billing).sort(),['merchantReference','paymentMethods','proofKey','providerKey','publishableKey','url']);
 assert.deepEqual(Object.keys(c.provider).sort(),['admissionKey','edgeLimiter','ingress']);
 assert.deepEqual(Object.keys(c.provider.ingress).sort(),['ingressKey','merchantReference','publishableKey','url','webhookSecret']);
 assert.equal(c.user.base.url,c.provider.ingress.url);
 assert.equal(c.user.billing.merchantReference,c.provider.ingress.merchantReference);
 assert.deepEqual(c.user.billing.proofKey,new Uint8Array(32).fill(0x44));
 assert.deepEqual(c.provider.admissionKey,new Uint8Array(32).fill(0x55));
 assert.deepEqual(c.provider.ingress.ingressKey,new Uint8Array(32).fill(0x66));
 assert.deepEqual(c.user.billing.paymentMethods,['qrph','card']);
 assert.ok(Object.isFrozen(c)&&Object.isFrozen(c.user.billing)&&Object.isFrozen(c.user.billing.paymentMethods));
 assert.deepEqual(calls,[]);
});
test('all required billing credentials and bindings fail closed when absent',()=>{
 const {env}=fixture();
 for(const key of Object.keys(env).filter(k=>k.startsWith('TALAWORKS_BILLING_')&&!k.endsWith('_REVIEWED')&&!k.endsWith('_RELEASE'))){
  denied({...env,[key]:undefined});
 }
});
test('project and frontend pinning, merchant mismatch and unsafe feature flags fail closed',()=>{
 const {env}=fixture();
 for(const change of [
  {SUPABASE_URL:'https://different.supabase.co'},
  {TALAWORKS_BILLING_PROJECT_ORIGIN:'https://different.supabase.co'},
  {SUPABASE_PUBLISHABLE_KEY:'sb_secret_fixture'},
  {FRONTEND_ORIGIN:'https://wrong.example'},
  {TALAWORKS_BILLING_PROVIDER_MERCHANT_REFERENCE:'different-merchant'},
  {TALAWORKS_BILLING_USER_MERCHANT_REFERENCE:'fixture merchant'},
  {TALAWORKS_UNREVIEWED_ENABLED:'true'},
 ])denied({...env,...change});
});
test('billing key separation and known auth/storage signing key reuse are denied',()=>{
 const {env}=fixture(),keys=['TALAWORKS_BILLING_USER_PROOF_KEY','TALAWORKS_BILLING_PROVIDER_ADMISSION_KEY','TALAWORKS_BILLING_PROVIDER_INGRESS_KEY'];
 for(let i=0;i<keys.length;i++){
  for(let j=i+1;j<keys.length;j++)denied({...env,[keys[j]]:env[keys[i]]});
  for(const other of ['TALAWORKS_AUTH_CHALLENGE_SECRET','TALAWORKS_CANONICAL_INTENT_KEY','TALAWORKS_USER_STORAGE_PROOF_KEY'])denied({...env,[keys[i]]:env[other]});
  for(const bad of ['00'.repeat(32),'AA'.repeat(32),'123',null])denied({...env,[keys[i]]:bad});
 }
 denied({...env,TALAWORKS_BILLING_PROVIDER_WEBHOOK_SECRET:env.TALAWORKS_BILLING_USER_PROVIDER_KEY});
 denied({...env,TALAWORKS_BILLING_PROVIDER_WEBHOOK_SECRET:env.TALAWORKS_BILLING_PROVIDER_INGRESS_KEY});
 denied({...env,TALAWORKS_BILLING_PROVIDER_WEBHOOK_SECRET:'sk_test_synthetic_fixture'});
 denied({...env,TALAWORKS_BILLING_USER_PROVIDER_KEY:'sk_test_synthetic_fixture'});
});
test('unknown billing authority bindings and invalid payment method lists are denied',()=>{
 const {env}=fixture();
 denied({...env,TALAWORKS_BILLING_SERVICE_ROLE_KEY:'synthetic-unexpected'});
 for(const bad of ['[]','["qrph","qrph"]','["unknown"]','["card",1]','{}','not json','["CARD"]',null])denied({...env,TALAWORKS_BILLING_USER_PAYMENT_METHODS:bad});
});
test('limiters cannot be shared with each other or known auth/storage bindings',()=>{
 const {env}=fixture();
 for(const name of ['TALAWORKS_BILLING_USER_RATE_LIMITER','TALAWORKS_BILLING_PROVIDER_RATE_LIMITER']){
  const opposite=name.includes('_USER_')?'TALAWORKS_BILLING_PROVIDER_RATE_LIMITER':'TALAWORKS_BILLING_USER_RATE_LIMITER';
  for(const other of [opposite,'TALAWORKS_AUTH_RATE_LIMITER','TALAWORKS_STORAGE_RATE_LIMITER'])denied({...env,[name]:env[other]});
  for(const bad of [null,{},'limiter',{limit:false}])denied({...env,[name]:bad});
 }
});
test('validated projection snapshots config and limiter methods without calling them',async()=>{
 const {env,calls}=fixture(),c=readCanonicalBillingBindings(env)!;
 env.TALAWORKS_BILLING_USER_PROOF_KEY='99'.repeat(32);
 env.TALAWORKS_BILLING_USER_PAYMENT_METHODS='["gcash"]';
 (env.TALAWORKS_BILLING_USER_RATE_LIMITER as {limit:unknown}).limit=()=>{throw Error('changed');};
 assert.deepEqual(c.user.billing.proofKey,new Uint8Array(32).fill(0x44));
 assert.deepEqual(c.user.billing.paymentMethods,['qrph','card']);
 assert.deepEqual(calls,[]);
 assert.deepEqual(await c.user.edgeLimiter.limit({key:'synthetic'}),{success:true});
 assert.deepEqual(await c.provider.edgeLimiter.limit({key:'synthetic'}),{success:true});
 assert.deepEqual(calls,['user:synthetic','provider:synthetic']);
});
