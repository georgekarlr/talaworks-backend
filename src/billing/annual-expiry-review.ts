// Restricted support review only. Never called by polling, the browser or
// the scheduled monitor. A proof alone cannot release a pending claim.
import {createHmac} from 'node:crypto';
import {annualMerchant,checkedTarget,type Target} from './annual-monitor.ts';
import {requireUnpaidExpiry} from './payment-reconciliation.ts';

type Review={caseId:string;outcome:'confirmed-unpaid'};
type Bindings={PAYMONGO_SECRET_KEY:string;TALAWORKS_ANNUAL_PROOF_KEY:string};
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

export async function reviewExpiredAnnualCheckout(env:Bindings,input:Target,review:Review,http:typeof fetch,clock=Date.now){
 const target=checkedTarget(input);
 const key=env.TALAWORKS_ANNUAL_PROOF_KEY,caseId=review?.caseId;
 if(review?.outcome!=='confirmed-unpaid'||typeof caseId!=='string'||!uuid.test(caseId)||
    typeof key!=='string'||!/^[a-f0-9]{64}$/.test(key)||target.createdAt>clock())
  throw Error('ANNUAL_EXPIRY_REVIEW_REQUIRED');
 await requireUnpaidExpiry({...target,merchantReference:annualMerchant,currency:'PHP'},
  env.PAYMONGO_SECRET_KEY,http,AbortSignal.timeout(15000),clock);
 const envelope=JSON.stringify({type:'talaworks.annual.expired-unpaid.v1',merchant:annualMerchant,
  caseId,invoice:target.invoiceId,checkout:target.checkoutId,amount:target.payableMinor,
  currency:'PHP',started:target.createdAt,issued:Math.floor(clock()/1000)});
 const mac=createHmac('sha256',Buffer.from(key,'hex')).update('tw-expiry-v1:'+envelope).digest('hex');
 return Object.freeze({envelope,mac});
}
