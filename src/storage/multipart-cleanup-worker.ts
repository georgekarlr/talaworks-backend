import {createMultipartCleanupCoordinator} from './multipart-cleanup-coordinator.ts';
import {createMultipartCleanupRepository} from './multipart-cleanup-repository.ts';
import {createMultipartRecoveryRepository} from './multipart-recovery-repository.ts';
import {createB2MultipartCleanupStore} from './b2-multipart-cleanup-store.ts';
import {destinationFingerprint,parseScopedByosKeyConfig,byosTransferAdapterConfig,type DestinationMode} from './destination-manifest.ts';
import type {TransferPool} from './transfer-repository.ts';
// Private candidate only. No environment loader, scheduler, route, grants or
// runtime registration. Configuration must come from a trusted worker secret.
// Derive the physical binding from the very same parsed configuration as the
// provider adapter; there is no separately supplied fingerprint to mismatch.
export function createBoundMultipartCleanupWorker(pool:TransferPool,mode:DestinationMode,rawConfig:unknown,http:typeof fetch=fetch){
 if(mode!=='byos'&&mode!=='talaworks_managed')throw Error('MULTIPART_CLEANUP_WORKER_UNAVAILABLE');
 const config=parseScopedByosKeyConfig(rawConfig);
 const binding={destinationId:config.destinationId,mode,fingerprint:destinationFingerprint(mode,config)};
 const store=createB2MultipartCleanupStore(byosTransferAdapterConfig(config),http);
 return createMultipartCleanupCoordinator(binding,createMultipartCleanupRepository(pool,binding),createMultipartRecoveryRepository(pool,binding),store);
}
