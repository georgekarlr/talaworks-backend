import type {PrivateObjectStore} from './private-object-store.ts';
import type {VerifiedRemovalStore} from './attachment-cleanup.ts';

// The signed command supplies the organization and storage binding. Only an
// authoritative absence can return null. Ambiguous results must throw.
export type OwnerStore=PrivateObjectStore & VerifiedRemovalStore & {
 recoverVersion(id:string,signal:AbortSignal):Promise<string|null>;
};
export type OwnerProvider={
 readonly volume?:string;
 resolve(organizationId:string,target:Record<string,unknown>):OwnerStore;
};
