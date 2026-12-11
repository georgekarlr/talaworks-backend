// Inactive, injected-port composition. No configuration discovery, route
// registration, credential acquisition, provider client, or external I/O
// at construction. A caller must supply an already scoped domain port.
import type {CanonicalDomainClient} from './user-storage-rpc.ts';
import {createStorageRepositoryScope,type VerifyStorageActor} from './user-storage-repository-scope.ts';
import {createUserStorageDomainRepositories} from './user-storage-domain-repositories.ts';
import type {VerifiedActor} from './transfer-repository.ts';
import type {RuntimeDestination} from './destination-manifest.ts';
export function createUserStorageDomainRuntime(input:Readonly<{
 client:CanonicalDomainClient;verify:VerifyStorageActor;actor:VerifiedActor;
 manifest:readonly RuntimeDestination[];signal:AbortSignal;
}>){
 const scope=createStorageRepositoryScope(input.verify,input.manifest,input.actor,input.signal);
 return createUserStorageDomainRepositories(input.client,scope);
}
