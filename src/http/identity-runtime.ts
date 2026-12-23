import {createGateway,type OnlineConfig} from './gateway.ts';
import {createCredentialService} from './credentials.ts';

// Shared identity services; both the Node HTTP adapter and the native Worker
// probe use the same validated configuration and the same service instances.
export function createIdentityRuntime(config?:OnlineConfig,fetcher:typeof fetch=fetch){
 const gateway=config?createGateway(config,fetcher):null;
 const credentials=gateway&&config?.credentialConfig?createCredentialService(config.credentialConfig,gateway):null;
 return {gateway,credentials};
}
export type IdentityRuntime=ReturnType<typeof createIdentityRuntime>;
