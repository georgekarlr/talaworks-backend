// Inactive source assembly using injected, request-owned ports only.
// No credential acquisition, deployment configuration or default transport.
import {ApiError} from '../http/gateway.ts';
import type {UserStorageRequestPorts} from '../storage/user-storage-rpc.ts';
import type {RuntimeDestination} from '../storage/destination-manifest.ts';
import type {LedgerRequestContext} from './workflow-ledger-request-admission.ts';
import type {UserStorageServingConfig} from './user-storage-serving-composition.ts';
import {storageMetadataRpcForRoute} from './canonical-identity-rpcs.ts';
import type {MetadataRpc} from './storage-metadata-adapter.ts';
const fail=():never=>{throw new ApiError(503,'SERVICE_UNAVAILABLE');};
const same=(a:RuntimeDestination,b:RuntimeDestination)=>a.destinationId===b.destinationId&&a.mode===b.mode&&a.fingerprint===b.fingerprint;
type RuntimeResult=ReturnType<UserStorageServingConfig['runtime']>;
type Dependencies=Readonly<{
 // These dependencies are supplied by an isolated composition fixture.
 // They must be bound to the same admitted context, not global clients.
 storage:(context:LedgerRequestContext,request:Request)=>UserStorageRequestPorts;
 metadata:(context:LedgerRequestContext,request:Request)=>MetadataRpc;
 runtime:UserStorageServingConfig['runtime'];
}>;
export function createInactiveStorageRuntimePorts(deps:Dependencies):Pick<UserStorageServingConfig,'ports'|'runtime'>{
 if(typeof deps?.storage!=='function'||typeof deps.metadata!=='function'||typeof deps.runtime!=='function')return fail();
 const issued=new WeakMap<LedgerRequestContext,UserStorageRequestPorts>();
 return Object.freeze({
  ports(context,request){
   if(context.signal.aborted||request.signal.aborted||issued.has(context))return fail();
   const path=new URL(request.url).pathname,name=storageMetadataRpcForRoute(path,request.method);
   const storage=deps.storage(context,request);
   if(!storage||typeof storage.resolveScope!=='function'||typeof storage.rpc!=='function'||!storage.client)return fail();
   const rawMetadata=name?deps.metadata(context,request):undefined;
   if(name&&typeof rawMetadata!=='function')return fail();
   const metadata:MetadataRpc=async(rpc,args)=>{
    if(context.signal.aborted||!rawMetadata||rpc!==name)return fail();
    const current=await context.verify();
    if(context.signal.aborted||current.principalId!==context.actor.principalId||current.sessionId!==context.actor.sessionId)return fail();
    return rawMetadata(rpc,args);
   };
   issued.set(context,storage);
   return Object.freeze({storage,metadata});
  },
  runtime(selected,context,ports):RuntimeResult{
   if(context.signal.aborted||issued.get(context)!==ports||!Array.isArray(selected)||selected.length<1||selected.length>32)return fail();
   // One runtime per admitted context. Selection is already authoritative;
   // compare the actual constructed runtime manifest, not an asserted copy.
   issued.delete(context);
   const expected=Object.freeze(selected.map(x=>Object.freeze({...x})));
   if(new Set(expected.map(x=>x.destinationId)).size!==expected.length)return fail();
   const result=deps.runtime(expected,context,ports);
   const manifest=result?.runtime?.manifest;
   if(!Array.isArray(manifest)||manifest.length!==expected.length||
    new Set(manifest.map(x=>x.destinationId)).size!==manifest.length||
    manifest.some(x=>!expected.some(y=>same(x,y)))||typeof result.resolveReader!=='function')return fail();
   return Object.freeze({runtime:result.runtime,resolveReader:(id:string)=>{
    if(context.signal.aborted||!expected.some(x=>x.destinationId===id))return undefined;
    const reader=result.resolveReader(id);
    return reader?.destinationId===id?reader:undefined;
   }});
  }
 });
}
