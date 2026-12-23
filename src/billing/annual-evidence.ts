import {createHmac} from 'node:crypto';
import {readCheckoutEvidence,type ReadbackEvidence} from './payment-reconciliation.ts';
import {paidEvent} from './annual-checkout-service.ts';
import {annualMerchant,checkedTarget,type Target,type Review} from './annual-monitor.ts';

type Bindings={
  PAYMONGO_SECRET_KEY:string;
  PAYMONGO_NOTIFICATIONS:Parameters<typeof paidEvent>[0];
  TALAWORKS_ANNUAL_PROOF_KEY:string;
};
// A proof is generated only after the stored checkout's current payment and
// a signed live inbox delivery agree. The database credential cannot sign.
export async function reviewAnnualCheckout(env:Bindings,input:Target,http=fetch,clock=Date.now):Promise<Review>{
  const target=checkedTarget(input);
  const signingKey=env.TALAWORKS_ANNUAL_PROOF_KEY;
  if(typeof signingKey!=='string'||!/^[a-f0-9]{64}$/.test(signingKey))throw Error('ANNUAL_PROOF_UNAVAILABLE');
  const proof=await readCheckoutEvidence({...target,merchantReference:annualMerchant,currency:'PHP'},
    env.PAYMONGO_SECRET_KEY,http,AbortSignal.timeout(15000),clock,'qrph');
  if(typeof proof==='string')return {status:proof};
  const event=await paidEvent(env.PAYMONGO_NOTIFICATIONS,proof.paymentId);
  return signAnnualProof(proof,event,signingKey,clock);
}

type ArchiveConflict=Omit<ReadbackEvidence,'source'>&{source:'archive-review'};
export function signAnnualProof(proof:ReadbackEvidence|ArchiveConflict,event:string,signingKey:string,clock:()=>number){
  const type=proof.source==='archive-review'?'talaworks.annual.archived-payment.v1':'talaworks.annual.paid.v1';
  const envelope=JSON.stringify({type,merchant:annualMerchant,
    invoice:proof.invoiceId,checkout:proof.checkoutId,payment:proof.paymentId,event,
    amount:proof.paidMinor,currency:proof.currency,paid:Date.parse(proof.paidAt)/1000,issued:Math.floor(clock()/1000)});
  const mac=createHmac('sha256',Buffer.from(signingKey,'hex')).update(envelope).digest('hex');
  return {status:'verified' as const,envelope,mac};
}
