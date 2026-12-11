// User-session storage proof. This is a server-side primitive only, not
// an HTTP route, a token issuer, a database client or an authorization check.
// Sign only validated arguments built by the backend. No machine login.
import {USER_STORAGE_OPERATION_CONTRACT as CONTRACT} from './user-storage-operation-contract.ts';
import {USER_RECOVERY_OPERATION_CONTRACT as RECOVERY} from './user-recovery-operation-contract.ts';
export type UserStorageOperation=keyof typeof CONTRACT;
export type UserRecoveryOperation=keyof typeof RECOVERY;
type ProofOperation=UserStorageOperation|UserRecoveryOperation;
export const USER_STORAGE_OPERATIONS=Object.freeze(Object.keys(CONTRACT) as UserStorageOperation[]);
const recoveryOperations=Object.freeze(Object.keys(RECOVERY) as UserRecoveryOperation[]);
type Actor=Readonly<{principalId:string;sessionId:string}>;
const fail=():never=>{throw Error('USER_STORAGE_PROOF_UNAVAILABLE');};
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const encoder=new TextEncoder();
const domain='talaworks-storage-proof-v1\n';
const maxBytes=16384;
function toHex(bytes:Uint8Array){return Array.from(bytes,b=>b.toString(16).padStart(2,'0')).join('');}
export function createUserStorageProofSigner(key:Uint8Array,clock=Date.now){
 if(!(key instanceof Uint8Array)||key.length!==32||key.every(v=>v===0)||typeof clock!=='function')return fail();
 const copy=new Uint8Array(key);
 const cryptoKey=crypto.subtle.importKey('raw',copy,{name:'HMAC',hash:'SHA-256'},false,['sign']).finally(()=>copy.fill(0));
 return async function sign(operation:ProofOperation,actor:Actor,payload:Readonly<Record<string,unknown>>){
  if(!(Object.hasOwn(CONTRACT,operation)||recoveryOperations.some(op=>op===operation))||!uuid.test(actor?.principalId??'')||!uuid.test(actor?.sessionId??'')||
     !payload||typeof payload!=='object'||Array.isArray(payload)||Object.hasOwn(payload,'p_actor')||Object.hasOwn(payload,'p_session'))return fail();
  const now=Math.floor(clock()/1000);
  if(!Number.isSafeInteger(now)||now<1||now>999999999900)return fail();
  // No caller-selected actor, session, expiry, nonce, key or operation path.
  const envelope=JSON.stringify({version:1,actorId:actor.principalId,sessionId:actor.sessionId,operation,expiresAt:now+60,nonce:crypto.randomUUID(),payload});
  const bytes=encoder.encode(envelope);
  if(bytes.byteLength>maxBytes)return fail();
  // The database verifies the same exact UTF-8 bytes before parsing.
  const signature=toHex(new Uint8Array(await crypto.subtle.sign('HMAC',await cryptoKey,encoder.encode(domain+envelope))));
  return Object.freeze({p_envelope:envelope,p_signature:signature});
 };
}
