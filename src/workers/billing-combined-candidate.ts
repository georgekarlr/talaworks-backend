// Isolated composition only. No production worker registration, credentials,
// fixture adapter import, or approval of a hosted database transport.
import {BILLING_READ_PATH} from '../http/billing-review-read-service.ts';
import {BILLING_COMMAND_PATH} from '../http/billing-review-command-service.ts';
import {createBillingReadCandidate} from './billing-read-candidate.ts';
import {createCompleteBillingLifecycleCommandCandidate} from './billing-command-candidate.ts';
import {createBillingAdmissionBudget} from './billing-candidate-admission.ts';
type Config=Parameters<typeof createCompleteBillingLifecycleCommandCandidate>[0]&Parameters<typeof createBillingReadCandidate>[0];
export const BILLING_COMBINED_SERVING_REVIEWED=false as const;
export function createCombinedBillingReviewCandidate(config:Config){
 const budget=createBillingAdmissionBudget(),read=createBillingReadCandidate(config,budget),command=createCompleteBillingLifecycleCommandCandidate(config,budget);
 return (request:Request):Promise<Response>=>{
  const path=new URL(request.url).pathname;
  if(path===BILLING_READ_PATH)return read(request);
  if(path===BILLING_COMMAND_PATH)return command(request);
  return Promise.resolve(Response.json({error:'SERVICE_UNAVAILABLE'},{status:503,headers:{'cache-control':'private, no-store','x-content-type-options':'nosniff','content-security-policy':"default-src 'none'"}}));
 };
}

// The distributed variant cannot silently fall back to isolate-local admission.
export function createDistributedBillingReviewCandidate(config:Config&Readonly<{distributed:NonNullable<Config['distributed']>}>){
 if(typeof config.distributed?.admit!=='function')throw Error('BILLING_REVIEW_UNAVAILABLE');
 return createCombinedBillingReviewCandidate(config);
}
