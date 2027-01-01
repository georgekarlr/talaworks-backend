import {randomUUID} from 'node:crypto';
import {createAccess} from './access.ts';
import {nativeVersion} from './management.ts';
import {canonical,deny,digest,https,invalid,label,object,one,uuid,
  type Database,type Registration} from './policy.ts';
import type {Transport} from './partner.ts';

export type VerifiedSession={binding:string;principalId?:string};
type Identity={issuer:string;tenant:string;subject:string};
type Review=Identity&{id:string;principalId:string;bindingDigest:string;expiresAt:number};
export type LinkReview=Review&{operation:'link';registration:Registration;handoff:string};
type UnlinkReview=Review&{operation:'unlink';identityId:string};
export type IdentityReview=LinkReview|UnlinkReview;
type Decision={reviewId:string;confirmed:boolean;sessionId:string;accessToken:string};

// Allowlist display data. Never spread the stored review or the registration.
export function reviewDetails(review:IdentityReview){
  const common={reviewId:review.id,expiresAt:review.expiresAt,issuer:review.issuer,
    tenant:review.tenant,subjectHint:review.subject.slice(-6)};
  if(review.operation==='unlink')return {...common,operation:review.operation};
  const {integrationId,organizationId,groupId,role,permissions}=review.registration;
  return {...common,operation:review.operation,integrationId,organizationId,groupId,role,
    permissions:[...permissions]};
}

function boundSession({binding,principalId}:VerifiedSession){
  if(!uuid(principalId)||!label(binding)||binding.length<32)deny();
  return {principalId,bindingDigest:digest(binding)};
}

// The review stays on the server. Only an opaque review ID and the details
// needed to recognize the account and scope belong on the confirmation page.
export function linkReview(session:VerifiedSession,registration:Registration,
  proof:{principalId:string;subject:string;handoff:string;expiresAt:number}):LinkReview{
  const bound=boundSession(session);
  if(bound.principalId!==proof.principalId)deny();
  return {...bound,id:randomUUID(),operation:'link',registration,issuer:registration.issuer,
    tenant:registration.tenant,subject:proof.subject,handoff:proof.handoff,expiresAt:proof.expiresAt};
}

// Use the current native session projection. Session creation time survives
// token renewal. Neither the partner login time nor token issue time qualifies.
export function independentMethod(value:unknown,principalId:string,sessionId:string){
  if(!object(value))deny();
  const {principal,session,identities}=value;
  const issuer='talaworks://auth';
  if(!object(principal)||principal.principalId!==principalId||principal.accountState!=='active'||
     !object(session)||session.sessionId!==sessionId||session.principalId!==principalId||
     session.providerIssuer!==issuer||session.authMethod!=='native_tala'||!uuid(session.activeIdentityId)||
     typeof session.authenticatedAt!=='string'||!Array.isArray(identities))deny();
  const active=identities.filter((i:unknown):i is Record<string,unknown> =>
    object(i)&&i.identityId===session.activeIdentityId);
  const method=active[0];
  if(active.length!==1||method.principalId!==principalId||method.providerKind!=='native_tala'||
     method.issuer!==issuer||method.subject!==principalId||method.status!=='active'||
     typeof method.verifiedAt!=='string'||!Number.isFinite(Date.parse(method.verifiedAt)))deny();
  const authenticatedAt=Date.parse(session.authenticatedAt);
  if(!Number.isFinite(authenticatedAt))deny();
  return authenticatedAt;
}

// Construct once with trusted configuration. Each POST supplies a server-held
// review, the current protected session and credentials from native reauthentication.
export function nativeConfirmations({origin,base,db,send=fetch,now=Date.now}:{
  origin:string;base:string;db:Database;send?:Transport;now?:()=>number
}){
  if(https(origin+'/').origin!==origin)invalid();
  async function reviewUnlink(session:VerifiedSession,identityId:string):Promise<UnlinkReview>{
    const bound=boundSession(session);
    if(!uuid(identityId))deny();
    const identity=await one<Identity>(db,`SELECT issuer,tenant,subject FROM talabridge.links
      WHERE id=$1 AND principal=$2 AND NOT revoked`,[identityId,bound.principalId]);
    if(!identity)deny();
    return {...bound,...identity,id:randomUUID(),operation:'unlink',identityId,expiresAt:now()+60000};
  }

  async function confirm(session:VerifiedSession,review:IdentityReview,decision:Decision){
    const bound=boundSession(session);
    const {accessToken,sessionId}=decision;
    if(decision.confirmed!==true||!uuid(review.id)||decision.reviewId!==review.id||
       bound.principalId!==review.principalId||bound.bindingDigest!==review.bindingDigest||
       review.issuer==='talaworks://auth'||!Number.isSafeInteger(review.expiresAt)||review.expiresAt<=now()||
       !uuid(sessionId)||typeof accessToken!=='string'||!/^[A-Za-z0-9._~-]{20,8192}$/.test(accessToken))deny();
    const access=createAccess(db,base,async(identity,operation,principalId,client)=>{
      if(principalId!==bound.principalId||operation!==review.operation||identity.issuer!==review.issuer||
         identity.tenant!==review.tenant||identity.subject!==review.subject||
         review.operation==='link'&&(!client||canonical(client)!==canonical(review.registration)))deny();
      const response=await send(new Request(origin+'/api/v1/auth/session',{
        headers:{authorization:'Bearer '+accessToken,'x-talaworks-contract':nativeVersion},
        cache:'no-store',credentials:'omit',redirect:'manual',signal:AbortSignal.timeout(8000)
      }));
      if(response.status!==200||response.redirected||
         response.headers.get('content-type')?.split(';')[0]!=='application/json')deny();
      const authenticatedAt=independentMethod(await response.json(),principalId,sessionId);
      return {principalId,authenticatedAt,consented:true,expiresAt:review.expiresAt};
    },now);
    if(review.operation==='link'){
      await access.admin.link(review.registration.integrationId,bound.principalId,review.handoff,true);
    }else if(review.operation==='unlink'&&uuid(review.identityId)){
      await access.admin.unlink(review.identityId);
    }else deny();
  }
  return {reviewUnlink,confirm};
}
