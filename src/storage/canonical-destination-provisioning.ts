// Offline, credential-free preparation for disabled destination registration.
// This is not provider evidence, quota purchase, operating-mode acceptance,
// a runtime secret reader or permission to enable a destination.
import {destinationFingerprint,type DestinationMode} from './destination-manifest.ts';
import type {ByosBinding} from './byos-binding.ts';

type Budget=Readonly<{maxHeldAttempts:number;maxHeldBytes:number}>;
type Destination=Readonly<ByosBinding & {orgId:string;groupId:string;mode:DestinationMode;label:string;quotaBytes:number;budget:Budget}>;
type PlanInput=Readonly<{projectRef:string;globalBudget:Budget;destinations:readonly Destination[]}>;
const fail=():never=>{throw Error('CANONICAL_DESTINATION_PROVISIONING_DENIED');};
const uuid=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(v);
const opaque=(v:unknown):v is string=>typeof v==='string'&&/^[A-Za-z0-9._-]{1,512}$/.test(v);
const int=(v:unknown,min:number,max:number):v is number=>typeof v==='number'&&Number.isSafeInteger(v)&&v>=min&&v<=max;
const exact=(v:unknown,k:string)=>!!v&&typeof v==='object'&&!Array.isArray(v)&&Object.keys(v).sort().join(',')===k;
const quote=(v:string)=>"'"+v.replaceAll("'","''")+"'";
function budget(v:unknown):Budget{
 if(!exact(v,'maxHeldAttempts,maxHeldBytes'))return fail();
 const b=v as Budget;
 if(!int(b.maxHeldAttempts,1,1024)||!int(b.maxHeldBytes,1,10737418240))return fail();
 return Object.freeze({...b});
}
function destination(raw:unknown,g:Budget):Destination{
 if(!exact(raw,'accountId,bucketId,budget,destinationId,groupId,label,mode,orgId,prefix,quotaBytes'))return fail();
 const d=raw as Destination;
 if(!uuid(d.destinationId)||!uuid(d.orgId)||!uuid(d.groupId)||!opaque(d.accountId)||!opaque(d.bucketId)||
  typeof d.prefix!=='string'||!/^[a-z0-9-]{1,40}\/$/.test(d.prefix)||
  !['talaworks_managed','byos'].includes(d.mode)||typeof d.label!=='string'||d.label!==d.label.trim()||
  [...d.label].length<1||[...d.label].length>80||/[\u0000-\u001f\u007f]/.test(d.label)||
  !int(d.quotaBytes,1,Number.MAX_SAFE_INTEGER))return fail();
 const b=budget(d.budget);
 if(b.maxHeldAttempts>g.maxHeldAttempts||b.maxHeldBytes>g.maxHeldBytes||b.maxHeldBytes>d.quotaBytes)return fail();
 return Object.freeze({...d,budget:b});
}
export function createCanonicalDestinationProvisioningPlan(raw:unknown){
 if(!exact(raw,'destinations,globalBudget,projectRef'))return fail();
 const p=raw as PlanInput;
 if(typeof p.projectRef!=='string'||! /^[a-z0-9]{20}$/.test(p.projectRef)||!Array.isArray(p.destinations)||p.destinations.length<1||p.destinations.length>32)return fail();
 const g=budget(p.globalBudget),ds=p.destinations.map(d=>destination(d,g));
 if(new Set(ds.map(d=>d.destinationId)).size!==ds.length)return fail();
 const manifests=ds.map(d=>Object.freeze({destinationId:d.destinationId,mode:d.mode,fingerprint:destinationFingerprint(d.mode,d)}));
 // All values interpolated below are validated integers, fixed enum values,
 // UUIDs, or escaped literals. Dollar quote the DO block with a delimiter
 // that cannot appear in operator-provided text (reject rather than guess).
 if(ds.some(d=>d.label.includes('$provision$')||d.label.includes('\\')))return fail();
 const sql=[
  '-- Disabled registration only. Run as the approved project administrator.',
  '-- Use one transaction; never pass provider credentials into SQL.',
  "SET LOCAL lock_timeout='5s';",
  "SET LOCAL statement_timeout='45s';",
  ...ds.map((d,i)=>'SELECT tw_identity.register_canonical_destination_v3('+[
    quote(d.orgId),quote(d.groupId),quote(d.destinationId),quote(d.mode),quote(d.label),
    String(d.quotaBytes),quote(manifests[i].fingerprint),String(d.budget.maxHeldAttempts),String(d.budget.maxHeldBytes),
    String(g.maxHeldAttempts),String(g.maxHeldBytes)
   ].join(',')+');')
 ].join('\n');
 return Object.freeze({version:2,offlineOnly:true,projectRef:p.projectRef,
  globalBudget:g,manifest:Object.freeze(manifests),
  destinations:Object.freeze(ds.map((d,i)=>Object.freeze({destinationId:d.destinationId,orgId:d.orgId,groupId:d.groupId,mode:d.mode,label:d.label,quotaBytes:d.quotaBytes,budget:d.budget,fingerprint:manifests[i].fingerprint,enabled:false,verifiedAt:null}))),
  initialRegistrationSql:sql,
  pending:Object.freeze(['Confirm exact project and owner-approved capacity limits.','Establish private bucket, exact namespace and exclusive writer; run scoped new-namespace preflight before activation.','Never place credentials in this descriptor or generated SQL.','Register only new destination IDs in inactive storage; existing budgets must match.','Do not mark verified, enable destinations, seed retention, or enable storage using this plan.'])
 });
}
