import {byosFingerprint,type ByosBinding} from './byos-binding.ts';
import type {B2Config} from './b2-private-store.ts';
export type RuntimeDestination={destinationId:string;mode:'talaworks_managed';fingerprint:null}|{destinationId:string;mode:'byos';fingerprint:string};
export type ByosTransferConfig=ByosBinding&{keyId:string;applicationKey:string};
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const opaque=/^[A-Za-z0-9._-]{1,512}$/;
const fail=():never=>{throw Error('DESTINATION_MANIFEST_INVALID');};
// API process accepts transfer credentials only; cleanup credentials remain in a separate worker.
export function parseScopedByosKeyConfig(value:unknown):ByosTransferConfig{
 if(!value||typeof value!=='object'||Array.isArray(value))return fail();
 const v=value as Record<string,unknown>;
 if(Object.keys(v).sort().join(',')!=='accountId,applicationKey,bucketId,destinationId,keyId,prefix'||typeof v.destinationId!=='string'||!uuid.test(v.destinationId)||typeof v.accountId!=='string'||!opaque.test(v.accountId)||typeof v.bucketId!=='string'||!opaque.test(v.bucketId)||typeof v.prefix!=='string'||!/^[a-z0-9-]{1,40}\/$/.test(v.prefix)||typeof v.keyId!=='string'||!opaque.test(v.keyId)||typeof v.applicationKey!=='string'||!/^[!-~]{20,4096}$/.test(v.applicationKey))return fail();
 return {destinationId:v.destinationId,accountId:v.accountId,bucketId:v.bucketId,prefix:v.prefix,keyId:v.keyId,applicationKey:v.applicationKey};
}
export const parseByosTransferConfig=parseScopedByosKeyConfig;
export function buildDestinationManifest(managed:readonly B2Config[],byos:readonly ByosTransferConfig[]):RuntimeDestination[]{
 const all:RuntimeDestination[]=[...managed.map(x=>({destinationId:x.destinationId,mode:'talaworks_managed' as const,fingerprint:null})),...byos.map(x=>({destinationId:x.destinationId,mode:'byos' as const,fingerprint:byosFingerprint(x)}))];
 if(all.length<1||all.length>32||all.some(x=>!uuid.test(x.destinationId))||new Set(all.map(x=>x.destinationId)).size!==all.length)return fail();
 return all;
}
export function byosTransferAdapterConfig(c:ByosTransferConfig):B2Config{
 return {destinationId:c.destinationId,bucketId:c.bucketId,prefix:c.prefix,keyId:c.keyId,applicationKey:c.applicationKey,expectedAccountId:c.accountId};
}
