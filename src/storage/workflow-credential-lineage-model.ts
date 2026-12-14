// Pure namespace review, not an authority, credential store or permission.
// Evidence digests are unverified references. Never pass raw credentials here.
const fail=():never=>{throw Error('CREDENTIAL_LINEAGE_INVALID');};
const id=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(v);
const hash=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{64}$/.test(v);
function exact(raw:unknown,keys:string){
 if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.keys(raw).sort().join(',')!==keys.split(',').sort().join(','))return fail();
 return raw as Record<string,unknown>;
}
const roles=['transfer','multipart-transfer','inspection','cleanup','multipart-cleanup'] as const;
type Role=typeof roles[number];
type Kind='account'|'bucket-upload'|'part-upload'|'writer';
type State='admitted'|'dispatched'|'uncertain'|'issued'|'closed'|'never-dispatched';
type Root=Readonly<{keyRef:string;role:Role;state:'active'|'retired';evidenceDigest?:string}>;
type Node=Readonly<{recordId:string;parentId:string;keyRef:string;kind:Kind;operation:string;requestDigest:string;objectId:string|null;physicalDigest:string|null;sessionDigest:string|null;state:State;evidenceDigest?:string}>;
const terminal=(n:Node)=>n.state==='closed'||n.state==='never-dispatched';
const fields={
 'register-key':'keyRef,role','retire-key':'keyRef,evidenceDigest','begin-barrier':'barrierId',
 admit:'recordId,parentId,operation,requestDigest,objectId,physicalDigest,sessionDigest',
 dispatch:'recordId,requestDigest',uncertain:'recordId,requestDigest',issued:'recordId,requestDigest,outcomeDigest',
 'never-dispatched':'recordId,requestDigest,revocationDigest,exclusionDigest',
 close:'recordId,requestDigest,outcomeDigest,drainDigest,unusableDigest,inventoryDigest'
} as const;
const operations:Readonly<Record<string,Readonly<{kind:Kind;parent:'key'|'account'|'bucket-upload'|'part-upload';roles:readonly Role[];target:'none'|'object'|'session'}>>>=Object.freeze({
 'b2_authorize_account':{kind:'account',parent:'key',roles,target:'none'},
 'b2_get_upload_url':{kind:'bucket-upload',parent:'account',roles:['transfer'],target:'none'},
 'b2_get_upload_part_url':{kind:'part-upload',parent:'account',roles:['multipart-transfer'],target:'session'},
 'b2_upload_file':{kind:'writer',parent:'bucket-upload',roles:['transfer'],target:'object'},
 'b2_start_large_file':{kind:'writer',parent:'account',roles:['multipart-transfer'],target:'session'},
 'b2_upload_part':{kind:'writer',parent:'part-upload',roles:['multipart-transfer'],target:'session'},
 'b2_finish_large_file':{kind:'writer',parent:'account',roles:['multipart-transfer'],target:'session'},
 'b2_cancel_large_file':{kind:'writer',parent:'account',roles:['multipart-cleanup'],target:'session'},
 'b2_delete_file_version':{kind:'writer',parent:'account',roles:['cleanup','multipart-cleanup'],target:'object'}
});
// A trusted external resolver must establish complete namespace reach and
// alias exclusion. The digest must not vary with tenant, role or key rotation.
export function reviewCredentialLineage(namespaceDigest:unknown,events:readonly unknown[]){
 if(!hash(namespaceDigest)||!Array.isArray(events)||events.length>4096)return fail();
 const roots=new Map<string,Root>(),nodes=new Map<string,Node>();
 const objects=new Map<string,string>(),physical=new Map<string,string>(),sessions=new Map<string,string>();
 let sequence=0,epoch=1,barrierId:string|null=null;
 const childrenClosed=(recordId:string)=>[...nodes.values()].every(n=>n.parentId!==recordId||terminal(n));
 function live(parentId:string):boolean{
  const root=roots.get(parentId);if(root)return root.state==='active';
  const n=nodes.get(parentId);return !!n&&n.state==='issued'&&live(n.parentId);
 }
 for(const raw of events){
  if(!raw||typeof raw!=='object')return fail();const k=(raw as Record<string,unknown>).kind;
  if(typeof k!=='string'||!Object.hasOwn(fields,k))return fail();
  const e=exact(raw,'namespaceDigest,sequence,epoch,kind,'+fields[k as keyof typeof fields]);
  if(e.namespaceDigest!==namespaceDigest||e.sequence!==++sequence||e.epoch!==epoch)return fail();
  if(k==='register-key'){
   if(barrierId||!id(e.keyRef)||roots.has(e.keyRef)||nodes.has(e.keyRef)||!roles.includes(e.role as Role))return fail();
   roots.set(e.keyRef,Object.freeze({keyRef:e.keyRef,role:e.role as Role,state:'active'}));
  }else if(k==='retire-key'){
   if(!id(e.keyRef)||!hash(e.evidenceDigest))return fail();const r=roots.get(e.keyRef);
   if(!r||r.state!=='active')return fail();
   roots.set(r.keyRef,Object.freeze({...r,state:'retired',evidenceDigest:e.evidenceDigest}));
  }else if(k==='begin-barrier'){
   if(barrierId||!id(e.barrierId))return fail();barrierId=e.barrierId;epoch++;
  }else if(k==='admit'){
   if(barrierId||!id(e.recordId)||roots.has(e.recordId)||nodes.has(e.recordId)||!id(e.parentId)||!hash(e.requestDigest)||typeof e.operation!=='string'||!Object.hasOwn(operations,e.operation)||!live(e.parentId))return fail();
   const spec=operations[e.operation],parent=nodes.get(e.parentId),root=roots.get(parent?.keyRef??e.parentId);
   if(!root||!spec.roles.includes(root.role)||(parent?.kind??'key')!==spec.parent)return fail();
   let objectId:string|null=null,physicalDigest:string|null=null,sessionDigest:string|null=null;
   if(spec.target==='none'){
    if(e.objectId!==null||e.physicalDigest!==null||e.sessionDigest!==null)return fail();
   }else{
    if(!id(e.objectId)||!hash(e.physicalDigest)||(spec.target==='session'?!hash(e.sessionDigest):e.sessionDigest!==null))return fail();
    objectId=e.objectId;physicalDigest=e.physicalDigest;sessionDigest=e.sessionDigest as string|null;
    if(objects.has(objectId)&&objects.get(objectId)!==physicalDigest||physical.has(physicalDigest)&&physical.get(physicalDigest)!==objectId)return fail();
    if(sessionDigest&&sessions.has(sessionDigest)&&sessions.get(sessionDigest)!==objectId)return fail();
    if(parent?.kind==='part-upload'&&(parent.objectId!==objectId||parent.physicalDigest!==physicalDigest||parent.sessionDigest!==sessionDigest))return fail();
    objects.set(objectId,physicalDigest);physical.set(physicalDigest,objectId);if(sessionDigest)sessions.set(sessionDigest,objectId);
   }
   nodes.set(e.recordId,Object.freeze({recordId:e.recordId,parentId:e.parentId,keyRef:root.keyRef,kind:spec.kind,operation:e.operation,requestDigest:e.requestDigest,objectId,physicalDigest,sessionDigest,state:'admitted'}));
  }else{
   if(!id(e.recordId))return fail();const n=nodes.get(e.recordId);
   if(!n||terminal(n)||e.requestDigest!==n.requestDigest)return fail();
   if(k==='dispatch'){
    if(barrierId||n.state!=='admitted'||!live(n.parentId))return fail();nodes.set(n.recordId,Object.freeze({...n,state:'dispatched'}));
   }else if(k==='uncertain'){
    if(n.state!=='dispatched')return fail();nodes.set(n.recordId,Object.freeze({...n,state:'uncertain'}));
   }else if(k==='issued'){
    if(n.kind==='writer'||(n.state!=='dispatched'&&n.state!=='uncertain')||!hash(e.outcomeDigest))return fail();nodes.set(n.recordId,Object.freeze({...n,state:'issued',evidenceDigest:e.outcomeDigest}));
   }else if(k==='never-dispatched'){
    if(n.state!=='admitted'||!hash(e.revocationDigest)||!hash(e.exclusionDigest))return fail();nodes.set(n.recordId,Object.freeze({...n,state:'never-dispatched',evidenceDigest:e.exclusionDigest}));
   }else if(k==='close'){
    if((n.state!=='dispatched'&&n.state!=='uncertain'&&n.state!=='issued')||!hash(e.outcomeDigest)||!hash(e.drainDigest)||!childrenClosed(n.recordId))return fail();
    if(n.kind==='writer'?(e.unusableDigest!==null||e.inventoryDigest!==null):(!hash(e.unusableDigest)||!hash(e.inventoryDigest)))return fail();
    nodes.set(n.recordId,Object.freeze({...n,state:'closed',evidenceDigest:e.drainDigest}));
   }else return fail();
  }
 }
 const keyList=Object.freeze([...roots.values()]),records=Object.freeze([...nodes.values()]);
 return Object.freeze({namespaceDigest,sequence,epoch,barrierId,keys:keyList,records,activeKeys:keyList.filter(r=>r.state==='active').length,outstanding:records.filter(n=>!terminal(n)).length,status:'review-only' as const});
}
