// Explicitly unmounted read-only HTTP candidate. No production registration.
import {BILLING_READ_PATH,createBillingReadService,parseBillingReadRequest,type BillingReadPort} from '../http/billing-review-read-service.ts';
import {createBillingCandidateAdmission,type BillingCandidateAdmission,type createBillingAdmissionBudget} from './billing-candidate-admission.ts';
export function createBillingReadCandidate(config:BillingCandidateAdmission&Readonly<{port:BillingReadPort}>,budget?:ReturnType<typeof createBillingAdmissionBudget>){
 if(typeof config.port?.read!=='function')throw Error('BILLING_READ_UNAVAILABLE');
 const service=createBillingReadService(config.port);
 return createBillingCandidateAdmission(config,BILLING_READ_PATH,parseBillingReadRequest,service.read,budget);
}
