// Offline plan generation only. No Cloudflare SDK, network, binding call,
// database mutation, runtime seed route or credential handling.
import {initialCanonicalRequestRecord} from './canonical-request-authority.ts';

const fail=():never=>{throw Error('CANONICAL_ADMISSION_PROVISIONING_DENIED');};
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const physical=/^[0-9a-f]{64}$/;
const worker=/^[a-z0-9][a-z0-9-]{0,61}[a-z0-9]$/;
const exact=(v:unknown,keys:string)=>!!v&&typeof v==='object'&&!Array.isArray(v)&&Object.keys(v).sort().join(',')===keys;
export type AdmissionProvisioningInput=Readonly<{
 hostWorker:string;authorityId:string;objectId:string;limit:number;leaseMs:number;
 createdAt:number;acknowledgment:'NEW_UNUSED_OBJECT_NO_SERVING_OR_RESTORE';
}>;

// These are operator-reviewed instructions, not an authorization or
// attestation of actual platform state. Never run against an object that
// has served, been restored, or has ambiguous initialization history.
export function createCanonicalAdmissionProvisioningPlan(raw:unknown){
 if(!exact(raw,'acknowledgment,authorityId,createdAt,hostWorker,leaseMs,limit,objectId'))return fail();
 const p=raw as AdmissionProvisioningInput;
 if(p.acknowledgment!=='NEW_UNUSED_OBJECT_NO_SERVING_OR_RESTORE'||
  typeof p.hostWorker!=='string'||!worker.test(p.hostWorker)||p.hostWorker==='talaworks-b2-dev'||
  typeof p.authorityId!=='string'||!uuid.test(p.authorityId)||
  typeof p.objectId!=='string'||!physical.test(p.objectId)||
  !Number.isSafeInteger(p.createdAt)||p.createdAt<=0)return fail();
 // Reuse the actual authority policy validator and record serializer.
 const seed=initialCanonicalRequestRecord({authorityId:p.authorityId,limit:p.limit,leaseMs:p.leaseMs},p.createdAt);
 const quote=(v:string)=>"'"+v.replaceAll("'","''")+"'";
 const seedSql=Object.freeze([
  'CREATE TABLE admission (id INTEGER PRIMARY KEY CHECK(id=1), value TEXT NOT NULL CHECK(length(CAST(value AS BLOB)) BETWEEN 1 AND 32768)) STRICT;',
  'CREATE TRIGGER admission_no_delete BEFORE DELETE ON admission BEGIN SELECT RAISE(ABORT, \'Admission history cannot be deleted\'); END;',
  'CREATE TRIGGER admission_no_insert_after_seed BEFORE INSERT ON admission WHEN EXISTS(SELECT 1 FROM admission) BEGIN SELECT RAISE(ABORT, \'Admission already initialized\'); END;',
  'INSERT INTO admission (id,value) VALUES (1,'+quote(seed)+');'
 ]);
 const hostVars=Object.freeze({
  TALAWORKS_CANONICAL_ADMISSION_ID:p.authorityId,
  TALAWORKS_CANONICAL_ADMISSION_OBJECT_ID:p.objectId,
  TALAWORKS_CANONICAL_ADMISSION_LIMIT:String(p.limit),
  TALAWORKS_CANONICAL_ADMISSION_LEASE_MS:String(p.leaseMs)
 });
 const servingVars=Object.freeze({
  TALAWORKS_CANONICAL_ADMISSION_ID:p.authorityId,
  TALAWORKS_CANONICAL_ADMISSION_OBJECT_ID:p.objectId
 });
 // Deployment descriptor only; no direct deploy command or default ID.
 // Translate it to the deployment owner's actual Cloudflare config format.
 return Object.freeze({
  version:1,offlineOnly:true,
  target:Object.freeze({hostWorker:p.hostWorker,className:'CanonicalRequestAdmissionObject',objectId:p.objectId}),
  host:Object.freeze({
   entry:'src/workers/canonical-admission-private-entry.ts',workers_dev:false,preview_urls:false,
   routes:Object.freeze([]),exports:Object.freeze({CanonicalRequestAdmissionObject:Object.freeze({type:'durable-object',storage:'sqlite'})}),
   vars:hostVars
  }),
  seedSql,
  serving:Object.freeze({binding:Object.freeze({name:'TALAWORKS_CANONICAL_ADMISSION',class_name:'CanonicalRequestAdmissionObject',script_name:p.hostWorker}),vars:servingVars}),
  constraints:Object.freeze([
   'Do not deploy or seed until the owner authorizes an exclusive fresh namespace and selected bounds.',
   'All serving routes and cross-worker bindings must remain disabled during initialization.',
   'Run the statements in order only against the approved never-used physical object ID.',
   'Stop on any error or ambiguous acknowledgment; never rerun, replace, delete, or reset state.',
   'Do not bind the serving Worker until the full initialization and remaining activation prerequisites are established.',
   'Do not restore or substitute an empty authority for any previously used authority.'
  ])
 });
}
