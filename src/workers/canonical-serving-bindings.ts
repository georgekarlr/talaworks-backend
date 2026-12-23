import {managedRow} from '../storage/managed-application-key.ts';
// Server-side configuration only. No request data, filesystem, provider
// calls, default credentials, or ability to lift the deployment interlock.
import {buildDestinationManifest,parseScopedByosKeyConfig,destinationFingerprint,type RuntimeDestination} from '../storage/destination-manifest.ts';
import type {CanonicalStorageRuntimeConfig,HttpStorageReview} from '../storage/canonical-storage-runtime.ts';
import {readWorkerMachineConfig} from './machine-bindings.ts';
import {readCanonicalRequestAdmissionBinding} from './canonical-admission-bindings.ts';
import {readWorkerApiConfig} from './api-config.ts';

type Env=Readonly<Record<string,unknown>>;
const fail=():never=>{throw Error('CANONICAL_SERVING_BINDINGS_UNAVAILABLE');};
const exact=(v:unknown,k:string)=>!!v&&typeof v==='object'&&!Array.isArray(v)&&Object.keys(v).sort().join(',')===k;
function json(raw:unknown,max:number):unknown{
 if(typeof raw!=='string'||!raw.length||new TextEncoder().encode(raw).byteLength>max)return fail();
 return JSON.parse(raw);
}
function stores(raw:unknown,max:number,env?:Env){
 const rows=json(raw,max===32?65536:2097152);
 if(!Array.isArray(rows)||rows.length>max)return fail();
 return Object.freeze(rows.map(row=>Object.freeze(parseScopedByosKeyConfig(env?managedRow(row,env):row))));
}
function manifestKey(entries:readonly RuntimeDestination[]){
 return JSON.stringify(entries.map(x=>[x.destinationId,x.mode,x.fingerprint]).sort((a,b)=>a[0]<b[0]?-1:a[0]>b[0]?1:0));
}
type ServingBindings=Readonly<{base:NonNullable<ReturnType<typeof readWorkerApiConfig>>;storage:Omit<CanonicalStorageRuntimeConfig,'machine'>}>;
function readSharedStorageBindings(env:Env,scoped=false):ServingBindings{
 if(env.TALAWORKS_WORKER_PUBLIC_API_REVIEWED!=='true'||env.TALAWORKS_WORKER_STORAGE_ROUTES_REVIEWED!=='true'||
  env.TALAWORKS_WORKER_ACCEPTANCE_REVIEWED!=='false'||env.TALAWORKS_WORKER_PROBE_REVIEWED!=='false')return fail();
 const base=readWorkerApiConfig({...env});
 if(!base||
  !base.groupDirectoryEnabled||!base.groupIntakeSettingsEnabled||!base.dataIntakeEnabled||!base.dataProcessingEnabled||!base.attachmentPlanningEnabled)return fail();
 // No cleanup credentials in this composition. Machine config also
 // rejects the opposite-purpose identity, even if its review flags are off.
 for(const key of Object.keys(env)){
  if(key.startsWith('TALAWORKS_')&&/CLEANUP|REMOVAL/.test(key)&&env[key]!==undefined&&env[key]!=='false')return fail();
 }
 const limiter=env.TALAWORKS_STORAGE_RATE_LIMITER as {limit?:unknown}|undefined;
 if(typeof limiter?.limit!=='function')return fail();
 const raw=json(env.TALAWORKS_CANONICAL_STORAGE_REVIEW,4096);
 if(!exact(raw,'enabled,fileLifecycle,multipart,releasedDownloads,releasedPages,reviewed,staffMultipart,staffPages,staffTransfers')||
  Object.values(raw as Record<string,unknown>).some(v=>typeof v!=='boolean'))return fail();
 const review=Object.freeze({...raw as HttpStorageReview});
 if(review.enabled!==true||review.reviewed!==true||review.fileLifecycle!==true||
  review.staffTransfers&&!review.staffPages||review.releasedDownloads!==review.releasedPages||
  review.staffMultipart&&(!review.staffTransfers||!review.multipart))return fail();
 const max=scoped?1024:32;
 const managed=stores(env.TALAWORKS_CANONICAL_MANAGED_DESTINATIONS,max,scoped?env:undefined),byos=stores(env.TALAWORKS_CANONICAL_BYOS_DESTINATIONS,max);
 const actual=scoped?[...managed.map(x=>({destinationId:x.destinationId,mode:'talaworks_managed' as const,fingerprint:destinationFingerprint('talaworks_managed',x)})),...byos.map(x=>({destinationId:x.destinationId,mode:'byos' as const,fingerprint:destinationFingerprint('byos',x)}))]:buildDestinationManifest(managed,byos);
 if(actual.length<1||actual.length>max||new Set(actual.map(x=>x.destinationId)).size!==actual.length)return fail();
 const pinned=json(env.TALAWORKS_CANONICAL_DESTINATION_MANIFEST,scoped?262144:16384);
 if(!Array.isArray(pinned)||pinned.length!==actual.length||pinned.some(x=>!exact(x,'destinationId,fingerprint,mode')||
  typeof x.destinationId!=='string'||! /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(x.destinationId)||
  typeof x.fingerprint!=='string'||! /^[0-9a-f]{64}$/.test(x.fingerprint)||!['talaworks_managed','byos'].includes(x.mode))||
  manifestKey(actual)!==manifestKey(pinned))return fail();
 const rawKey=env.TALAWORKS_CANONICAL_INTENT_KEY;
 if(typeof rawKey!=='string'||! /^[0-9a-f]{64}$/.test(rawKey)||/^0{64}$/.test(rawKey))return fail();
 const intentKey=Uint8Array.from(rawKey.match(/../g)!.map(x=>parseInt(x,16)));
 return Object.freeze({base:Object.freeze(base),storage:Object.freeze({review,managed,byos,intentKey})});
}

// Historical candidate only. New user-session serving has no machine or DO binding.
export function readCanonicalServingBindings(env:Env):ServingBindings{
 const configured=readSharedStorageBindings(env),machine=readWorkerMachineConfig(env,'transfer');
 if(!machine||machine.url!==configured.base.url||machine.publishableKey!==configured.base.publishableKey)return fail();
 readCanonicalRequestAdmissionBinding(env);
 return configured;
}
export function readUserStorageServingBindings(env:Env):ServingBindings&Readonly<{proofKey:Uint8Array}>{
 const configured=readSharedStorageBindings(env,true),raw=env.TALAWORKS_USER_STORAGE_PROOF_KEY;
 if(typeof raw!=='string'||! /^[0-9a-f]{64}$/.test(raw)||/^0{64}$/.test(raw)||raw===env.TALAWORKS_CANONICAL_INTENT_KEY)return fail();
 return Object.freeze({...configured,proofKey:Uint8Array.from(raw.match(/../g)!.map(x=>parseInt(x,16)))});
}
