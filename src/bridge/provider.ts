import {createHash,randomBytes,randomUUID} from 'node:crypto';
import {createLocalJWKSet,exportJWK,jwtVerify,SignJWT} from 'jose';
import {digest,https,issuerUrl,invalid,label,object,one,unauthenticated,uuid,
  type Database,type Query,type Registration,type PublicKey} from './policy.ts';
import type {Transport} from './partner.ts';
import type {Access} from './access.ts';

type BrokerKeys={publicKey:CryptoKey;privateKey:CryptoKey};
type Endpoints={authorization:string;token:string;jwks:string};
export type ProviderOptions={
  db:Database;access:Access;client:Omit<Registration,'issuerKey'>;
  clientId:string;secret:()=>Promise<string>;broker:BrokerKeys;
  endpoints:Endpoints;tenantClaim:string;algorithm:'RS256'|'ES256';
  send?:Transport
};
type Flow={nonce:string;verifier:string;principal:string|null};
const random=()=>randomBytes(32).toString('base64url');
const basic=(value:string)=>new URLSearchParams({v:value}).toString().slice(2);
const supports=(list:unknown,s:string)=>Array.isArray(list)&&list.includes(s);

async function json(send:Transport,url:string,init:RequestInit={}){
  try{
    const response=await send(new Request(url,{...init,credentials:'omit',redirect:'manual',
      signal:AbortSignal.timeout(8000),cache:'no-store'}));
    if(!response.ok||response.redirected||!response.body)unauthenticated();
    const reader=response.body.getReader();
    let size=0,body='';
    const decoder=new TextDecoder('utf-8',{fatal:true});
    for(;;){
      const {value,done}=await reader.read();
      if(done)break;
      if((size+=value.byteLength)>131072){void reader.cancel();unauthenticated();}
      body+=decoder.decode(value,{stream:true});
    }
    const result:unknown=JSON.parse(body+decoder.decode());
    if(!object(result))unauthenticated();
    return result;
  }catch{return unauthenticated();}
}

// Server only. Both trusted issuers use the same one-use, audience-bound proof.
export async function issueProof(c:Registration,key:CryptoKey,subject:string,now:number,expiry:number,principal:string|null){
  const nonce=randomUUID();
  const {tenant,redirectUri,integrationId,organizationId,groupId,role}=c;
  const handoff=await new SignJWT({tenant,redirectUri,integrationId,organizationId,groupId,role,
    ...(principal?{principalId:principal}:{})})
    .setProtectedHeader({alg:'ES256',typ:principal?'talabridge-link+jwt':'talabridge-handoff+jwt'})
    .setIssuer(c.issuer).setSubject(subject).setAudience(c.audience).setJti(nonce).setIssuedAt(now)
    .setExpirationTime(Math.min(now+60,expiry)).sign(key);
  return {handoff,nonce};
}

// A confidential OIDC broker translates a verified ID token into the existing
// proof format. Its scoped signing key never leaves this trusted host. Provision
// only from reviewed operator configuration, never from a callback or discovery.
export async function providerRegistration(options:ProviderOptions){
  const {access,clientId,tenantClaim,algorithm}=options;
  const {publicKey,privateKey}=options.broker;
  const c=structuredClone(options.client);
  const {issuer,integrationId,redirectUri}=c;
  const {authorization,token,jwks}=options.endpoints;
  issuerUrl(issuer);
  if(c.audience!==access.base||!uuid(integrationId)||!label(clientId)||!label(tenantClaim)||
     !['ES256','RS256'].includes(algorithm)||![redirectUri,authorization,token,jwks].every(url=>
       !https(url).search&&!url.includes('?'))||new Set([authorization,token,jwks]).size!==3)invalid();
  const issuerKey=await exportJWK(publicKey) as PublicKey;
  if(issuerKey.kty!=='EC'||issuerKey.crv!=='P-256'||publicKey.type!=='public'||privateKey.type!=='private')invalid();
  return {...c,issuerKey};
}

export async function openProvider(options:ProviderOptions){
  const {db,access,clientId,secret,tenantClaim,algorithm,send=fetch}=options;
  const {privateKey}=options.broker;
  const {authorization,token,jwks}=options.endpoints;
  const registration=await providerRegistration(options);
  const c=registration;
  const {issuer,integrationId,redirectUri}=c;
  const profile=digest(JSON.stringify([issuer,integrationId,clientId,tenantClaim,algorithm,authorization,token,jwks,redirectUri]));
  const metadata=await json(send,issuer.replace(/\/$/,'')+'/.well-known/openid-configuration');
  if(metadata.issuer!==issuer||metadata.authorization_endpoint!==authorization||
     metadata.token_endpoint!==token||metadata.jwks_uri!==jwks||
     !supports(metadata.response_types_supported,'code')||!supports(metadata.id_token_signing_alg_values_supported,algorithm)||
     !supports(metadata.code_challenge_methods_supported,'S256')||
     !supports(metadata.token_endpoint_auth_methods_supported,'client_secret_basic'))unauthenticated();
  const keys=async()=>{
    const data=await json(send,jwks);
    if(!Array.isArray(data.keys)||!data.keys.length||data.keys.length>64||
      data.keys.some(k=>!object(k)||k.d||k.kty==='oct'))unauthenticated();
    const matching=data.keys.filter(k=>label(k.kid)&&(!k.alg||k.alg===algorithm)&&(!k.use||k.use==='sig')&&
      (algorithm==='ES256'?k.kty==='EC'&&k.crv==='P-256':k.kty==='RSA'));
    if(!matching.length||new Set(matching.map(k=>k.kid)).size!==matching.length)unauthenticated();
    return createLocalJWKSet({keys:matching});
  };
  await keys();
  const current=async()=>{
    const row=await one(db,`SELECT id FROM talabridge.clients
      WHERE id=$1 AND NOT revoked AND registration=$2::jsonb`,[integrationId,JSON.stringify(registration)]);
    if(!row)unauthenticated();
  };
  async function begin(binding:string,linkPrincipal?:string){
    if(!label(binding)||binding.length<32||linkPrincipal!==undefined&&!uuid(linkPrincipal))invalid();
    await current();
    const state=random(),nonce=random(),verifier=random();
    await db.query(`INSERT INTO talabridge.oidc_flows
      (state_digest,binding_digest,profile,client,nonce,verifier,principal,expires_at)
      VALUES($1,$2,$3,$4,$5,$6,$7,$8)`,
      [digest(state),digest(binding),profile,integrationId,nonce,verifier,linkPrincipal??null,access.now()+300000]);
    const url=new URL(authorization);
    url.search=new URLSearchParams({client_id:clientId,response_type:'code',redirect_uri:redirectUri,
      scope:'openid',state,nonce,code_challenge:createHash('sha256').update(verifier).digest('base64url'),
      code_challenge_method:'S256',max_age:linkPrincipal?'60':'300',...(linkPrincipal?{prompt:'login'}:{})}).toString();
    return url.href;
  }
  // Only the trusted portal may hold the result. A link proof is short lived
  // and can be reviewed before any identity or enrollment is written.
  async function redeem(binding:string,callback:string){
    if(!label(binding)||binding.length<32||callback.length>8192)unauthenticated();
    const target=https(callback);
    const params=target.searchParams;
    if(callback.split('?')[0]!==redirectUri||params.has('error')||params.has('access_token')||params.has('id_token')||
      params.getAll('state').length!==1||params.getAll('code').length!==1||
      params.getAll('iss').length>1||params.has('iss')&&params.get('iss')!==issuer)unauthenticated();
    const code=params.get('code');
    if(!code||code.length>4096)unauthenticated();
    await current();
    // DELETE ... RETURNING is the one-use browser-session and deployment check.
    const flow=await one<Flow>(db,`DELETE FROM talabridge.oidc_flows WHERE state_digest=$1 AND binding_digest=$2
      AND client=$3 AND profile=$4 AND expires_at>$5 RETURNING nonce,verifier,principal`,
      [digest(params.get('state')!),digest(binding),integrationId,profile,access.now()]);
    if(!flow)unauthenticated();
    const credential=await secret();
    if(!credential)unauthenticated();
    const result=await json(send,token,{method:'POST',
      headers:{authorization:'Basic '+Buffer.from(basic(clientId)+':'+basic(credential)).toString('base64')},
      body:new URLSearchParams({grant_type:'authorization_code',code,redirect_uri:redirectUri,code_verifier:flow.verifier})});
    if(typeof result.id_token!=='string'||result.id_token.length>32768)unauthenticated();
    const jwk=await keys();
    const now=Math.floor(access.now()/1000);
    const {payload:p,protectedHeader}=await jwtVerify(result.id_token,jwk,{issuer,audience:clientId,
      algorithms:[algorithm],requiredClaims:['sub','iat','exp','nonce','auth_time'],currentDate:new Date(now*1000)})
      .catch(()=>unauthenticated());
    if(!label(protectedHeader.kid)||p.aud!==clientId||p.azp!==undefined&&p.azp!==clientId||!label(p.sub)||
      p.nonce!==flow.nonce||!Object.hasOwn(p,tenantClaim)||p[tenantClaim]!==c.tenant||
      !Number.isSafeInteger(p.auth_time)||!Number.isSafeInteger(p.iat)||!Number.isSafeInteger(p.exp)||
      p.iat!>now||p.iat!<now-300||Number(p.auth_time)>p.iat!||
      Number(p.auth_time)<now-(flow.principal?60:300))unauthenticated();
    await current();
    const expires=Math.min(now+60,p.exp!);
    const {handoff,nonce}=await issueProof(c,privateKey,p.sub,now,expires,flow.principal);
    if(flow.principal)return {kind:'link' as const,principalId:flow.principal,subject:p.sub,handoff,
      expiresAt:expires*1000};
    return {kind:'handoff' as const,handoff,nonce};
  }
  async function finish(binding:string,callback:string,requestGrant=false){
    const proof=await redeem(binding,callback);
    if(proof.kind==='handoff')return proof;
    return {kind:'linked' as const,identityId:await access.admin.link(integrationId,proof.principalId,proof.handoff,requestGrant)};
  }
  return {registration:()=>structuredClone(registration),register:(tx?:Query)=>access.admin.register(registration,tx),begin,redeem,finish};
}
