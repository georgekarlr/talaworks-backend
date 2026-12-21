// Shared pure release policy; no runtime imports or binding reads on import.
export const BILLING_RELEASE='canonical-billing-v1';
type Bindings=Readonly<Record<string,unknown>>;
export function billingReleaseReviewed(env:Bindings){
 return env.TALAWORKS_BILLING_RELEASE===BILLING_RELEASE&&
  env.TALAWORKS_BILLING_INTEGRATION_REVIEWED==='true'&&
  env.TALAWORKS_WORKER_API_REVIEWED==='true'&&
  env.TALAWORKS_WORKER_PUBLIC_API_REVIEWED==='true'&&
  env.TALAWORKS_WORKER_ACCEPTANCE_REVIEWED==='false'&&
  env.TALAWORKS_WORKER_PROBE_REVIEWED==='false';
}
