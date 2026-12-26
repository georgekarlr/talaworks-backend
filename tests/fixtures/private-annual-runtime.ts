// Offline fixture only. Never deploy this module.
import {annualMethods} from '../../src/billing/qrph.ts';
import {createAnnualCheckoutService} from '../../src/billing/annual-checkout-service.ts';
import {privateAnnualQuery,type AnnualStore} from '../../src/billing/annual-store.ts';
import {reconcileAnnualBatch} from '../../src/billing/annual-reconciliation.ts';

type Create=Parameters<typeof createAnnualCheckoutService>;
type Checkout=ReturnType<typeof createAnnualCheckoutService>['annualCheckout'];
type Bindings={
  TALAWORKS_ANNUAL_STORE?:AnnualStore;
  PAYMONGO_NOTIFICATIONS?:Create[2]&Parameters<typeof reconcileAnnualBatch>[0];
  PAYMONGO_SECRET_KEY?:string;
  PAYMONGO_MERCHANT_REFERENCE?:string;
  PAYMONGO_METHODS?:string;
  TALAWORKS_RECONCILIATION_REVIEWED?:string;
  TALAWORKS_ANNUAL_CHECKOUT_REVIEWED?:string;
};
const unavailable=():never=>{throw Error('ANNUAL_BILLING_UNAVAILABLE');};

function billing(env:Bindings,http:typeof fetch){
  const {TALAWORKS_ANNUAL_STORE:store,PAYMONGO_NOTIFICATIONS:db,
    PAYMONGO_SECRET_KEY:secretKey,PAYMONGO_MERCHANT_REFERENCE:merchantReference}=env;
  if(env.TALAWORKS_RECONCILIATION_REVIEWED!=='true'||!db||!store||typeof store.annualOperation!=='function'||
     !secretKey||!merchantReference||!env.PAYMONGO_METHODS)return unavailable();
  // The service constructor validates each method, key and merchant before I/O.
  const paymentMethods=annualMethods(env.PAYMONGO_METHODS);
  const service=createAnnualCheckoutService({merchantReference,secretKey,paymentMethods},privateAnnualQuery(store),db,http);
  return {service,db,merchantReference};
}

export async function privateCheckout(env:Bindings,owner:Parameters<Checkout>[0],command:Parameters<Checkout>[1],http:typeof fetch){
  if(env.TALAWORKS_ANNUAL_CHECKOUT_REVIEWED!=='true')return unavailable();
  try{return await billing(env,http).service.annualCheckout(owner,command);}
  catch{return unavailable();}
}

export async function scheduledReconciliation(env:Bindings,http:typeof fetch){
  if(env.TALAWORKS_RECONCILIATION_REVIEWED!=='true')return {state:'disabled'} as const;
  try{
    const {service,db,merchantReference}=billing(env,http);
    return await reconcileAnnualBatch(db,merchantReference,service);
  }catch{return unavailable();}
}
