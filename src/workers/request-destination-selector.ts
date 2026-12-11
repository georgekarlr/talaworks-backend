// Unregistered route-to-scope adapter. Only nonsecret destination descriptors
// are accepted or returned. A future trusted runtime owns actual provider config.
import {storageRoute,hostedStorageAdmission} from './storage-routes.ts';
import type {RuntimeDestination} from '../storage/destination-manifest.ts';
import type {StorageScopePayload} from '../storage/user-storage-rpc.ts';
import {storageId} from '../storage/user-storage-repository-scope.ts';
const fail=():never=>{throw Error('REQUEST_DESTINATION_UNAVAILABLE');};
const uuid='[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}';
const sub=new RegExp('^/api/v1/data-submissions/('+uuid+')/');
const form=new RegExp('^/api/v1/file-intake/('+uuid+')/('+uuid+')/(?:form|drafts)$');
const control=new RegExp('^/api/v1/organizations/('+uuid+')/group-directory/('+uuid+')/file-intake-control$');
function descriptor(value:unknown):Readonly<RuntimeDestination>{
 if(!value||typeof value!=='object'||Array.isArray(value)||Object.keys(value).sort().join(',')!=='destinationId,fingerprint,mode')return fail();
 const row=value as Record<string,unknown>;
 if(!storageId(row.destinationId)||(row.mode!=='talaworks_managed'&&row.mode!=='byos')||
 typeof row.fingerprint!=='string'||!/^[a-f0-9]{64}$/.test(row.fingerprint))return fail();
 return Object.freeze({destinationId:row.destinationId,mode:row.mode,fingerprint:row.fingerprint});
}
export function createRequestDestinationSelector(catalog:readonly RuntimeDestination[],apiOrigin:string){
 if(!Array.isArray(catalog)||catalog.length<1||catalog.length>1024||
 typeof apiOrigin!=='string'||new URL(apiOrigin).origin!==apiOrigin||!apiOrigin.startsWith('https://'))return fail();
 const index=new Map<string,Readonly<RuntimeDestination>>();
 for(const raw of catalog){const row=descriptor(raw);if(index.has(row.destinationId))return fail();index.set(row.destinationId,row);}
 return async(request:Request,resolve:(payload:StorageScopePayload)=>Promise<unknown>,signal:AbortSignal)=>{
  const u=new URL(request.url),route=storageRoute(u.pathname);
  if(u.origin!==apiOrigin||u.username||u.password||u.hash||!route||
   !hostedStorageAdmission(u.pathname,request.method)||signal.aborted||typeof resolve!=='function')return fail();
  if(route.query==='none'&&u.search)return fail();
  const s=sub.exec(u.pathname),f=form.exec(u.pathname),c=control.exec(u.pathname);
  const payload:StorageScopePayload|null=s?{p_kind:'submission',p_org:null,p_group:null,p_submission:s[1]}:
    f?{p_kind:'applicant_group',p_org:f[1],p_group:f[2],p_submission:null}:
    c?{p_kind:'staff_group',p_org:c[1],p_group:c[2],p_submission:null}:null;
  if(!payload)return fail();
  const result=await resolve(Object.freeze(payload));
  if(signal.aborted||!Array.isArray(result)||result.length<1||result.length>32)return fail();
  const seen=new Set<string>();
  const selected=result.map(raw=>{
   const row=descriptor(raw),known=index.get(row.destinationId);
   if(!known||seen.has(row.destinationId)||known.mode!==row.mode||known.fingerprint!==row.fingerprint)return fail();
   seen.add(row.destinationId);return known;
  });
  return Object.freeze(selected);
 };
}
