// Inactive joined review. Not authenticated inventory, a transaction, or a permit.
import {createHash} from 'node:crypto';
import {reviewCredentialLineage} from './workflow-credential-lineage-model.ts';
import {reviewFencingJournal} from './workflow-writer-fencing-model.ts';
import {fencingReviewHead,planFencingAppend,type resolveFencingIdentity} from './workflow-writer-fencing-transaction.ts';
import {writerClosureReference} from './workflow-writer-fencing-evidence.ts';
import {describeWriterAdapterReview} from './workflow-writer-adapter-inventory.ts';
type Identity=ReturnType<typeof resolveFencingIdentity>;
type Member=Readonly<{objectId:string;identityDigest:string}>;
type ObjectJournal=Readonly<{identity:Identity;events:readonly unknown[];closures:readonly unknown[]}>;
type Input=Readonly<{namespaceDigest:string;namespaceEvents:readonly unknown[];members:readonly Member[];objects:readonly ObjectJournal[]}>;
const fail=():never=>{throw Error('JOINED_FENCING_REVIEW_INVALID');};
const hash=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{64}$/.test(v);
const id=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(v);
const sha=(v:unknown)=>createHash('sha256').update(JSON.stringify(v)).digest('hex');
function exact(raw:unknown,fields:string){
 if(!raw||typeof raw!=='object'||Array.isArray(raw))return fail();
 const expected=fields.split(','),keys=Reflect.ownKeys(raw);
 if(keys.length!==expected.length||expected.some(k=>!Object.hasOwn(raw,k))||
 keys.some(k=>typeof k!=='string'||!expected.includes(k)||!Object.getOwnPropertyDescriptor(raw,k)?.enumerable||!Object.hasOwn(Object.getOwnPropertyDescriptor(raw,k)!,'value')))return fail();
 return raw as Record<string,unknown>;
}
const normalized=(events:readonly unknown[])=>events.map(raw=>{
 const e=raw as Record<string,unknown>;return Object.fromEntries(Object.keys(e).sort().map(k=>[k,e[k]]));
});
const lifecycle=['admit','dispatch','uncertain','never-dispatched','close','conclude'];
// Both ledgers have independent sequence and epoch counters. Compare each
// linked operation's full ordered lifecycle, not just its final state.
export function reviewJoinedFencing(input:Input){
 const top=exact(input,'namespaceDigest,namespaceEvents,members,objects');
 if(!hash(top.namespaceDigest)||!Array.isArray(input.namespaceEvents)||!Array.isArray(input.members)||!Array.isArray(input.objects)||
 input.members.length>128||input.members.length!==input.objects.length)return fail();
 const ns=reviewCredentialLineage(input.namespaceDigest,input.namespaceEvents);
 const members=new Map<string,string>();
 for(const raw of input.members){
  const m=exact(raw,'objectId,identityDigest');
  if(!id(m.objectId)||!hash(m.identityDigest)||members.has(m.objectId))return fail();
  members.set(m.objectId,m.identityDigest);
 }
 const records=new Map(ns.records.map(n=>[n.recordId,n])),roots=new Map(ns.keys.map(k=>[k.keyRef,k]));
 const namespaceTraces=new Map<string,Record<string,unknown>[]>();
 for(const raw of input.namespaceEvents){
  const e=raw as Record<string,unknown>;
  if(typeof e.recordId==='string'&&lifecycle.includes(String(e.kind))){
   const list=namespaceTraces.get(e.recordId)??[];list.push(e);namespaceTraces.set(e.recordId,list);
  }
 }
 const seenObjects=new Set<string>(),seenPhysical=new Set<string>(),linked=new Set<string>();
 const heads:Array<Readonly<{objectId:string;head:ReturnType<typeof fencingReviewHead>}>>=[];
 let eventCount=0;
 for(const entry of input.objects){
  exact(entry,'identity,events,closures');
  if(!Array.isArray(entry.events)||!Array.isArray(entry.closures)||entry.closures.length>4096)return fail();
  eventCount+=entry.events.length;if(eventCount>16384)return fail();
  const i:Identity=entry.identity,objectId=i.scope.objectId,identityDigest=fencingReviewHead(i,[]).journalDigest;
  if(members.get(objectId)!==identityDigest||seenObjects.has(objectId)||seenPhysical.has(i.physicalKeyDigest))return fail();
  seenObjects.add(objectId);seenPhysical.add(i.physicalKeyDigest);
  const head=fencingReviewHead(i,entry.events),j=reviewFencingJournal(i.scope,entry.events);
  if(j.state==='fenced'||j.state==='terminal'||(j.state==='closing'&&!ns.barrierId))return fail();
  const traces=new Map<string,Record<string,unknown>[]>();
  for(const raw of entry.events){
   const e=raw as Record<string,unknown>;
   if(typeof e.operationId==='string'&&lifecycle.includes(String(e.kind))){
    const list=traces.get(e.operationId)??[];list.push(e);traces.set(e.operationId,list);
   }
  }
  const closures=new Map<string,Record<string,unknown>>();
  for(const raw of entry.closures){
   const c=exact(raw,'identityDigest,operationId,requestDigest,role,operationClass,admittedSequence,dispatchSequence,closureSequence,kind,proof');
   if(!id(c.operationId)||closures.has(c.operationId))return fail();closures.set(c.operationId,c);
  }
  for(const w of j.writers){
   const n=records.get(w.operationId),root=n&&roots.get(n.keyRef);
   if(!n||!root||linked.has(w.operationId)||(n.kind!=='part-upload'&&n.kind!=='writer')||n.objectId!==objectId||
    n.physicalDigest!==i.physicalKeyDigest||n.requestDigest!==w.requestDigest)return fail();
   const surface=root.role==='cleanup'||root.role==='multipart-cleanup'?'maintenance':
    ({applicant:'d2-applicant',output:'d2-output',workflow:'d3-workflow'} as const)[i.reservationKind];
   const classification=describeWriterAdapterReview(surface,root.role,n.operation);
   if(!classification||classification.writerClass!==w.operationClass||w.role!==surface)return fail();
   const a=traces.get(w.operationId),b=namespaceTraces.get(w.operationId);
   if(!a||!b||a.length!==b.length||a.some((e,index)=>e.kind!==(b[index].kind==='close'?'conclude':b[index].kind)))return fail();
   const last=a[a.length-1],nsLast=b[b.length-1];
   if(last.kind==='conclude'||last.kind==='never-dispatched'){
    const c=closures.get(w.operationId);
    if(!c||c.identityDigest!==identityDigest||c.requestDigest!==w.requestDigest||c.role!==w.role||c.operationClass!==w.operationClass||
     c.admittedSequence!==a[0].sequence||c.dispatchSequence!==(a.find(e=>e.kind==='dispatch')?.sequence??null)||c.closureSequence!==last.sequence||
     c.kind!==last.kind||writerClosureReference(c)!==last.evidenceDigest)return fail();
    if(last.kind==='never-dispatched'){
     const p=exact(c.proof,'admissionRevocationDigest,dispatchExclusionDigest');
     if(p.admissionRevocationDigest!==nsLast.revocationDigest||p.dispatchExclusionDigest!==nsLast.exclusionDigest)return fail();
    }else if(w.operationClass==='upload-token'){
     const p=exact(c.proof,'providerOutcomeDigest,inflightDrainDigest,tokenInventoryDigest,tokenUnusableDigest,descendantDrainDigest');
     if(p.providerOutcomeDigest!==nsLast.outcomeDigest||p.inflightDrainDigest!==nsLast.drainDigest||
      p.tokenInventoryDigest!==nsLast.inventoryDigest||p.tokenUnusableDigest!==nsLast.unusableDigest)return fail();
     // Descendant drainage is an additional independent reference, not inferred.
    }else{
     const p=exact(c.proof,'providerOutcomeDigest,inflightDrainDigest');
     if(p.providerOutcomeDigest!==nsLast.outcomeDigest||p.inflightDrainDigest!==nsLast.drainDigest)return fail();
    }
    closures.delete(w.operationId);
   }
   linked.add(w.operationId);
  }
  if(closures.size!==0)return fail();
  heads.push(Object.freeze({objectId,head}));
 }
 if(seenObjects.size!==members.size||ns.records.some(n=>(n.kind==='part-upload'||n.kind==='writer')&&!linked.has(n.recordId)))return fail();
 heads.sort((a,b)=>a.objectId.localeCompare(b.objectId,'en'));
 const joinedDigest=sha(['joined-fencing-review-v1',input.namespaceDigest,normalized(input.namespaceEvents),heads.map(x=>[x.objectId,x.head.journalDigest])]);
 return Object.freeze({status:'review-only' as const,joinedDigest,namespaceSequence:ns.sequence,namespaceEpoch:ns.epoch,barrierId:ns.barrierId,
  activeKeys:ns.activeKeys,outstandingNamespaceRecords:ns.outstanding,linkedOperations:linked.size,heads:Object.freeze(heads)});
}
// Paired proposal only for ordinary admission, dispatch and uncertainty.
// Namespace-only lifecycle, closure, fences and exact cleanup need separate
// reviewed transactions. No network call or permission is returned.
export function planJoinedWriterAppend(input:Input,expectedDigest:unknown,objectId:unknown,namespaceCommand:unknown,objectCommand:unknown){
 const before=reviewJoinedFencing(input);
 if(expectedDigest!==before.joinedDigest||!id(objectId)||!namespaceCommand||typeof namespaceCommand!=='object'||Array.isArray(namespaceCommand)||
 !objectCommand||typeof objectCommand!=='object'||Array.isArray(objectCommand))return fail();
 const n=namespaceCommand as Record<string,unknown>,o=objectCommand as Record<string,unknown>;
 if(!['admit','dispatch','uncertain'].includes(String(n.kind))||n.kind!==o.kind||n.recordId!==o.operationId||
 ['namespaceDigest','sequence','epoch'].some(k=>Object.hasOwn(n,k)))return fail();
 const entry=input.objects.find(x=>x.identity.scope.objectId===objectId);
 if(!entry)return fail();
 const namespaceEvent=Object.freeze({...n,namespaceDigest:input.namespaceDigest,sequence:before.namespaceSequence+1,epoch:before.namespaceEpoch});
 const plan=planFencingAppend(entry.identity,entry.events,fencingReviewHead(entry.identity,entry.events),o);
 const after=reviewJoinedFencing({...input,namespaceEvents:[...input.namespaceEvents,namespaceEvent],objects:input.objects.map(x=>x===entry?{...x,events:[...x.events,plan.event]}:x)});
 return Object.freeze({status:'review-only' as const,expectedDigest:before.joinedDigest,namespaceEvent,objectEvent:plan.event,nextDigest:after.joinedDigest});
}
