import type {StagedReservation,PrivateStagingReader} from './staged-object-verifier.ts';
export type ObjectGeneration={objectId:string;generation:string};
export interface PrivateObjectStore {
 readonly destinationId:string;
 // Called only after a durable single-attempt claim. Never blindly retry a write.
 put(reservation:StagedReservation,bytes:Uint8Array,signal:AbortSignal):Promise<ObjectGeneration>;
 reader(ref:ObjectGeneration):PrivateStagingReader;
}
export class StorageUnavailable extends Error{
 constructor(){super('PRIVATE_STORAGE_UNAVAILABLE');}
}
