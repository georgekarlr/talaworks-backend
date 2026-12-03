import {createMultipartCommitService} from './multipart-commit.ts';
import {buildDestinationManifest,parseScopedByosKeyConfig,byosTransferAdapterConfig} from './destination-manifest.ts';
import {createB2PrivateStore} from './b2-private-store.ts';
import type {TransferPool,VerifiedActor} from './transfer-repository.ts';
// Private candidate only. Trusted transfer configurations, never browser input.
// Derive the physical manifest and reader from the same parsed configuration.
// No routes, grants, runtime registration or credential loading here.
export function createBoundMultipartCommitService(pool:TransferPool,verify:()=>Promise<VerifiedActor>,managed:readonly unknown[],byos:readonly unknown[],http:typeof fetch=fetch,now=Date.now){
 if(!Array.isArray(managed)||!Array.isArray(byos)||managed.length+byos.length<1||managed.length+byos.length>32)throw Error('MULTIPART_COMMIT_UNAVAILABLE');
 const m=managed.map(parseScopedByosKeyConfig),b=byos.map(parseScopedByosKeyConfig);
 const manifest=buildDestinationManifest(m,b),configs=[...m,...b];
 return createMultipartCommitService(pool,verify,manifest.map((binding,i)=>{
  const store=createB2PrivateStore(byosTransferAdapterConfig(configs[i]),http);
  return {...binding,store:{destinationId:store.destinationId,reader:store.reader}};
 }),now);
}
