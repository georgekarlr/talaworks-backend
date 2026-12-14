// Inactive reference coverage. Not an allocator, issuer or authorization port.
import {createHash} from 'node:crypto';
import {snapshotChronologyData,reviewCommitChronology,chronologyCommitDigest} from './workflow-commit-chronology-review.ts';
import {reviewCredentialLineage} from './workflow-credential-lineage-model.ts';
import {reviewCrossLaneInventory} from './workflow-cross-lane-inventory-review.ts';
import {reviewGlobalIdentityRegistry} from './workflow-global-identity-review.ts';
const fail=():never=>{throw Error('REGISTRY_COVERAGE_INVALID');};
const id=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(v);
const hash=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{64}$/.test(v);
const sha=(v:unknown)=>createHash('sha256').update(JSON.stringify(v)).digest('hex');
type Ref=Readonly<Record<string,unknown>>;
function record(v:unknown):Ref{if(!v||typeof v!=='object'||Array.isArray(v))return fail();return v as Ref;}
function exact(v:unknown,fields:string){const r=record(v),keys=fields.split(',');if(Object.keys(r).length!==keys.length||keys.some(k=>!Object.hasOwn(r,k)))return fail();return r;}
function array(v:unknown,max:number):readonly unknown[]{if(!Array.isArray(v)||v.length>max)return fail();return v;}
type Allocation=Readonly<{id:string;kind:string;namespaceDigest:string;ownerId:string|null;bindingDigest:string}>;
// Digest construction is deterministic reference derivation, not a write API.
// Full joined lane replay is still mandatory before using a derived manifest.
export function deriveNamespaceRegistryCoverage(raw:unknown){
 const s=exact(snapshotChronologyData(raw),'namespaceId,chronology,physicalObjects,pairedAttempts,namespaceAttempts,inventoryCheckpoint');
 const j=record(s.chronology),ns=j.namespaceDigest;
 if(!id(s.namespaceId)||!hash(ns)||typeof j.membershipRevision!=='number')return fail();
 const chronology=reviewCommitChronology(j),commits=array(j.commits,512);
 const lineage=reviewCredentialLineage(ns,array(j.namespaceEvents,4096));
 const inventory=reviewCrossLaneInventory({namespaceDigest:ns,membershipRevision:j.membershipRevision,chronologyHead:chronology.headDigest,commits,pairedAttempts:s.pairedAttempts,namespaceAttempts:s.namespaceAttempts,checkpoint:s.inventoryCheckpoint});
 const expected=new Map<string,Allocation>();
 function add(key:unknown,kind:string,owner:unknown,digest:unknown){
  if(!id(key)||(owner!==null&&!id(owner))||!hash(digest)||expected.has(key))return fail();
  expected.set(key,Object.freeze({id:key,kind,namespaceDigest:ns as string,ownerId:owner,bindingDigest:digest}));
 }
 add(s.namespaceId,'namespace',null,ns);
 const objects=new Map<string,string>();
 for(const rawObject of array(s.physicalObjects,128)){
  const o=exact(rawObject,'objectId,physicalDigest');if(!id(o.objectId)||!hash(o.physicalDigest)||objects.has(o.objectId))return fail();objects.set(o.objectId,o.physicalDigest);add(o.objectId,'object',null,o.physicalDigest);
 }
 const members=array(j.members,128).map(v=>{const m=exact(v,'objectId,identityDigest');if(!id(m.objectId)||!hash(m.identityDigest)||!objects.has(m.objectId))return fail();return [m.objectId,m.identityDigest,objects.get(m.objectId)] as const;});
 if(members.length!==objects.size)return fail();members.sort((a,b)=>a[0]<b[0]?-1:a[0]>b[0]?1:0);
 const requiredAttempts=new Set<string>();
 for(const rawCommit of commits){
  const c=record(rawCommit),n=c.namespaceEvent===null?null:record(c.namespaceEvent),o=c.objectEvent===null?null:record(c.objectEvent);
  if(n?.kind==='register-key')add(n.keyRef,'credential-root',null,sha(['credential-root-reference-v1',n]));
  if(n?.kind==='begin-barrier')add(n.barrierId,'barrier',null,sha(['barrier-reference-v1',n]));
  if(n?.kind==='admit'){
   const node=lineage.records.find(v=>v.recordId===n.recordId);if(!node)return fail();
   if(node.objectId!==null&&objects.get(node.objectId)!==node.physicalDigest)return fail();
   const kind=node.kind==='account'?'account-token':node.kind==='bucket-upload'?'bucket-token':node.kind==='part-upload'?'part-token':'writer-operation';
   add(node.recordId,kind,node.parentId,sha(['lineage-admit-reference-v1',n]));
  }
  if(o?.kind==='begin-fence')add(o.fenceId,'fence',c.objectId,sha(['object-fence-reference-v1',c.objectId,o]));
  if(n&&['admit','dispatch','uncertain'].includes(String(n.kind))){if(!id(c.commitId))return fail();requiredAttempts.add(c.commitId);}
  else add(c.commitId,'journal-commit',null,chronologyCommitDigest(c));
 }
 for(const a of inventory.allocations){
  if(a.kind==='attempt-commit')requiredAttempts.delete(a.id);
  add(a.id,a.kind,a.ownerId,a.bindingDigest);
 }
 if(requiredAttempts.size)return fail();
 // Uncommitted attempts without an admitted operation are deliberately not
 // representable here; reserved-but-unused operations need a separate model.
 for(const a of expected.values())if(a.ownerId!==null&&!expected.has(a.ownerId))return fail();
 return Object.freeze({status:'coverage-references-only' as const,execution:'disabled' as const,allocations:Object.freeze([...expected.values()]),
  manifest:Object.freeze({namespaceDigest:ns,membershipRevision:j.membershipRevision,membershipDigest:sha(['fixed-membership-reference-v1',ns,j.membershipRevision,members]),commitCount:chronology.commitCount,chronologyHead:chronology.headDigest,pairedCount:inventory.checkpoint.pairedCount,namespaceCount:inventory.checkpoint.namespaceCount,inventoryDigest:inventory.checkpoint.digest})});
}
// Exact coverage, not mere inclusion: no unexplained historical allocations.
export function reviewRegistryCoverage(streamId:unknown,rawRegistry:unknown,rawSnapshots:unknown){
 const registry=reviewGlobalIdentityRegistry(streamId,rawRegistry),snapshots=array(snapshotChronologyData(rawSnapshots),128);
 const expected=new Map<string,Allocation>(),namespaces=new Set<string>();
 const manifests=snapshots.map(v=>{
  const d=deriveNamespaceRegistryCoverage(v);if(namespaces.has(d.manifest.namespaceDigest))return fail();namespaces.add(d.manifest.namespaceDigest);
  for(const a of d.allocations){if(expected.has(a.id))return fail();expected.set(a.id,a);}return d.manifest;
 });
 if(expected.size!==registry.count||registry.namespaces.length!==namespaces.size)return fail();
 for(const c of registry.claims){const a=expected.get(c.id);if(!a||a.kind!==c.kind||a.namespaceDigest!==c.namespaceDigest||a.ownerId!==c.ownerId||a.bindingDigest!==c.bindingDigest)return fail();}
 manifests.sort((a,b)=>a.namespaceDigest<b.namespaceDigest?-1:a.namespaceDigest>b.namespaceDigest?1:0);
 return Object.freeze({status:'registry-coverage-references-only' as const,execution:'disabled' as const,registryHead:registry.headDigest,registryCount:registry.count,manifests:Object.freeze(manifests)});
}
