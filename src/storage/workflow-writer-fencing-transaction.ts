// Review-only contract. No database, provider, signing or authorization port.
import {createHash} from 'node:crypto';
import {destinationFingerprint} from './destination-manifest.ts';
import {fencingScopeKey,reviewFencingJournal,type PhysicalScope} from './workflow-writer-fencing-model.ts';
const fail=():never=>{throw Error('WRITER_FENCE_TRANSACTION_INVALID');};
const id=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(v);
const hash=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{64}$/.test(v);
const opaque=(v:unknown):v is string=>typeof v==='string'&&/^[A-Za-z0-9._-]{1,512}$/.test(v);
const sha=(v:unknown)=>createHash('sha256').update(JSON.stringify(v)).digest('hex');
function exact(raw:unknown,keys:string){
 if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.keys(raw).sort().join(',')!==keys.split(',').sort().join(','))return fail();
 return raw as Record<string,unknown>;
}
// These inputs must eventually come from authenticated, locked registry,
// destination and credential-independent binding records, never a client.
export function resolveFencingIdentity(expected:PhysicalScope,registry:unknown,destination:unknown,binding:unknown){
 const scopeKey=fencingScopeKey(expected);
 const r=exact(registry,'objectId,reservationKind,reservationId,destinationId,slotId');
 const d=exact(destination,'organizationId,groupId,destinationId,mode,fingerprint');
 const b=exact(binding,'destinationId,accountId,bucketId,prefix');
 if(r.objectId!==expected.objectId||r.destinationId!==expected.destinationId||!id(r.reservationId)||!id(r.slotId)||
 (r.reservationKind!=='applicant'&&r.reservationKind!=='output'&&r.reservationKind!=='workflow')||
 d.organizationId!==expected.organizationId||!id(d.groupId)||d.destinationId!==expected.destinationId||d.mode!==expected.mode||d.fingerprint!==expected.fingerprint||
 b.destinationId!==expected.destinationId||!opaque(b.accountId)||!opaque(b.bucketId)||typeof b.prefix!=='string'||!/^[a-z0-9-]{1,40}\/$/.test(b.prefix))return fail();
 const config={destinationId:expected.destinationId,accountId:b.accountId,bucketId:b.bucketId,prefix:b.prefix};
 if(destinationFingerprint(expected.mode,config)!==expected.fingerprint)return fail();
 // The physical namespace digest excludes tenant, mode, role and credential
 // identity; the actual provider key includes the registered destination ID.
 const physicalKeyDigest=sha(['b2-native-v4-object',b.accountId,b.bucketId,b.prefix+expected.destinationId+'/'+expected.objectId]);
 return Object.freeze({scope:Object.freeze({...expected}),scopeKey,physicalKeyDigest,groupId:d.groupId,reservationKind:r.reservationKind,reservationId:r.reservationId,slotId:r.slotId});
}
type Identity=ReturnType<typeof resolveFencingIdentity>;
const claimKeys='objectId,organizationId,destinationId,mode,fingerprint,physicalKeyDigest,groupId,reservationKind,reservationId,slotId';
// Both lookups are required inside the same future transaction. Null means
// proven absent in that transaction, not a failed or skipped lookup.
export function checkFencingIdentityClaims(i:Identity,byObject:unknown,byPhysicalKey:unknown){
 if(byObject===null&&byPhysicalKey===null)return 'new' as const;
 const expected={...i.scope,physicalKeyDigest:i.physicalKeyDigest,groupId:i.groupId,reservationKind:i.reservationKind,reservationId:i.reservationId,slotId:i.slotId};
 for(const raw of [byObject,byPhysicalKey]){
  const c=exact(raw,claimKeys);
  if(Object.entries(expected).some(([k,v])=>c[k]!==v))return fail();
 }
 return 'existing' as const;
}
function checkFamily(i:Identity,event:Record<string,unknown>){
 if(event.kind==='admit'){
  const role={applicant:'d2-applicant',output:'d2-output',workflow:'d3-workflow'}[i.reservationKind];
  if(event.role!==role&&event.role!=='maintenance')return fail();
 }
 if(['begin-fence','confirm-fenced','record-spend','record-terminal'].includes(String(event.kind))&&i.reservationKind!=='workflow')return fail();
}
export function fencingReviewHead(i:Identity,events:readonly unknown[]){
 if(i.scopeKey!==fencingScopeKey(i.scope)||!hash(i.physicalKeyDigest))return fail();
 const review=reviewFencingJournal(i.scope,events);
 const normalized=events.map(raw=>{
  const e=raw as Record<string,unknown>;checkFamily(i,e);
  return Object.fromEntries(Object.keys(e).sort().map(k=>[k,e[k]]));
 });
 return Object.freeze({scopeKey:i.scopeKey,physicalKeyDigest:i.physicalKeyDigest,sequence:review.sequence,epoch:review.epoch,journalDigest:sha(['fencing-journal-v1',i.scopeKey,i.physicalKeyDigest,i.groupId,i.reservationKind,i.reservationId,i.slotId,normalized])});
}
// A deterministic proposed append, NOT a transaction or permission to dispatch.
// The future DB transaction must lock scope, load complete history, compare
// the head, validate evidence and authorization, and atomically insert rows.
export function planFencingAppend(i:Identity,events:readonly unknown[],expectedHead:unknown,command:unknown){
 const head=fencingReviewHead(i,events),p=exact(expectedHead,'scopeKey,physicalKeyDigest,sequence,epoch,journalDigest');
 if(Object.entries(head).some(([k,v])=>p[k]!==v))return fail();
 if(!command||typeof command!=='object'||Array.isArray(command))return fail();
 const c=command as Record<string,unknown>;
 if(['scopeKey','sequence','epoch'].some(k=>Object.hasOwn(c,k)))return fail();
 const event=Object.freeze({...c,scopeKey:i.scopeKey,sequence:head.sequence+1,epoch:head.epoch});
 const next=fencingReviewHead(i,[...events,event]);
 return Object.freeze({expectedHead:head,event,nextHead:next});
}
