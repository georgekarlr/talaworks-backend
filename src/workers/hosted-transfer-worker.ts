// Source-only native composition. No default export or serving registration.
// Keep the factory instance at the trusted host level for the shared local
// edge ceiling; provide the current invocation's bindings/context per call.
import {createHostedTransferEdge} from './hosted-transfer-edge.ts';
import {hostedApplicationBridge} from './hosted-application-bridge.ts';

type Args=Parameters<typeof createHostedTransferEdge>;
export function createHostedTransferWorker(
 env:Args[0],base:Args[1],config:Args[2],verify:Args[3],
 authority:Args[4],broker:Args[5],clock:Args[7]=Date.now
){
 const dispatch=createHostedTransferEdge(env,base,config,verify,authority,broker,hostedApplicationBridge,clock);
 if(!dispatch)return null;
 return Object.freeze({
  fetch:(request:Request,bindings:unknown,ctx:unknown)=>dispatch(request,{bindings,ctx})
 });
}
