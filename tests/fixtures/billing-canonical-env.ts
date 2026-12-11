import assert from 'node:assert/strict';
import {BILLING_RELEASE} from '../../src/workers/billing-release-policy.ts';

export function billingCanonicalFixture(){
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
