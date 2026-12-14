// Inactive offline checkpoint verifier. No issuer, secret, I/O or permit.
import {createHash,createPublicKey,verify} from 'node:crypto';
import {snapshotChronologyData} from './workflow-commit-chronology-review.ts';
import {reviewGlobalIdentityRegistry} from './workflow-global-identity-review.ts';
const fail=():never=>{throw Error('CHECKPOINT_LIFECYCLE_INVALID');};
const id=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(v);
const hash=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{64}$/.test(v);
const keyHex=(v:unknown):v is string=>typeof v==='string'&&/^302a300506032b6570032100[a-f0-9]{64}$/.test(v);
const signatureHex=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{128}$/.test(v);
const count=(v:unknown,max:number):v is number=>typeof v==='number'&&Number.isSafeInteger(v)&&v>=0&&v<=max;
const time=(v:unknown):v is number=>typeof v==='number'&&Number.isSafeInteger(v)&&v>0;
const sha=(v:unknown)=>createHash('sha256').update(JSON.stringify(v)).digest('hex');
function exact(raw:unknown,fields:string){
 if(!raw||typeof raw!=='object'||Array.isArray(raw))return fail();const keys=fields.split(',');
 if(Object.keys(raw).length!==keys.length||keys.some(k=>!Object.hasOwn(raw,k)))return fail();return raw as Readonly<Record<string,unknown>>;
}
function manifest(raw:unknown){
 if(!Array.isArray(raw)||raw.length>128)return fail();
 const namespaces=raw.map(v=>{
  const n=exact(v,'namespaceDigest,membershipRevision,membershipDigest,commitCount,chronologyHead,joinedDigest,pairedCount,namespaceCount,inventoryDigest');
  if(!hash(n.namespaceDigest)||!time(n.membershipRevision)||!hash(n.membershipDigest)||!count(n.commitCount,512)||!hash(n.chronologyHead)||!hash(n.joinedDigest)||
   !count(n.pairedCount,256)||!count(n.namespaceCount,256)||!hash(n.inventoryDigest))return fail();
  return Object.freeze({namespaceDigest:n.namespaceDigest,membershipRevision:n.membershipRevision,membershipDigest:n.membershipDigest,commitCount:n.commitCount,chronologyHead:n.chronologyHead,
   joinedDigest:n.joinedDigest,pairedCount:n.pairedCount,namespaceCount:n.namespaceCount,inventoryDigest:n.inventoryDigest});
 });
 namespaces.sort((a,b)=>a.namespaceDigest<b.namespaceDigest?-1:a.namespaceDigest>b.namespaceDigest?1:0);
 if(new Set(namespaces.map(n=>n.namespaceDigest)).size!==namespaces.length)return fail();return Object.freeze(namespaces);
}
function body(raw:unknown){
 const b=exact(raw,'streamId,issuerId,revision,previousDigest,registryCount,registryHead,namespaces,issuedAt,expiresAt');
 if(!id(b.streamId)||!id(b.issuerId)||!count(b.revision,128)||b.revision===0||!hash(b.previousDigest)||!count(b.registryCount,4096)||!hash(b.registryHead)||
  !time(b.issuedAt)||!time(b.expiresAt)||b.expiresAt<=b.issuedAt||b.expiresAt-b.issuedAt>30000)return fail();
 return Object.freeze({streamId:b.streamId,issuerId:b.issuerId,revision:b.revision,previousDigest:b.previousDigest,registryCount:b.registryCount,
  registryHead:b.registryHead,namespaces:manifest(b.namespaces),issuedAt:b.issuedAt,expiresAt:b.expiresAt});
}
export function checkpointGenesis(streamId:unknown,issuerId:unknown,publicKeySpkiHex:unknown){
 if(!id(streamId)||!id(issuerId)||!keyHex(publicKeySpkiHex))return fail();
 return sha(['checkpoint-genesis-v1',streamId,issuerId,publicKeySpkiHex]);
}
// Canonical bytes for offline verification/test fixtures, not a signing API.
export function checkpointSigningMessage(raw:unknown){return JSON.stringify(['checkpoint-signing-v1',body(snapshotChronologyData(raw))]);}
export function checkpointRecordDigest(raw:unknown){
 const r=exact(snapshotChronologyData(raw),'body,signature');if(!signatureHex(r.signature))return fail();
 return sha(['checkpoint-record-v1',checkpointSigningMessage(r.body),r.signature]);
}
// Trust and current manifest are separate supplied inputs. The verifier does
// not fetch or persist a trusted high-water mark or prove manifest completeness.
export function reviewCheckpointLifecycle(rawTrust:unknown,rawRegistry:unknown,rawHistory:unknown,rawCurrentNamespaces:unknown,now:unknown){
 const t=exact(snapshotChronologyData(rawTrust),'streamId,issuerId,publicKeySpkiHex,expectedRevision,expectedCheckpointDigest');
 if(!id(t.streamId)||!id(t.issuerId)||!keyHex(t.publicKeySpkiHex)||!count(t.expectedRevision,128)||t.expectedRevision===0||!hash(t.expectedCheckpointDigest)||!time(now))return fail();
 const history=snapshotChronologyData(rawHistory);
 if(!Array.isArray(history)||history.length!==t.expectedRevision)return fail();
 const registry=reviewGlobalIdentityRegistry(t.streamId,rawRegistry);
 const current=manifest(snapshotChronologyData(rawCurrentNamespaces));
 let key:ReturnType<typeof createPublicKey>;
 try{key=createPublicKey({key:Buffer.from(t.publicKeySpkiHex,'hex'),format:'der',type:'spki'});if(key.asymmetricKeyType!=='ed25519'||key.export({format:'der',type:'spki'}).toString('hex')!==t.publicKeySpkiHex)return fail();}catch{return fail();}
 let previous=checkpointGenesis(t.streamId,t.issuerId,t.publicKeySpkiHex),last:ReturnType<typeof body>|null=null;
 for(let i=0;i<history.length;i++){
  const record=exact(history[i],'body,signature'),b=body(record.body);
  if(!signatureHex(record.signature)||b.streamId!==t.streamId||b.issuerId!==t.issuerId||b.revision!==i+1||b.previousDigest!==previous||
   b.issuedAt>now||b.registryCount>registry.count||registry.prefixHeads[b.registryCount]!==b.registryHead)return fail();
  if(!verify(null,Buffer.from(checkpointSigningMessage(b),'utf8'),key,Buffer.from(record.signature,'hex')))return fail();
  const allocated=registry.namespaces.filter(n=>n.ordinal<=b.registryCount).map(n=>n.namespaceDigest).sort();
  if(JSON.stringify(allocated)!==JSON.stringify(b.namespaces.map(n=>n.namespaceDigest)))return fail();
  if(last){
   if(b.issuedAt<last.issuedAt||b.registryCount<last.registryCount)return fail();
   const byNamespace=new Map(b.namespaces.map(n=>[n.namespaceDigest,n]));
   for(const old of last.namespaces){
    const n=byNamespace.get(old.namespaceDigest);
    // Fixed membership until a separately reviewed membership transition exists.
    if(!n||n.membershipRevision!==old.membershipRevision||n.membershipDigest!==old.membershipDigest||n.commitCount<old.commitCount||n.pairedCount<old.pairedCount||n.namespaceCount<old.namespaceCount)return fail();
    if(n.commitCount===old.commitCount?(n.chronologyHead!==old.chronologyHead||n.joinedDigest!==old.joinedDigest):n.chronologyHead===old.chronologyHead)return fail();
    if((n.pairedCount!==old.pairedCount||n.namespaceCount!==old.namespaceCount)&&n.inventoryDigest===old.inventoryDigest)return fail();
   }
  }
  previous=checkpointRecordDigest(record);last=b;
 }
 if(!last||last.registryCount!==registry.count||last.registryHead!==registry.headDigest||previous!==t.expectedCheckpointDigest||last.expiresAt<=now||
  JSON.stringify(last.namespaces)!==JSON.stringify(current))return fail();
 return Object.freeze({status:'signed-checkpoint-references-only' as const,execution:'disabled' as const,revision:last.revision,checkpointDigest:previous,registryHead:registry.headDigest,registryCount:registry.count,namespaces:last.namespaces,expiresAt:last.expiresAt});
}
