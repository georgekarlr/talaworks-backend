// User-session storage proof. This is a server-side primitive only, not
// an HTTP route, a token issuer, a database client or an authorization check.
// Sign only validated arguments built by the backend. No machine login.
export const USER_STORAGE_OPERATIONS=Object.freeze([
 "tw_attachment_http_recovery_open_user",
 "tw_attachment_http_recovery_observe_user",
 "tw_attachment_http_resolve_scope",
 "tw_attachment_http_reserve",
 "tw_attachment_http_read_target",
 "tw_attachment_http_file_control",
 "tw_attachment_http_file_open",
 "tw_attachment_http_file_form",
 "tw_attachment_http_file_create",
 "tw_attachment_http_file_command",
 "tw_attachment_http_output_reserve",
 "tw_attachment_http_released_output_page",
 "tw_attachment_http_released_output_target",
 "tw_attachment_http_staff_output_page",
 "tw_attachment_http_staff_output_command",
 "tw_attachment_http_v2_claim",
 "tw_attachment_http_v2_spend",
 "tw_attachment_http_v2_observe_single",
 "tw_attachment_http_v2_unknown_single",
 "tw_attachment_http_v2_publish_single",
 "tw_attachment_http_v2_receipt",
 "tw_attachment_http_v2_multipart_discover",
 "tw_attachment_http_v2_multipart_work",
 "tw_attachment_http_v2_multipart_spend",
 "tw_attachment_http_v2_multipart_observe",
 "tw_attachment_http_v2_multipart_unknown",
 "tw_attachment_http_v2_multipart_publish"
] as const);
export type UserStorageOperation=typeof USER_STORAGE_OPERATIONS[number];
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
 return async function sign(operation:UserStorageOperation,actor:Actor,payload:Readonly<Record<string,unknown>>){
  if(!USER_STORAGE_OPERATIONS.includes(operation)||!uuid.test(actor?.principalId??'')||!uuid.test(actor?.sessionId??'')||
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
