import type {RuntimeConfig} from './attachment-runtime-config.ts';
import {buildDestinationManifest,byosTransferAdapterConfig} from './destination-manifest.ts';
import type {TransferPool,VerifiedActor} from './transfer-repository.ts';
import {createB2Access,createB2PrivateStore} from './b2-private-store.ts';
import {createB2MultipartStore} from './b2-multipart-store.ts';
import {createMultipartRepository} from './multipart-repository.ts';
import {createMultipartOrchestrator,type MultipartStore} from './multipart-orchestrator.ts';
import {createMultipartCommitService,type MultipartReadBinding} from './multipart-commit.ts';

type Env=Record<string,string|undefined>;
const fail=():never=>{throw Error('MULTIPART_RUNTIME_NOT_READY');};
// Explicit opt-in, reviewed prerequisites, no secret reads here. Never enable
// the base attachment runtime implicitly or require its configuration when off.
export function multipartRuntimeRequested(env:Env):boolean{
 const flag=env.TALAWORKS_MULTIPART_RUNTIME_ENABLED??'false';
 if(flag==='false')return false;
 if(flag!=='true'||env.TALAWORKS_MULTIPART_RUNTIME_REVIEWED!=='true'||
    env.TALAWORKS_ATTACHMENT_TRANSFER_ENABLED!=='true'||env.TALAWORKS_ATTACHMENT_RUNTIME_REVIEWED!=='true'||
    env.TALAWORKS_FILE_LIFECYCLE_ENABLED!=='true')return fail();
 return true;
}
export async function prepareMultipartService(pool:TransferPool,config:Pick<RuntimeConfig,'stores'|'byosStores'>,http:typeof fetch=fetch,signal=AbortSignal.timeout(60000)){
 // Both adapters and physical manifest are derived from the same validated
 // server configuration. Transfer keys require list capability for reconciliation.
 const manifest=buildDestinationManifest(config.stores,config.byosStores);
 const configs=[...config.stores,...config.byosStores].map(byosTransferAdapterConfig);
 for(const c of configs){
  if(signal.aborted)return fail();
  await createB2Access(c,http,false,true).authorize(signal);
 }
 if(signal.aborted)return fail();
 const uploads=new Map(configs.map(c=>[c.destinationId,createB2MultipartStore(c,http)]));
 const bindings=manifest.map((b,i)=>{
  const store=createB2PrivateStore(configs[i],http);
  if(store.destinationId!==b.destinationId)return fail();
  return {...b,store:{destinationId:store.destinationId,reader:store.reader}};
 });
 return composeMultipartService(pool,bindings,uploads);
}

export function composeMultipartService(pool:TransferPool,bindings:readonly MultipartReadBinding[],uploads:ReadonlyMap<string,MultipartStore>){
 const manifest=bindings.map(({destinationId,mode,fingerprint})=>({destinationId,mode,fingerprint}));
 if(!manifest.length||manifest.length!==uploads.size||manifest.some(b=>uploads.get(b.destinationId)?.destinationId!==b.destinationId))return fail();
 // Per request: never share pinned actor/session state between requests.
 // No credentials, provider references, work projections or raw repositories
 // leave this server-only factory. Provider finish is not a canonical commit.
 return (verify:()=>Promise<VerifiedActor>)=>{
  let actor:VerifiedActor|undefined;
  const verified=async()=>{
   const a=await verify();
   if(!a||typeof a.principalId!=='string'||typeof a.sessionId!=='string'||actor&&(a.principalId!==actor.principalId||a.sessionId!==actor.sessionId))return fail();
   actor={principalId:a.principalId,sessionId:a.sessionId};return {...actor};
  };
  const repo=createMultipartRepository(pool,verified,manifest);
  const upload=createMultipartOrchestrator(repo,id=>uploads.get(id));
  const commit=createMultipartCommitService(pool,verified,bindings);
  // Keep the legacy Linux service on its ordinary mutable-buffer contract.
  const {uploadOwnedPart:unusedOwnedPart,...ordinary}=upload;
  return Object.freeze({...ordinary,commit});
 };
}
