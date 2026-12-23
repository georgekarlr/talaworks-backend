// Explicitly unmounted quote-only HTTP candidate, default disabled.
import {BILLING_COMMAND_PATH,createBillingQuoteCommandService,parseBillingQuoteOperation,type BillingQuoteCommandPort,createOriginalBillingCommandService,parseOriginalBillingCommand,type BillingInvoiceCommandPort,createOriginalLifecycleCommandService,parseOriginalLifecycleCommand,type BillingClosureCommandPort,createBillingLifecycleCommandService,parseBillingLifecycleCommand,type BillingSuccessorQuotePort,createBillingInvoiceLifecycleCommandService,parseBillingInvoiceLifecycleCommand,type BillingSuccessorInvoicePort,createCompleteBillingLifecycleCommandService,parseCompleteBillingLifecycleCommand,type BillingSuccessorClosurePort} from '../http/billing-review-command-service.ts';
import {createBillingCandidateAdmission,type BillingCandidateAdmission,type createBillingAdmissionBudget} from './billing-candidate-admission.ts';
export function createBillingQuoteCommandCandidate(config:BillingCandidateAdmission&Readonly<{port:BillingQuoteCommandPort;clock?:()=>number}>){
 if(typeof config.port?.journalReserve!=='function'||typeof config.port?.journalQuote!=='function')throw Error('BILLING_COMMAND_UNAVAILABLE');
 const service=createBillingQuoteCommandService(config.port,config.clock);
 return createBillingCandidateAdmission(config,BILLING_COMMAND_PATH,parseBillingQuoteOperation,service.run);
}

export function createOriginalBillingCommandCandidate(config:BillingCandidateAdmission&Readonly<{port:BillingQuoteCommandPort&BillingInvoiceCommandPort;clock?:()=>number}>){
 if(typeof config.port?.journalReserve!=='function'||typeof config.port?.journalQuote!=='function'||typeof config.port?.invoiceReserve!=='function'||typeof config.port?.journalInvoice!=='function')throw Error('BILLING_COMMAND_UNAVAILABLE');
 const service=createOriginalBillingCommandService(config.port,config.clock);
 return createBillingCandidateAdmission(config,BILLING_COMMAND_PATH,parseOriginalBillingCommand,service.run);
}

export function createOriginalLifecycleCommandCandidate(config:BillingCandidateAdmission&Readonly<{port:BillingQuoteCommandPort&BillingInvoiceCommandPort&BillingClosureCommandPort;clock?:()=>number}>){
 if(typeof config.port?.journalReserve!=='function'||typeof config.port?.journalQuote!=='function'||typeof config.port?.invoiceReserve!=='function'||typeof config.port?.journalInvoice!=='function'||typeof config.port?.closeCycle!=='function')throw Error('BILLING_COMMAND_UNAVAILABLE');
 const service=createOriginalLifecycleCommandService(config.port,config.clock);
 return createBillingCandidateAdmission(config,BILLING_COMMAND_PATH,parseOriginalLifecycleCommand,service.run);
}

export function createBillingLifecycleCommandCandidate(config:BillingCandidateAdmission&Readonly<{port:BillingQuoteCommandPort&BillingInvoiceCommandPort&BillingClosureCommandPort&BillingSuccessorQuotePort;clock?:()=>number}>){
 const p=config.port;
 if(typeof p?.journalReserve!=='function'||typeof p.journalQuote!=='function'||typeof p.invoiceReserve!=='function'||typeof p.journalInvoice!=='function'||typeof p.closeCycle!=='function'||typeof p.successorReserve!=='function'||typeof p.successorQuote!=='function')throw Error('BILLING_COMMAND_UNAVAILABLE');
 const service=createBillingLifecycleCommandService(p,config.clock);
 return createBillingCandidateAdmission(config,BILLING_COMMAND_PATH,parseBillingLifecycleCommand,service.run);
}

export function createBillingInvoiceLifecycleCommandCandidate(config:BillingCandidateAdmission&Readonly<{port:BillingQuoteCommandPort&BillingInvoiceCommandPort&BillingClosureCommandPort&BillingSuccessorQuotePort&BillingSuccessorInvoicePort;clock?:()=>number}>){
 const p=config.port;
 if(typeof p?.journalReserve!=='function'||typeof p.journalQuote!=='function'||typeof p.invoiceReserve!=='function'||typeof p.journalInvoice!=='function'||typeof p.closeCycle!=='function'||typeof p.successorReserve!=='function'||typeof p.successorQuote!=='function'||typeof p.successorInvoiceReserve!=='function'||typeof p.successorInvoice!=='function')throw Error('BILLING_COMMAND_UNAVAILABLE');
 const service=createBillingInvoiceLifecycleCommandService(p,config.clock);
 return createBillingCandidateAdmission(config,BILLING_COMMAND_PATH,parseBillingInvoiceLifecycleCommand,service.run);
}

export function createCompleteBillingLifecycleCommandCandidate(config:BillingCandidateAdmission&Readonly<{port:BillingQuoteCommandPort&BillingInvoiceCommandPort&BillingClosureCommandPort&BillingSuccessorQuotePort&BillingSuccessorInvoicePort&BillingSuccessorClosurePort;clock?:()=>number}>,budget?:ReturnType<typeof createBillingAdmissionBudget>){
 const p=config.port;
 if(typeof p?.journalReserve!=='function'||typeof p.journalQuote!=='function'||typeof p.invoiceReserve!=='function'||typeof p.journalInvoice!=='function'||typeof p.closeCycle!=='function'||typeof p.successorReserve!=='function'||typeof p.successorQuote!=='function'||typeof p.successorInvoiceReserve!=='function'||typeof p.successorInvoice!=='function'||typeof p.successorClose!=='function')throw Error('BILLING_COMMAND_UNAVAILABLE');
 const service=createCompleteBillingLifecycleCommandService(p,config.clock);
 return createBillingCandidateAdmission(config,BILLING_COMMAND_PATH,parseCompleteBillingLifecycleCommand,service.run,budget);
}
