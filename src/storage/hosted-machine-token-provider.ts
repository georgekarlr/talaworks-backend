// Hosted Auth candidate; deliberately not registered with a live Worker.
// Construct one instance per server-owned request/operation scope. Never share
// pending network I/O or rotating refresh state between Worker requests.
import {createMachineTransport,createAttachmentMachineClient,type MachineConfig,type MachineTokenProvider} from './attachment-http-identity.ts';
const fail=():never=>{throw Error('ATTACHMENT_HTTP_IDENTITY_UNAVAILABLE');};
export type HostedMachineConfig=MachineConfig & {issuanceReviewed:boolean;email:string;password:string};
type Session={access:string;refresh:string;expires:number;sessionId:string};
const jwt=(x:unknown):x is string=>typeof x==='string'&&x.length<=8192&&/^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/.test(x);
const refresh=(x:unknown):x is string=>typeof x==='string'&&x.length>=1&&x.length<=4096&&/^[A-Za-z0-9._~-]+$/.test(x);
export function createHostedMachineTokenProvider(config:HostedMachineConfig,http:typeof fetch=fetch):MachineTokenProvider{
 if(config.issuanceReviewed!==true||typeof config.email!=='string'||config.email.length>254||!/^\S+@\S+\.\S+$/.test(config.email)||typeof config.password!=='string'||config.password.length<32||config.password.length>72||!/^[\x21-\x7e]+$/.test(config.password))return fail();
 const {request,verifyToken,publishableKey,subject}=createMachineTransport(config,http);
 const {email,password}=config;
 let session:Session|undefined,pending:Promise<string>|undefined,blocked=false;
 async function issue(){
  // Exactly one request per transition. A lost response may have rotated the
  // token; never retry the old refresh token or silently fall back to password.
  const prior=session;
  try{
   const raw=await request('/auth/v1/token?grant_type='+(prior?'refresh_token':'password'),{
    method:'POST',headers:{apikey:publishableKey,'content-type':'application/json'},
    body:JSON.stringify(prior?{refresh_token:prior.refresh}:{email,password})
   },32768);
   if(!raw||typeof raw!=='object'||Array.isArray(raw))return fail();
   const p=raw as Record<string,unknown>,u=p.user as Record<string,unknown>|null;
   if(!jwt(p.access_token)||!refresh(p.refresh_token)||p.token_type!=='bearer'||!u||typeof u!=='object'||Array.isArray(u)||u.id!==subject||prior&&p.refresh_token===prior.refresh)return fail();
   const claims=await verifyToken(p.access_token);
   if(prior&&claims.session_id!==prior.sessionId||claims.exp<=Math.floor(Date.now()/1000)+30)return fail();
   session={access:p.access_token,refresh:p.refresh_token,expires:claims.exp,sessionId:claims.session_id};
   return session.access;
  }catch{
   session=undefined;blocked=true;return fail();
  }
 }
 return async()=>{
  if(blocked)return fail();
  // Cached token is not cached authorization: each RPC verifies the signature
  // again and the database checks the live registry and active session.
  if(session&&session.expires>Math.floor(Date.now()/1000)+30)return session.access;
  if(!pending)pending=issue().finally(()=>{pending=undefined;});
  return pending;
 };
}
export function createHostedAttachmentMachineClient(config:HostedMachineConfig,http:typeof fetch=fetch){
 return createAttachmentMachineClient(config,createHostedMachineTokenProvider(config,http),http);
}
