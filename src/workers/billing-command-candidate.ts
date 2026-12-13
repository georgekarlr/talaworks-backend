// Explicitly unmounted quote-only HTTP candidate, default disabled.
import {BILLING_COMMAND_PATH,createBillingQuoteCommandService,parseBillingQuoteOperation,type BillingQuoteCommandPort} from '../http/billing-review-command-service.ts';
import {createBillingCandidateAdmission,type BillingCandidateAdmission} from './billing-candidate-admission.ts';
export function createBillingQuoteCommandCandidate(config:BillingCandidateAdmission&Readonly<{port:BillingQuoteCommandPort;clock?:()=>number}>){
 if(typeof config.port?.journalReserve!=='function'||typeof config.port?.journalQuote!=='function')throw Error('BILLING_COMMAND_UNAVAILABLE');
 const service=createBillingQuoteCommandService(config.port,config.clock);
 return createBillingCandidateAdmission(config,BILLING_COMMAND_PATH,parseBillingQuoteOperation,service.run);
}
