// Unmounted composition candidate only. No Cloudflare environment import,
// default export, deployment binding, capability change or production mount.
import {composeBillingCanonicalCandidate,type BillingCompositionHttp} from './billing-canonical-composition.ts';
import {createBillingServing} from './billing-serving.ts';
import {createBillingProviderServing} from './billing-provider-serving.ts';

export function createBillingCanonicalCandidate(
 env:Readonly<Record<string,unknown>>,http:BillingCompositionHttp,
 existing:(request:Request,bindings:unknown,ctx:unknown)=>Promise<Response>
){
 return composeBillingCanonicalCandidate(env,http,{
  user:createBillingServing,provider:createBillingProviderServing
 },existing);
}
