// Inactive normalized reference review, NOT authority or a transport adapter.
// The composition must validate chronology, admission and handoff replay first.
const fail=():never=>{throw Error('TRANSACTION_BINDING_INVALID');};
const id=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(v);
const hash=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{64}$/.test(v);
type Ref=Readonly<Record<string,unknown>>;
type Commit=Readonly<{commitId:string;ordinal:number;objectId:string|null;namespaceEvent:Ref|null;objectEvent:Ref|null}>;
type Handoff=Readonly<{handoffId:string;status:string;outcomeDigest:string|null;outcomeAt:number|null;positions:readonly Readonly<{kind:string;afterCommitOrdinal:number}>[]}>;
type Attempt=Readonly<{request:Ref;status:string;recordId:string|null;conflict:boolean;handoff:Handoff|null}>;
type Input=Readonly<{namespaceDigest:string;membershipRevision:number;members:readonly Readonly<{objectId:string;identityDigest:string}>[];commits:readonly Commit[];attempts:readonly Attempt[]}>;
const pairedKinds=new Set(['admit','dispatch','uncertain']);
// Fixture convention: a committed attempt's ID and receipt record ID both
// equal its paired commit UUID. No inference of rollback from missing rows.
export function reviewTransactionBindingCore(input:Input){
 if(!hash(input.namespaceDigest)||!Number.isSafeInteger(input.membershipRevision)||input.membershipRevision<1||input.members.length>128||input.commits.length>8192||input.attempts.length>512)return fail();
 const members=new Map<string,string>(),allCommits=new Set<string>(),required=new Map<string,Commit>();
 for(const m of input.members){if(!id(m.objectId)||!hash(m.identityDigest)||members.has(m.objectId))return fail();members.set(m.objectId,m.identityDigest);}
 const roots=new Map<string,string>(),retired=new Map<string,number>(),dispatches=new Map<string,Commit>();
 const parents=new Map<string,string>(),terminalAt=new Map<string,number>(),seenDispatches=new Set<string>();
 const stopped=new Map<string,number>(),outcomes=new Map<string,Array<{ordinal:number;digest:unknown}>>();
 let barrier=Infinity,namespaceDispatches=0;
 for(let i=0;i<input.commits.length;i++){
  const c=input.commits[i],n=c.namespaceEvent,o=c.objectEvent;
  if(!id(c.commitId)||allCommits.has(c.commitId)||c.ordinal!==i+1)return fail();allCommits.add(c.commitId);
  if(!n)continue;
  if(n.kind==='register-key'){if(!id(n.keyRef)||roots.has(n.keyRef))return fail();roots.set(n.keyRef,n.keyRef);}
  if(n.kind==='retire-key'){if(!id(n.keyRef)||roots.get(n.keyRef)!==n.keyRef||retired.has(n.keyRef))return fail();retired.set(n.keyRef,c.ordinal);}
  if(n.kind==='begin-barrier')barrier=c.ordinal;
  if(n.kind==='admit'){
   if(!id(n.recordId)||!id(n.parentId)||roots.has(n.recordId))return fail();const root=roots.get(n.parentId);if(!root)return fail();roots.set(n.recordId,root);parents.set(n.recordId,n.parentId);
  }
  if(n.kind==='dispatch'){
   if(!id(n.recordId)||!roots.has(n.recordId)||seenDispatches.has(n.recordId))return fail();seenDispatches.add(n.recordId);
   if(o)dispatches.set(n.recordId,c);else namespaceDispatches++;
  }
  if(n.kind==='uncertain'||n.kind==='close'){
   if(!id(n.recordId))return fail();if(!stopped.has(n.recordId))stopped.set(n.recordId,c.ordinal);
  }
  if(n.kind==='close'||n.kind==='never-dispatched'){if(!id(n.recordId)||terminalAt.has(n.recordId))return fail();terminalAt.set(n.recordId,c.ordinal);}
  // Paired closure and later part-token issuance both bind to the dispatched
  // operation. Namespace-only credential sends need a separate contract.
  if((n.kind==='issued'||n.kind==='close')&&id(n.recordId)&&dispatches.has(n.recordId)){
   const list=outcomes.get(n.recordId)??[];list.push({ordinal:c.ordinal,digest:n.outcomeDigest});outcomes.set(n.recordId,list);
  }
  if(o&&typeof n.kind==='string'&&pairedKinds.has(n.kind))required.set(c.commitId,c);
 }
 const attemptIds=new Set<string>(),receiptIds=new Set<string>(),handoffIds=new Set<string>(),bound=new Set<string>();
 let committed=0,rejected=0,unknown=0,conflicted=0,heldDispatches=0,linkedOutcomes=0;
 for(const a of input.attempts){
  const r=a.request,attempt=r.attemptId,operation=r.operationId,object=r.objectId;
  if(!id(attempt)||attemptIds.has(attempt)||!id(operation)||!id(object)||!members.has(object)||members.get(object)!==r.identityDigest||
   r.namespaceDigest!==input.namespaceDigest||r.membershipRevision!==input.membershipRevision||!hash(r.requestDigest)||typeof r.transition!=='string'||!pairedKinds.has(r.transition))return fail();
  attemptIds.add(attempt);
  if(a.status==='unknown'||a.status==='rejected-reference'){
   if(allCommits.has(attempt)||a.handoff!==null)return fail();
   if(a.status==='unknown'){if(a.recordId!==null)return fail();unknown++;if(a.conflict)conflicted++;}
   else{if(a.conflict||!id(a.recordId)||allCommits.has(a.recordId)||receiptIds.has(a.recordId))return fail();receiptIds.add(a.recordId);rejected++;}
   continue;
  }
  if(a.status!=='committed-reference'||a.conflict||a.recordId!==attempt||receiptIds.has(attempt))return fail();
  const c=required.get(attempt),n=c?.namespaceEvent,o=c?.objectEvent;
  if(!c||!n||!o||c.objectId!==object||n.recordId!==operation||o.operationId!==operation||n.kind!==r.transition||o.kind!==r.transition||
   n.requestDigest!==r.requestDigest||o.requestDigest!==r.requestDigest||n.sequence!==r.namespaceSequence||n.epoch!==r.namespaceEpoch||o.sequence!==r.objectSequence||o.epoch!==r.objectEpoch)return fail();
  bound.add(attempt);receiptIds.add(attempt);committed++;
  if(r.transition!=='dispatch'){if(a.handoff!==null)return fail();continue;}
  const h=a.handoff,refs=outcomes.get(operation)??[];
  if(!h){if(refs.length)return fail();heldDispatches++;continue;}
  if(!id(h.handoffId)||handoffIds.has(h.handoffId)||h.positions.length>128)return fail();handoffIds.add(h.handoffId);
  const root=roots.get(operation);if(!root)return fail();
  let stop=Math.min(barrier,retired.get(root)??Infinity,stopped.get(operation)??Infinity);
  // Ancestor terminal events, not historical uncertainty, stop new sends.
  let parent=parents.get(operation);const visited=new Set<string>();
  while(parent!==undefined&&parent!==root){
   if(visited.has(parent))return fail();visited.add(parent);
   stop=Math.min(stop,terminalAt.get(parent)??Infinity);parent=parents.get(parent);
  }
  if(parent!==root)return fail();
  let last=c.ordinal;
  for(const pos of h.positions){
   if(!Number.isSafeInteger(pos.afterCommitOrdinal)||pos.afterCommitOrdinal<last||pos.afterCommitOrdinal>input.commits.length)return fail();
   if((pos.kind==='claim'||pos.kind==='send-boundary')&&pos.afterCommitOrdinal>=stop)return fail();last=pos.afterCommitOrdinal;
  }
  if(h.status==='outcome-reference'){
   if(!hash(h.outcomeDigest)||h.outcomeAt===null||!Number.isSafeInteger(h.outcomeAt)||h.outcomeAt<c.ordinal||!h.positions.some(p=>p.afterCommitOrdinal===h.outcomeAt&&(p.kind==='response'||p.kind==='reconciliation')))return fail();
   for(const ref of refs){if(ref.digest!==h.outcomeDigest||h.outcomeAt>=ref.ordinal)return fail();linkedOutcomes++;}
  }else{
   if(refs.length||h.outcomeDigest!==null||h.outcomeAt!==null)return fail();heldDispatches++;
  }
 }
 if(bound.size!==required.size)return fail();
 return Object.freeze({status:'binding-references-only' as const,execution:'disabled' as const,committed,rejected,unknown,conflicted,heldDispatches,linkedOutcomes,namespaceDispatches});
}
