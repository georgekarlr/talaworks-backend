import {createHash} from 'node:crypto';
import {byosFingerprint,type ByosBinding} from './byos-binding.ts';
import type {B2Config} from './b2-private-store.ts';
export type DestinationMode='talaworks_managed'|'byos';
export type RuntimeDestination={destinationId:string;mode:DestinationMode;fingerprint:string};
export function destinationFingerprint(mode:DestinationMode,b:ByosBinding){
 return mode==='byos'?byosFingerprint(b):createHash('sha256').update(JSON.stringify(['b2-native-v4-managed',b.destinationId,b.accountId,b.bucketId,b.prefix+b.destinationId+'/'])).digest('hex');
}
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
export function buildDestinationManifest(managed:readonly ByosTransferConfig[],byos:readonly ByosTransferConfig[]):RuntimeDestination[]{
 const all:RuntimeDestination[]=[...managed.map(x=>({destinationId:x.destinationId,mode:'talaworks_managed' as const,fingerprint:destinationFingerprint('talaworks_managed',x)})),...byos.map(x=>({destinationId:x.destinationId,mode:'byos' as const,fingerprint:destinationFingerprint('byos',x)}))];
 if(all.length<1||all.length>32||all.some(x=>!uuid.test(x.destinationId))||new Set(all.map(x=>x.destinationId)).size!==all.length)return fail();
 return all;
}
export function byosTransferAdapterConfig(c:ByosTransferConfig):B2Config{
 return {destinationId:c.destinationId,bucketId:c.bucketId,prefix:c.prefix,keyId:c.keyId,applicationKey:c.applicationKey,expectedAccountId:c.accountId};
}

export function managedTransferConfig(c:ByosTransferConfig):B2Config{
 return {...byosTransferAdapterConfig(c),managedTransfer:true};
}

// Role-specific catalogs are injected by distinct worker secret sources.
// Role labels are configuration guards, not a substitute for verifying
// the provider's actual key capabilities during account authorization.
export type ProviderCredentialRole='inspection'|'cleanup'|'multipart-cleanup';
export type ProviderCredentialEntry<R extends ProviderCredentialRole>={role:R;mode:DestinationMode;config:unknown};
export function parseProviderCredentialCatalog<R extends ProviderCredentialRole>(raw:unknown,role:R){
 if(!Array.isArray(raw)||raw.length>32)return fail();
 const seen=new Set<string>(),keys=new Set<string>();
 return Object.freeze(raw.map(value=>{
  if(!value||typeof value!=='object'||Array.isArray(value)||Object.keys(value).sort().join(',')!=='config,mode,role'||value.role!==role||
   (value.mode!=='talaworks_managed'&&value.mode!=='byos'))return fail();
  const config=Object.freeze(parseScopedByosKeyConfig(value.config));
  if(seen.has(config.destinationId)||keys.has(config.accountId+'\n'+config.keyId))return fail();
  seen.add(config.destinationId);keys.add(config.accountId+'\n'+config.keyId);
  const destination=Object.freeze({destinationId:config.destinationId,mode:value.mode as DestinationMode,fingerprint:destinationFingerprint(value.mode,config)});
  return Object.freeze({role,config,destination});
 }));
}
