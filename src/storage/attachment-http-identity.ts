import {createRemoteJWKSet,jwtVerify,type JWTPayload} from 'jose';
export type MachinePurpose='transfer'|'cleanup';
const roles={transfer:'tw_attachment_http_transfer',cleanup:'tw_attachment_http_cleanup'} as const;
const probes={transfer:'tw_attachment_http_transfer_probe',cleanup:'tw_attachment_http_cleanup_probe'} as const;
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const fail=()=>new Error('ATTACHMENT_HTTP_IDENTITY_UNAVAILABLE');
export function machineClaimsAccepted(claims:JWTPayload,purpose:MachinePurpose,subject:string,issuer:string,now:number):boolean{
 return uuid.test(subject)&&claims.sub===subject&&claims.iss===issuer&&claims.aud==='authenticated'&&claims.role===roles[purpose]&&claims.is_anonymous===false&&
 typeof claims.session_id==='string'&&uuid.test(claims.session_id)&&typeof claims.iat==='number'&&Number.isSafeInteger(claims.iat)&&typeof claims.exp==='number'&&Number.isSafeInteger(claims.exp)&&
 claims.iat<=now&&claims.exp>now&&claims.exp>claims.iat&&claims.exp-claims.iat<=300;
}
type Config={reviewed:boolean;url:string;publishableKey:string;purpose:MachinePurpose;subject:string};
type TokenProvider=()=>Promise<string>;
/** Candidate only: no credential issuance, no browser input, no evidence/write operations.
 * The named probe RPC does not exist yet; only a reviewed database deployment may enable this.
 */
export function createAttachmentIdentityProbe(config:Config,tokenProvider:TokenProvider,http:typeof fetch=fetch){
 if(config.reviewed!==true||!Object.hasOwn(roles,config.purpose)||!uuid.test(config.subject)||!/^sb_publishable_[A-Za-z0-9_-]+$/.test(config.publishableKey))throw fail();
 const origin=new URL(config.url);
 if(origin.protocol!=='https:'||!(/^[a-z0-9]+\.supabase\.co$/.test(origin.hostname))||origin.username||origin.password||origin.port||origin.pathname!=='/'||origin.search||origin.hash)throw fail();
 const issuer=origin.origin+'/auth/v1';
 const jwks=createRemoteJWKSet(new URL(issuer+'/.well-known/jwks.json'),{timeoutDuration:5000});
 const {purpose,subject,publishableKey}=config;
 return async ():Promise<boolean>=>{
  try{
   const token=await tokenProvider();
   if(typeof token!=='string'||token.length>8192||!(/^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/.test(token)))return false;
   const {payload}=await jwtVerify(token,jwks,{issuer,audience:'authenticated',algorithms:['ES256','RS256'],requiredClaims:['sub','iat','exp','session_id']});
   if(!machineClaimsAccepted(payload,purpose,subject,issuer,Math.floor(Date.now()/1000)))return false;
   const r=await http(origin.origin+'/rest/v1/rpc/'+probes[purpose],{method:'POST',headers:{apikey:publishableKey,authorization:'Bearer '+token,'content-type':'application/json'},body:'{}',cache:'no-store',redirect:'error',signal:AbortSignal.timeout(10000)});
   if(!r.ok){await r.body?.cancel();return false;}
   return await r.text()==='true';
  }catch{return false;}
 };
}
