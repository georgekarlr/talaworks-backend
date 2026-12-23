import {bindCheckout} from '../http/annual-checkout.ts';
import {availableOwnerService} from './annual-owner-edge.ts';
import {createCompatibilityWorker} from './compatibility-runtime.ts';
import {paymongoPath,receivePaymongo} from './paymongo-webhook.mjs';

export function createAnnualApi(env:Record<string,unknown>){
 const {worker,compatibilityBaseDispatch}=createCompatibilityWorker(env,bindCheckout(availableOwnerService(env)));
 const annual={
  async fetch(request:Request,bindings:unknown,ctx:unknown):Promise<Response>{
   if(new URL(request.url).pathname===paymongoPath)return receivePaymongo(request,bindings);
   return worker.fetch(request,bindings,ctx);
  }
 };
 return {worker:annual,compatibilityBaseDispatch};
}
