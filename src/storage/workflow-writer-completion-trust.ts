// Private collector trust policy for evidence review only. No signer or issuer.
import {createPublicKey,type KeyObject} from 'node:crypto';
import {storageId} from './user-storage-repository-scope.ts';
import type {WriterInventoryScope} from './workflow-writer-drain-inventory.ts';
const fail=():never=>{throw Error('WORKFLOW_WRITER_COMPLETION_UNVERIFIED');};
const epoch=(x:unknown):x is number=>typeof x==='number'&&Number.isSafeInteger(x)&&x>0;
function exact(raw:unknown,keys:string){
 if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.keys(raw).sort().join(',')!==keys)return fail();
 return raw as Record<string,unknown>;
}
export type WriterCompletionCollectorKey=Readonly<{
 collectorId:string;publicKeyDer:Uint8Array;notBefore:number;notAfter:number;state:'active'|'retired'|'revoked';
}>;
// Both registry and expected revision come from independently trusted config,
// never a writer, cleanup request or signed receipt. No durable registry yet.
export type WriterCompletionTrust=Readonly<{
 requiredRevision:number;
 registry:Readonly<Pick<WriterInventoryScope,'organizationId'|'destinationId'|'bindingMode'|'bindingFingerprint'>&{
  revision:number;keys:readonly WriterCompletionCollectorKey[];
 }>;
}>;
export function prepareWriterCompletionTrust(trust:WriterCompletionTrust,scope:WriterInventoryScope,now:number){
 const t=exact(trust,'registry,requiredRevision'),r=exact(t.registry,'bindingFingerprint,bindingMode,destinationId,keys,organizationId,revision');
 if(!epoch(now)||!epoch(t.requiredRevision)||r.revision!==t.requiredRevision||r.organizationId!==scope.organizationId||
  r.destinationId!==scope.destinationId||r.bindingMode!==scope.bindingMode||r.bindingFingerprint!==scope.bindingFingerprint||
  !Array.isArray(r.keys)||r.keys.length<1||r.keys.length>16)return fail();
 const pins=new Map<string,{key:KeyObject;notBefore:number;notAfter:number;state:WriterCompletionCollectorKey['state']}>(),keyBytes=new Set<string>();
 for(const raw of r.keys){
  const k=exact(raw,'collectorId,notAfter,notBefore,publicKeyDer,state');
  if(!storageId(k.collectorId)||pins.has(k.collectorId)||!(k.publicKeyDer instanceof Uint8Array)||k.publicKeyDer.byteLength!==44||
   !epoch(k.notBefore)||!epoch(k.notAfter)||k.notBefore>=k.notAfter||
   (k.state!=='active'&&k.state!=='retired'&&k.state!=='revoked')||k.state==='retired'&&k.notAfter>now)return fail();
  const der=Buffer.from(k.publicKeyDer),encoded=der.toString('hex');
  if(keyBytes.has(encoded))return fail();
  let key:KeyObject;try{key=createPublicKey({key:der,format:'der',type:'spki'});}catch{return fail();}
  if(key.asymmetricKeyType!=='ed25519'||!Buffer.from(key.export({format:'der',type:'spki'})).equals(der))return fail();
  keyBytes.add(encoded);pins.set(k.collectorId,{key,notBefore:k.notBefore,notAfter:k.notAfter,state:k.state});
 }
 const revision=t.requiredRevision;
 return Object.freeze({revision,resolve(collectorId:unknown,recordedAt:unknown){
  if(!storageId(collectorId)||!epoch(recordedAt)||recordedAt>now)return fail();
  const p=pins.get(collectorId);
  if(!p||p.state==='revoked'||recordedAt<p.notBefore||recordedAt>=p.notAfter)return fail();
  return Object.freeze({key:p.key,eligibleForNewReceipt:p.state==='active'&&now>=p.notBefore&&now<p.notAfter});
 }});
}
