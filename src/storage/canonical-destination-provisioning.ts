// Offline, credential-free preparation for an empty, inactive storage ledger.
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
 const insert=ds.map((d,i)=>{
  const table=d.mode==='byos'?'byos_destination_bindings':'managed_destination_bindings';
  return [
   "INSERT INTO tw_identity.attachment_destinations(id,org_id,group_id,mode,label,quota_bytes,enabled,verified_at) VALUES("+[quote(d.destinationId),quote(d.orgId),quote(d.groupId),quote(d.mode),quote(d.label),String(d.quotaBytes),'false','NULL'].join(',')+");",
   "INSERT INTO tw_identity."+table+"(destination_id,provider,fingerprint) VALUES("+[quote(d.destinationId),"'b2_native_v4'",quote(manifests[i].fingerprint)].join(',')+");",
   "INSERT INTO tw_identity.storage_destination_budget_v2(destination_id,max_held_attempts,max_held_bytes) VALUES("+[quote(d.destinationId),String(d.budget.maxHeldAttempts),String(d.budget.maxHeldBytes)].join(',')+");"
  ].join('\n ');
 }).join('\n ');
 const scope=ds.map(d=>'('+quote(d.orgId)+'::uuid,'+quote(d.groupId)+'::uuid)').join(',');
 const sql=[
  '-- Initial disabled registration only. Execute through the approved project administrator.',
  '-- Project reference is an operator routing requirement, not a SQL proof of project identity.',
  'SET LOCAL lock_timeout=\'5s\';',
  'SET LOCAL statement_timeout=\'30s\';',
  'DO $provision$',
  'BEGIN',
  " IF current_database()<>'postgres' OR current_user<>'postgres' OR session_user<>'postgres' THEN RAISE EXCEPTION 'Unexpected installer';END IF;",
  ' LOCK TABLE tw_identity.groups IN SHARE MODE;',
  ' LOCK TABLE tw_attachment_http_private.registry,tw_identity.data_intake_gate,tw_identity.attachment_destinations,tw_identity.managed_destination_bindings,tw_identity.byos_destination_bindings,tw_identity.storage_attempt_budget_v2,tw_identity.storage_destination_budget_v2,tw_identity.storage_retained_capacity_v2,tw_identity.attachment_reservations,tw_identity.approval_output_reservations,tw_identity.attachment_transfer_attempts,tw_identity.multipart_upload_sessions,tw_identity.storage_attempts_v2,tw_identity.storage_dispatch_v2,tw_identity.storage_object_identity_v2,tw_identity.storage_recovery_jobs_v2 IN ACCESS EXCLUSIVE MODE;',
  " IF EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key ~ 'enabled$' AND j.value='true'::jsonb)",
  " OR EXISTS(SELECT 1 FROM pg_roles r WHERE r.rolname IN ('tw_attachment_http_transfer','tw_attachment_http_cleanup') AND pg_has_role('authenticator',r.oid,'MEMBER'))",
  " OR EXISTS(SELECT 1 FROM pg_roles r WHERE r.rolname IN ('tw_attachment_api_login','tw_attachment_cleanup_login') AND r.rolcanlogin)",
  ...['tw_attachment_http_private.registry',...['attachment_destinations','managed_destination_bindings','byos_destination_bindings','storage_attempt_budget_v2','storage_destination_budget_v2','storage_retained_capacity_v2','attachment_reservations','approval_output_reservations','attachment_transfer_attempts','multipart_upload_sessions','storage_attempts_v2','storage_dispatch_v2','storage_object_identity_v2','storage_recovery_jobs_v2'].map(t=>'tw_identity.'+t)].map(t=>' OR EXISTS(SELECT 1 FROM '+t+')'),
  " THEN RAISE EXCEPTION 'Initial registration requires inactive empty storage';END IF;",
  " IF EXISTS(SELECT 1 FROM (VALUES "+scope+") v(org_id,group_id) WHERE NOT EXISTS(SELECT 1 FROM tw_identity.groups x WHERE x.org_id=v.org_id AND x.id=v.group_id)) THEN RAISE EXCEPTION 'Destination group scope missing';END IF;",
  ' INSERT INTO tw_identity.storage_attempt_budget_v2(singleton,max_held_attempts,max_held_bytes) VALUES(true,'+g.maxHeldAttempts+','+g.maxHeldBytes+');',
  ' '+insert,
  " IF EXISTS(SELECT 1 FROM tw_identity.attachment_destinations WHERE enabled OR verified_at IS NOT NULL) OR EXISTS(SELECT 1 FROM tw_identity.storage_retained_capacity_v2) THEN RAISE EXCEPTION 'Activation denied';END IF;",
  'END $provision$;'
 ].join('\n');
 return Object.freeze({version:1,offlineOnly:true,projectRef:p.projectRef,
  globalBudget:g,manifest:Object.freeze(manifests),
  destinations:Object.freeze(ds.map((d,i)=>Object.freeze({destinationId:d.destinationId,orgId:d.orgId,groupId:d.groupId,mode:d.mode,label:d.label,quotaBytes:d.quotaBytes,budget:d.budget,fingerprint:manifests[i].fingerprint,enabled:false,verifiedAt:null}))),
  initialRegistrationSql:sql,
  pending:Object.freeze(['Confirm exact project and owner-approved capacity limits.','Independently establish private bucket, exact namespace, exclusive writer credentials and historical inventory before binding.','Never place credentials in this descriptor or generated SQL.','Only execute initial registration once, against the empty inactive ledger.','Do not mark verified, enable destinations, seed retention, or enable storage using this plan.'])
 });
}
