// An optional private service binding. The public API has no SQL transport,
// provider key, payment proof or ability to select a settlement target.
import type {AnnualCheckoutService} from '../billing/annual-checkout-service.ts';
type Execute=AnnualCheckoutService['execute'];
type Owner=Parameters<Execute>[0];
type Command=Parameters<Execute>[1];
export type AnnualBillingBinding={
  annualCheckout(owner:Owner,command:Command):ReturnType<Execute>;
};
type Bindings={
  TALAWORKS_WORKER_API_REVIEWED?:string;
  TALAWORKS_WORKER_PUBLIC_API_REVIEWED?:string;
  TALAWORKS_WORKER_ORGANIZATION_REVIEWED?:string;
  TALAWORKS_ANNUAL_CHECKOUT_REVIEWED?:string;
  TALAWORKS_ANNUAL_BILLING?:AnnualBillingBinding;
};

export function reviewedAnnualCheckout(env:Bindings):Pick<AnnualCheckoutService,'execute'>|undefined{
  const binding=env.TALAWORKS_ANNUAL_BILLING;
  if(env.TALAWORKS_WORKER_API_REVIEWED!=='true'||env.TALAWORKS_WORKER_PUBLIC_API_REVIEWED!=='true'||
    env.TALAWORKS_WORKER_ORGANIZATION_REVIEWED!=='true'||env.TALAWORKS_ANNUAL_CHECKOUT_REVIEWED!=='true'||
    !binding||typeof binding.annualCheckout!=='function')return;
  return {
    async execute(owner,command,signal){
      signal.throwIfAborted();
      const result=await binding.annualCheckout(owner,command);
      signal.throwIfAborted();
      if(result.organizationId!==owner.organizationId)throw Error('ANNUAL_PAYMENT_UNCONFIRMED');
      // No provider response, RPC auxiliary fields or privileged IDs reach the client.
      const {organizationId,status}=result;
      if(status==='checkout'){
        if(command.action==='check'||typeof result.checkoutUrl!=='string')throw Error('ANNUAL_PAYMENT_UNCONFIRMED');
        const url=new URL(result.checkoutUrl);
        if(url.origin!=='https://checkout.paymongo.com'||url.href!==result.checkoutUrl||url.username||url.password||
          url.pathname==='/'||url.href.length>4096)throw Error('ANNUAL_PAYMENT_UNCONFIRMED');
        return {organizationId,status,checkoutUrl:url.href};
      }
      if(!['confirmed','retry','waiting','expired','resume'].includes(status))throw Error('ANNUAL_PAYMENT_UNCONFIRMED');
      return {organizationId,status};
    }
  };
}
