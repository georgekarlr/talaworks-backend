// Review-only authenticated checkpoint boundary. No root key, head store or issuer.
import {createPublicKey,verify} from 'node:crypto';
import {storageId} from './user-storage-repository-scope.ts';
import {prepareWriterCompletionTrust,type WriterCompletionTrust} from './workflow-writer-completion-trust.ts';
import {planWorkflowWriterCompletionIngestion} from './workflow-writer-completion-ingestion-plan.ts';
import type {WriterAdmissionContext} from './workflow-writer-completion-evidence.ts';
import type {WriterInventoryScope} from './workflow-writer-drain-inventory.ts';
const fail=():never=>{throw Error('WORKFLOW_WRITER_CHECKPOINT_UNVERIFIED');};
const epoch=(x:unknown):x is number=>typeof x==='number'&&Number.isSafeInteger(x)&&x>0;
const digest=(x:unknown):x is string=>typeof x==='string'&&/^[a-f0-9]{64}$/.test(x);
const domain='talaworks-writer-collector-checkpoint-v1\n';
function exact(raw:unknown,keys:string){
 if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.keys(raw).sort().join(',')!==keys)return fail();
 return raw as Record<string,unknown>;
}
export type WriterCheckpointHead=Readonly<{revision:number;digest:string;acceptedAt:number;previousDigest:string|null}>;
export type WriterCheckpointRoot=Readonly<{rootId:string;publicKeyDer:Uint8Array}>;
// expectedHead and root must be obtained outside the registry/receipt caller,
// from authenticated current control-plane state. Signature alone is not freshness.
export function verifyWriterCollectorCheckpoint(scope:WriterInventoryScope,trust:WriterCompletionTrust,rawEnvelope:unknown,expectedHead:WriterCheckpointHead,root:WriterCheckpointRoot,now=Date.now()){
 const h=exact(expectedHead,'acceptedAt,digest,previousDigest,revision'),r=exact(root,'publicKeyDer,rootId'),e=exact(rawEnvelope,'payload,signature');
 if(!epoch(now)||!epoch(h.revision)||!epoch(h.acceptedAt)||h.acceptedAt>now||!digest(h.digest)||
  (h.revision===1?h.previousDigest!==null:!digest(h.previousDigest)||h.previousDigest===h.digest)||
  !storageId(r.rootId)||!(r.publicKeyDer instanceof Uint8Array)||r.publicKeyDer.byteLength!==44||
  typeof e.payload!=='string'||Buffer.byteLength(e.payload,'utf8')>2048||typeof e.signature!=='string'||!/^[A-Za-z0-9_-]{86}$/.test(e.signature))return fail();
 const der=Buffer.from(r.publicKeyDer);let key:ReturnType<typeof createPublicKey>;
 try{key=createPublicKey({key:der,format:'der',type:'spki'});}catch{return fail();}
 const sig=Buffer.from(e.signature,'base64url');
 if(key.asymmetricKeyType!=='ed25519'||!Buffer.from(key.export({format:'der',type:'spki'})).equals(der)||sig.length!==64||sig.toString('base64url')!==e.signature||!verify(null,Buffer.from(domain+e.payload,'utf8'),key,sig))return fail();
 let raw:unknown;try{raw=JSON.parse(e.payload);}catch{return fail();}
 const p=exact(raw,'acceptedAt,bindingFingerprint,bindingMode,destinationId,digest,organizationId,previousDigest,revision,rootId,version');
 if(JSON.stringify(Object.fromEntries(Object.keys(p).sort().map(k=>[k,p[k]])))!==e.payload||p.version!==1||p.rootId!==r.rootId||
  p.organizationId!==scope.organizationId||p.destinationId!==scope.destinationId||p.bindingMode!==scope.bindingMode||p.bindingFingerprint!==scope.bindingFingerprint||
  p.revision!==h.revision||p.digest!==h.digest||p.acceptedAt!==h.acceptedAt||p.previousDigest!==h.previousDigest)return fail();
 const prepared=prepareWriterCompletionTrust(trust,scope,h.acceptedAt);
 if(prepared.revision!==h.revision||prepared.digest!==h.digest||prepared.snapshot.keys.some(k=>k.collectorId===r.rootId||k.publicKeyHex===der.toString('hex')))return fail();
 return Object.freeze({status:'review-only' as const,head:Object.freeze({revision:h.revision,digest:h.digest,acceptedAt:h.acceptedAt,previousDigest:h.previousDigest as string|null}),
  rootId:r.rootId,canonicalSnapshot:JSON.stringify(prepared.snapshot),payload:e.payload,signature:e.signature,physicalDrain:'unverified' as const,externalWriters:'unverified' as const});
}
export function planAnchoredWriterCompletionIngestion(rawInventory:unknown,scope:WriterInventoryScope,admission:WriterAdmissionContext,rawStored:unknown,rawIncoming:unknown,trust:WriterCompletionTrust,rawEnvelope:unknown,expectedHead:WriterCheckpointHead,root:WriterCheckpointRoot){
 const anchor=verifyWriterCollectorCheckpoint(scope,trust,rawEnvelope,expectedHead,root);
 const plan=planWorkflowWriterCompletionIngestion(rawInventory,scope,admission,rawStored,rawIncoming,trust);
 if(plan.trustRevision!==anchor.head.revision||plan.trustDigest!==anchor.head.digest)return fail();
 // This is still a pure review. Future ingestion must obtain the current head
 // inside its authenticated transaction and recheck it before commit.
 return Object.freeze({anchor,plan});
}
