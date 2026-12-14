// Pure review model only. No authority, signing, persistence, provider or quota port.
// Every evidence digest is an unverified reference to a future trusted record.
const deny=():never=>{throw Error('WRITER_FENCE_MODEL_INVALID');};
const id=(v:unknown):v is string=>typeof v==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(v);
const digest=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{64}$/.test(v);
function record(v:unknown):Record<string,unknown>{if(!v||typeof v!=='object'||Array.isArray(v))return deny();return v as Record<string,unknown>;}
function keys(v:Record<string,unknown>,expected:string){if(Object.keys(v).sort().join(',')!==expected.split(',').sort().join(','))deny();}
export type PhysicalScope=Readonly<{organizationId:string;objectId:string;destinationId:string;mode:'byos'|'talaworks_managed';fingerprint:string}>;
export function fencingScopeKey(raw:unknown):string{
 const s=record(raw);keys(s,'organizationId,objectId,destinationId,mode,fingerprint');
 if(!id(s.organizationId)||!id(s.objectId)||!id(s.destinationId)||!digest(s.fingerprint)||!(s.mode==='byos'||s.mode==='talaworks_managed'))return deny();
 // Canonical registry resolution and physical alias exclusion are external.
 return JSON.stringify(['writer-scope-v1',s.organizationId,s.objectId,s.destinationId,s.mode,s.fingerprint]);
}
const roles=['d2-applicant','d2-output','d3-workflow','maintenance'] as const;
const classes=['upload-token','single-upload','multipart-start','multipart-part','multipart-finish','multipart-cancel','delete-version'] as const;
type Writer=Readonly<{operationId:string;requestDigest:string;epoch:number;role:typeof roles[number];operationClass:typeof classes[number];state:'admitted'|'dispatched'|'uncertain'|'concluded'|'never-dispatched';evidenceDigest?:string}>;
type Fence=Readonly<{fenceId:string;jobId:string;actorId:string;sessionId:string;coverageDigest?:string}>;
type Spend=Readonly<{operationId:string;intentDigest:string}>;
export type FencingReview=Readonly<{scopeKey:string;epoch:number;sequence:number;state:'open'|'closing'|'fenced'|'terminal';writers:readonly Writer[];outstanding:number;fence:Fence|null;spend:Spend|null;terminalDigest:string|null}>;
const fields={admit:'operationId,requestDigest,role,operationClass',dispatch:'operationId,requestDigest',uncertain:'operationId,requestDigest',conclude:'operationId,requestDigest,evidenceDigest','never-dispatched':'operationId,requestDigest,evidenceDigest','begin-fence':'fenceId,jobId,actorId,sessionId','confirm-fenced':'fenceId,jobId,actorId,sessionId,coverageDigest','record-spend':'fenceId,jobId,actorId,sessionId,operationId,intentDigest','record-terminal':'fenceId,jobId,actorId,sessionId,operationId,intentDigest,terminalDigest'} as const;
const closed=(w:Writer)=>w.state==='concluded'||w.state==='never-dispatched';
// Replay the complete ordered journal, rather than trusting a supplied snapshot.
// Bound the review model only; persistence/compaction needs separate design.
export function reviewFencingJournal(scope:unknown,events:readonly unknown[]):FencingReview{
 const scopeKey=fencingScopeKey(scope);
 if(!Array.isArray(events)||events.length>4096)return deny();
 const writers=new Map<string,Writer>();let epoch=1,sequence=0,state:FencingReview['state']='open',fence:Fence|null=null,spend:Spend|null=null,terminalDigest:string|null=null;
 function matchFence(e:Record<string,unknown>){if(!fence||e.fenceId!==fence.fenceId||e.jobId!==fence.jobId||e.actorId!==fence.actorId||e.sessionId!==fence.sessionId)return deny();return fence;}
 for(const raw of events){
  const e=record(raw),kind=e.kind;
  if(typeof kind!=='string'||!Object.hasOwn(fields,kind))return deny();
  keys(e,'scopeKey,sequence,epoch,kind,'+fields[kind as keyof typeof fields]);
  if(e.scopeKey!==scopeKey||e.sequence!==++sequence||e.epoch!==epoch||state==='terminal')return deny();
  if(kind==='admit'){
   if(state!=='open'||!id(e.operationId)||writers.has(e.operationId)||!digest(e.requestDigest)||!roles.includes(e.role as Writer['role'])||!classes.includes(e.operationClass as Writer['operationClass']))return deny();
   writers.set(e.operationId,Object.freeze({operationId:e.operationId,requestDigest:e.requestDigest,epoch,role:e.role as Writer['role'],operationClass:e.operationClass as Writer['operationClass'],state:'admitted'}));
  }else if(kind==='dispatch'||kind==='uncertain'||kind==='conclude'||kind==='never-dispatched'){
   if(!id(e.operationId))return deny();const w=writers.get(e.operationId);
   if(!w||e.requestDigest!==w.requestDigest||closed(w))return deny();
   if(kind==='dispatch'){
    if(state!=='open'||w.state!=='admitted'||w.epoch!==epoch)return deny();
    writers.set(w.operationId,Object.freeze({...w,state:'dispatched'}));
   }else if(kind==='uncertain'){
    if(w.state!=='dispatched')return deny();writers.set(w.operationId,Object.freeze({...w,state:'uncertain'}));
   }else{
    if(!digest(e.evidenceDigest)||(kind==='never-dispatched'?w.state!=='admitted':w.state!=='dispatched'&&w.state!=='uncertain'))return deny();
    writers.set(w.operationId,Object.freeze({...w,state:kind==='conclude'?'concluded':'never-dispatched',evidenceDigest:e.evidenceDigest}));
   }
  }else if(kind==='begin-fence'){
   if(state!=='open'||!id(e.fenceId)||!id(e.jobId)||!id(e.actorId)||!id(e.sessionId))return deny();
   fence=Object.freeze({fenceId:e.fenceId,jobId:e.jobId,actorId:e.actorId,sessionId:e.sessionId});state='closing';epoch++;
  }else if(kind==='confirm-fenced'){
   const f=matchFence(e);
   if(state!=='closing'||[...writers.values()].some(w=>!closed(w))||!digest(e.coverageDigest))return deny();
   fence=Object.freeze({...f,coverageDigest:e.coverageDigest});state='fenced';
  }else if(kind==='record-spend'){
   matchFence(e);
   if(state!=='fenced'||spend!==null||!id(e.operationId)||writers.has(e.operationId)||!digest(e.intentDigest))return deny();
   spend=Object.freeze({operationId:e.operationId,intentDigest:e.intentDigest});
  }else if(kind==='record-terminal'){
   matchFence(e);
   if(state!=='fenced'||!spend||e.operationId!==spend.operationId||e.intentDigest!==spend.intentDigest||!digest(e.terminalDigest))return deny();
   terminalDigest=e.terminalDigest;state='terminal';
  }else return deny();
 }
 const list=Object.freeze([...writers.values()]);
 return Object.freeze({scopeKey,epoch,sequence,state,writers:list,outstanding:list.filter(w=>!closed(w)).length,fence,spend,terminalDigest});
}
