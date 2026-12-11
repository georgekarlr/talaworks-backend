// Dedicated, bounded service transport for an independently deployed
// fencing authority. No default network or authority implementation.
import {storageJsonRequest} from './storage-json-response.ts';
import {storageId} from './user-storage-repository-scope.ts';
import type {WorkflowQuiescenceAuthority} from './workflow-attachment-quiescence.ts';
const fail=():never=>{throw Error('WORKFLOW_QUIESCENCE_UNVERIFIED');};
export function createWorkflowQuiescenceService(input:Readonly<{
 issuerId:string;publicKeyDer:Uint8Array;serviceOrigin:string;
 // Authenticated private service binding, not the ordinary provider fetch.
 serviceFetch:typeof fetch;
}>):WorkflowQuiescenceAuthority{
 if(!storageId(input.issuerId)||!(input.publicKeyDer instanceof Uint8Array)||input.publicKeyDer.length!==44||typeof input.serviceFetch!=='function')return fail();
 const u=new URL(input.serviceOrigin);
 if(u.protocol!=='https:'||u.origin!==input.serviceOrigin||u.username||u.password||u.port||u.pathname!=='/'||u.search||u.hash)return fail();
 const endpoint=u.origin+'/internal/v1/workflow-quiescence/attest',http=input.serviceFetch,issuerId=input.issuerId;
 return Object.freeze({issuerId,publicKeyDer:new Uint8Array(input.publicKeyDer),async requestAttestation(challenge,signal){
  if(signal.aborted||challenge.issuerId!==issuerId||!storageId(challenge.challengeId)||!storageId(challenge.actorId)||!storageId(challenge.sessionId)||
   !/^[a-f0-9]{64}$/.test(challenge.targetDigest)||!Number.isSafeInteger(challenge.requiredUntil)||challenge.requiredUntil<=Date.now())return fail();
  const body=JSON.stringify(challenge);
  if(new TextEncoder().encode(body).length>4096)return fail();
  return storageJsonRequest(http,endpoint,{method:'POST',headers:{'content-type':'application/json','accept':'application/json'},body},8192,AbortSignal.any([signal,AbortSignal.timeout(5000)]));
 }});
}
