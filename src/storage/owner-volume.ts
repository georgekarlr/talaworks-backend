import {privateVolume} from './private-volume.ts';
import type {OwnerProvider} from './owner-store.ts';
import {StorageUnavailable} from './private-object-store.ts';

export async function ownerVolume(root:string,volume:string):Promise<OwnerProvider>{
 const scoped=await privateVolume(root,volume);
 return {volume,resolve(org,target){
  if(target.volume!==volume||target.bucketId!==undefined||target.accountId!==undefined)throw new StorageUnavailable();
  const {write,...store}=scoped(org,'owner');
  return store;
 }};
}
