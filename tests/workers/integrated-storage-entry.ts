// CI only: actual Node bridge + HTTP storage runtime. No production entry
// registration, credential provisioning or external network.
import {httpServerHandler} from 'cloudflare:node';
import {env} from 'cloudflare:workers';
import {createApp} from '../../src/http/app.ts';
import {createIdentityRuntime} from '../../src/http/identity-runtime.ts';
import {composeHttpStorageApi} from '../../src/http/http-storage-api.ts';
import {createHttpStorageRuntime,type HttpStorageRuntimeConfig} from '../../src/storage/http-storage-runtime.ts';
import {createStorageEdgeDispatcher} from '../../src/workers/storage-edge-policy.ts';
import {dispatchCandidateApi} from '../../src/workers/candidate-api-dispatch.ts';
import {createStorageBridgeAdmission} from '../../src/workers/storage-bridge-admission.ts';
const bindings=env as Record<string,unknown>;
const cfg=JSON.parse(String(bindings.INTEGRATED_STORAGE_FIXTURE)) as HttpStorageRuntimeConfig;
const config={url:cfg.machine!.url,publishableKey:cfg.machine!.publishableKey,allowedOrigin:'https://app.example.test',groupDirectoryEnabled:true,groupIntakeSettingsEnabled:true,dataIntakeEnabled:true,dataProcessingEnabled:true,attachmentPlanningEnabled:true};
const runtime=createHttpStorageRuntime(cfg)!;
const composed=composeHttpStorageApi(config,runtime);
const identity=createIdentityRuntime(composed.config);
const admission=createStorageBridgeAdmission();
const server=createApp(composed.config,fetch,composed.service,composed.multipartFactory,identity,admission.consume);
const handler=httpServerHandler(server);
const baseHandler=httpServerHandler(createApp(config,fetch,undefined,undefined,identity));
const edge=createStorageEdgeDispatcher(config.allowedOrigin,runtime.capabilities,token=>identity.gateway!.verifiedTransferActor(token),async()=>{throw Error('dispatch context required');});
export default {
 async fetch(request:Request,bindings:unknown,ctx:unknown):Promise<Response>{
  // Keep a single local admission guard. Supply the current invocation's
  // bridge context explicitly; never retain another request's I/O objects.
  return dispatchCandidateApi(request,bindings as Record<string,unknown>,config.allowedOrigin,runtime.capabilities,r=>baseHandler.fetch(r,bindings,ctx),r=>edge(r,bindings as Record<string,unknown>,async(normalized,actor)=>{const revoke=admission.issue(normalized,actor);try{return await handler.fetch(normalized,bindings,ctx);}finally{revoke();}}));
 }
};
