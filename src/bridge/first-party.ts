import {exportJWK} from 'jose';
import {canonical,deny,https,invalid,label,object,permissions,unauthenticated,uuid,
  type PublicKey,type Query,type Registration,type Role} from './policy.ts';
import type {Access} from './access.ts';
import {nativeVersion,type ApprovedPartner} from './management.ts';
import {connectPartner,type Transport} from './partner.ts';
import {independentMethod} from './confirmation.ts';
import {issueProof} from './provider.ts';

type Keys={publicKey:CryptoKey;privateKey:CryptoKey};
type Settings={
  access:Access;apiOrigin:string;site:string;native:Transport;
  issuer:Keys;client:Keys;name:string;groupName:string;integrationId:string;
  organizationId:string;groupId:string;role:Role;permissions:string[]
};
type Account={principalId:string;sessionId:string;identityId:string;authenticatedAt:number};
type SessionSource=()=>Promise<string>;

// Only a trusted, fixed native API may attest the session. Never read identity
// from the developer, a partner callback, a decoded token or an email address.
export function nativeAccount(origin:string,native:Transport){
  if(https(origin+'/').origin!==origin)invalid();
  return async(authorization:string,signal:AbortSignal):Promise<Account>=>{
    if(!/^Bearer [^\s,]+$/.test(authorization))unauthenticated();
    const response=await native(new Request(origin+'/api/v1/auth/session',{
      signal,redirect:'manual',credentials:'omit',cache:'no-store',
      headers:{authorization,'x-talaworks-contract':nativeVersion}
    }));
    if(response.status!==200||response.redirected||response.headers.get('content-type')?.split(';')[0]!=='application/json')unauthenticated();
    const body:unknown=await response.json().catch(()=>null);
    if(!object(body)||!object(body.principal)||!object(body.session)||!Array.isArray(body.identities))deny();
    const {session,identities}=body;
    const {sessionId,principalId,activeIdentityId:identityId}=session;
    if(!uuid(principalId)||!uuid(sessionId)||!uuid(identityId)||
       identities.some(i=>!object(i)||i.principalId!==principalId))deny();
    const signedAt=independentMethod(body,principalId,sessionId);
    signal.throwIfAborted();
    return {sessionId,principalId,identityId,authenticatedAt:signedAt};
  };
}

// Internal applications only. The host fixes all scope and destination values,
// holds both keys and binds the session source to one signed-in user.
export async function firstPartyApplication(options:Settings){
  const {access,apiOrigin,site,issuer,client,name,groupName,integrationId,organizationId,groupId,role}=options;
  const verify=nativeAccount(apiOrigin,options.native);
  if(https(site+'/').origin!==site||![name,groupName].every(label)||
     ![integrationId,organizationId,groupId].every(uuid)||!['applicant','staff'].includes(role)||
     issuer.privateKey.type!=='private'||client.privateKey.type!=='private'||
     issuer.publicKey.type!=='public'||client.publicKey.type!=='public')invalid();
  permissions(role,options.permissions);
  if(options.permissions.includes('events'))invalid();
  const registration:Registration={
    integrationId,organizationId,groupId,role,permissions:[...options.permissions],
    tenant:organizationId,issuer:apiOrigin+'/api/v1/talabridge/first-party',
    audience:access.base,redirectUri:site+'/app/developers',
    issuerKey:await exportJWK(issuer.publicKey) as PublicKey,clientKey:await exportJWK(client.publicKey) as PublicKey
  };
  const partner:ApprovedPartner={name,groupName,registration:structuredClone(registration),
    open:async()=>({registration:()=>structuredClone(registration),
      register:(tx?:Query)=>access.admin.register(registration,tx)})};
  async function account(source:SessionSource,signal:AbortSignal){
    const current=await verify(await source(),signal);
    if(current.authenticatedAt>access.now())deny();
    return current;
  }
  async function requestAccess(source:SessionSource,signal:AbortSignal,consent:{
    integrationId:string;principalId:string;sessionId:string;confirm:true
  }){
    const who=await account(source,signal);
    if(consent.confirm!==true||consent.integrationId!==integrationId||who.principalId!==consent.principalId||
       who.sessionId!==consent.sessionId||access.now()-who.authenticatedAt>60000)deny();
    const now=Math.floor(access.now()/1000);
    const {handoff}=await issueProof(registration,issuer.privateKey,who.principalId,now,now+60,who.principalId);
    signal.throwIfAborted();
    // The access service independently confirms fresh native consent for the
    // exact account and registration. This inserts a request, never a grant.
    await access.admin.link(integrationId,who.principalId,handoff,true);
    return {status:'pending' as const};
  }
  async function connect(source:SessionSource,send:Transport,signal:AbortSignal){
    const signed=await account(source,signal);
    const now=Math.floor(access.now()/1000);
    const proof=await issueProof(registration,issuer.privateKey,signed.principalId,now,now+60,null);
    const host=await connectPartner({base:access.base,integrationId,redirectUri:registration.redirectUri,
      signingKey:client.privateKey,...proof,send,signal,now:access.now});
    let closed=false;
    async function close(){if(!closed){closed=true;await host.close();}}
    const request:typeof host.request=async(path,init)=>{
      if(closed)unauthenticated();
      const active=AbortSignal.any([signal,init.signal]);
      try{
        const current=await account(source,active);
        if(canonical(current)!==canonical(signed))deny();
      }catch(error){await close().catch(()=>{});throw error;}
      return host.request(path,{...init,signal:active});
    };
    return {request,close};
  }
  return {partner,requestAccess,connect};
}
