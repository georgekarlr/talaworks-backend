// Unregistered candidate binding reader. An explicit physical object ID
// and logical authority ID are mandatory. No dynamic object selection,
// fallback to an empty object, public endpoint or automatic provisioning.
import type {CanonicalRequestAdmissionBinding} from './canonical-request-admission.ts';
type ObjectId={toString:()=>string};
type Namespace={idFromString:(id:string)=>ObjectId;get:(id:ObjectId)=>{fetch:(r:Request)=>Promise<Response>}};
const fail=():never=>{throw Error('CANONICAL_ADMISSION_BINDING_UNAVAILABLE');};
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
export function readCanonicalRequestAdmissionBinding(env:Readonly<Record<string,unknown>>):CanonicalRequestAdmissionBinding{
 const authorityId=env.TALAWORKS_CANONICAL_ADMISSION_ID,physical=env.TALAWORKS_CANONICAL_ADMISSION_OBJECT_ID;
 const ns=env.TALAWORKS_CANONICAL_ADMISSION as Namespace|undefined;
 if(typeof authorityId!=='string'||!uuid.test(authorityId)||typeof physical!=='string'||! /^[0-9a-f]{64}$/.test(physical)||
 !ns||typeof ns.idFromString!=='function'||typeof ns.get!=='function')return fail();
 const id=ns.idFromString(physical);
 if(!id||id.toString()!==physical)return fail();
 const get=ns.get.bind(ns);
 return Object.freeze({authorityId,async fetch(request:Request){
  const url=new URL(request.url);
  if(url.origin!=='https://canonical-request-admission.internal'||url.pathname!=='/transition'||url.search||
   request.method!=='POST'||request.redirect!=='manual'||request.signal.aborted)return fail();
  // Fresh stub for each exact transition; no retry on unknown response.
  const stub=get(id);if(typeof stub?.fetch!=='function')return fail();
  return stub.fetch(request);
 }});
}
