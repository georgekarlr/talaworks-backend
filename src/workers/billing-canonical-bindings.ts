// F.5B inactive source candidate. No environment import, network access,
// secret provisioning, route mounting, or production readiness inference.
import {billingReleaseReviewed} from './billing-release-policy.ts';
import {readWorkerApiConfig} from './api-config.ts';
import type {createBillingServing} from './billing-serving.ts';
import type {createBillingProviderServing} from './billing-provider-serving.ts';

type Env=Readonly<Record<string,unknown>>;
type User=Omit<Parameters<typeof createBillingServing>[0],'identityHttp'|'rpcHttp'|'providerHttp'>;
type Provider=Omit<Parameters<typeof createBillingProviderServing>[0],'rpcHttp'>;
type Method=NonNullable<User['billing']['paymentMethods']>[number];
type Binding=User['edgeLimiter'];
type Result=Readonly<{user:User;provider:Provider}>;
const fail=():never=>{throw Error('BILLING_BINDINGS_UNAVAILABLE');};
const allowed=new Set([
 'TALAWORKS_BILLING_RELEASE','TALAWORKS_BILLING_INTEGRATION_REVIEWED',
 'TALAWORKS_BILLING_PROJECT_ORIGIN','TALAWORKS_BILLING_USER_MERCHANT_REFERENCE',
 'TALAWORKS_BILLING_PROVIDER_MERCHANT_REFERENCE','TALAWORKS_BILLING_USER_PROOF_KEY',
 'TALAWORKS_BILLING_PROVIDER_ADMISSION_KEY','TALAWORKS_BILLING_PROVIDER_INGRESS_KEY',
 'TALAWORKS_BILLING_USER_PROVIDER_KEY','TALAWORKS_BILLING_PROVIDER_WEBHOOK_SECRET',
 'TALAWORKS_BILLING_USER_PAYMENT_METHODS','TALAWORKS_BILLING_USER_RATE_LIMITER',
 'TALAWORKS_BILLING_PROVIDER_RATE_LIMITER'
]);
const knownOtherKeys=['TALAWORKS_AUTH_CHALLENGE_SECRET','TALAWORKS_CANONICAL_INTENT_KEY','TALAWORKS_USER_STORAGE_PROOF_KEY'] as const;
const allowedMethods=new Set<string>(['qrph','gcash','card','paymaya']);
function readString(value:unknown,pattern:RegExp):string{
 if(typeof value!=='string'||pattern.exec(value)?.[0]!==value)return fail();
 return value;
}
function keyHex(raw:unknown){
 const key=readString(raw,/^[0-9a-f]{64}$/);
 if(/^0{64}$/.test(key))return fail();
 return key;
}
function keyBytes(raw:string){return Uint8Array.from(raw.match(/../g)!.map(x=>parseInt(x,16)));}
function methods(raw:unknown):readonly Method[]{
 if(typeof raw!=='string'||raw.length<2||raw.length>128)return fail();
 let value:unknown;
 try{value=JSON.parse(raw);}catch{return fail();}
 if(!Array.isArray(value)||value.length<1||value.length>allowedMethods.size||
  value.some(x=>typeof x!=='string'||!allowedMethods.has(x))||new Set(value).size!==value.length)return fail();
 return Object.freeze([...value] as Method[]);
}
function limiter(raw:unknown):Binding{
 if(!raw||typeof raw!=='object'||typeof (raw as Binding).limit!=='function')return fail();
 const fn=(raw as Binding).limit;
 // Capture the original method and receiver without passing through env.
 return Object.freeze({limit:(input:{key:string})=>fn.call(raw,input)});
}
export function readCanonicalBillingBindings(env:Env):Result|undefined{
 // Off means do not access, parse, or validate any billing credentials.
 if(!billingReleaseReviewed(env))return undefined;
 try{
  for(const name of Object.keys(env)){
   if(name.startsWith('TALAWORKS_BILLING_')&&!allowed.has(name)&&env[name]!==undefined)return fail();
  }
  const parsed=readWorkerApiConfig({...env});
  if(!parsed||parsed.allowedOrigin!=='https://talaworks.ceintelly.com'||
   env.TALAWORKS_BILLING_PROJECT_ORIGIN!==parsed.url)return fail();
  readString(parsed.publishableKey,/^sb_publishable_[A-Za-z0-9_-]+$/);
  // Both lanes receive the single validated public project configuration.
  // Merchant references are deployment assertions, not provider account proof.
  const userMerchant=readString(env.TALAWORKS_BILLING_USER_MERCHANT_REFERENCE,/^[A-Za-z0-9._:-]{1,160}$/);
  const providerMerchant=readString(env.TALAWORKS_BILLING_PROVIDER_MERCHANT_REFERENCE,/^[A-Za-z0-9._:-]{1,160}$/);
  if(userMerchant!==providerMerchant)return fail();
  const proof=keyHex(env.TALAWORKS_BILLING_USER_PROOF_KEY);
  const admission=keyHex(env.TALAWORKS_BILLING_PROVIDER_ADMISSION_KEY);
  const ingress=keyHex(env.TALAWORKS_BILLING_PROVIDER_INGRESS_KEY);
  if(new Set([proof,admission,ingress]).size!==3)return fail();
  const providerKey=readString(env.TALAWORKS_BILLING_USER_PROVIDER_KEY,/^sk_live_[A-Za-z0-9_-]{8,256}$/);
  const webhookSecret=readString(env.TALAWORKS_BILLING_PROVIDER_WEBHOOK_SECRET,/^[!-~]{16,4096}$/);
  if(providerKey===webhookSecret||/^sk_(?:live|test)_/.test(webhookSecret))return fail();
  const secrets=[proof,admission,ingress,providerKey,webhookSecret];
  if(new Set(secrets).size!==secrets.length)return fail();
  for(const name of knownOtherKeys){
   const other=env[name];
   if(typeof other==='string'&&secrets.includes(other))return fail();
  }
  if(secrets.includes(parsed.publishableKey)||secrets.includes(parsed.credentialConfig?.privateKeyPem??''))return fail();
  const userRaw=env.TALAWORKS_BILLING_USER_RATE_LIMITER,providerRaw=env.TALAWORKS_BILLING_PROVIDER_RATE_LIMITER;
  if(userRaw===providerRaw||[env.TALAWORKS_AUTH_RATE_LIMITER,env.TALAWORKS_STORAGE_RATE_LIMITER].some(other=>other!==undefined&&(other===userRaw||other===providerRaw)))return fail();
  const userLimiter=limiter(userRaw),providerLimiter=limiter(providerRaw);
  const selected=methods(env.TALAWORKS_BILLING_USER_PAYMENT_METHODS);
  // Explicitly project only fields consumed by each serving factory.
  // No raw env, opposite-lane secret, privileged database key or auth signing
  // credential is forwarded. F.3 uses the verified gateway, not auth issuance.
  const base=Object.freeze({url:parsed.url,publishableKey:parsed.publishableKey,allowedOrigin:parsed.allowedOrigin});
  const project={url:parsed.url,publishableKey:parsed.publishableKey};
  const user=Object.freeze({base,billing:Object.freeze({...project,merchantReference:userMerchant,proofKey:keyBytes(proof),providerKey,paymentMethods:selected}),edgeLimiter:userLimiter});
  const provider=Object.freeze({ingress:Object.freeze({...project,merchantReference:providerMerchant,webhookSecret,ingressKey:keyBytes(ingress)}),admissionKey:keyBytes(admission),edgeLimiter:providerLimiter});
  return Object.freeze({user,provider});
 }catch{return fail();}
}
