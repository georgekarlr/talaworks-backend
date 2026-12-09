// Private signed evidence validation. Signatures authenticate independent
// evidence issuers; they do not establish that those issuers have a real
// provider terminal-execution guarantee. Never mint evidence here.
import {createHash} from 'node:crypto';
import {importJWK,jwtVerify,type JWK} from 'jose';
import type {ExecutionScope} from './execution-recovery-ledger.ts';
import {hostedScopeDigest} from './hosted-dispatch-gate.ts';
const fail=():never=>{throw Error('HOSTED_RECOVERY_EVIDENCE_UNAVAILABLE');};
const hash=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{64}$/.test(x);
const uuid=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(x);
const exact=(x:unknown,k:string)=>!!x&&typeof x==='object'&&!Array.isArray(x)&&Object.keys(x).sort().join(',')===k;
export type RecoveryChallenge=Readonly<{
 scope:ExecutionScope;barrierId:string;frozenDigest:string;gateDigest:string;callsDigest:string;
}>;
type Issuer=Readonly<{issuer:string;audience:string;publicKey:JWK}>;
export type RecoveryEvidencePair=Readonly<{terminal:string;outcome:string}>;
export type RecoveryEvidenceSource=(challenge:RecoveryChallenge)=>Promise<RecoveryEvidencePair>;
export const recoveryDigest=(value:string)=>createHash('sha256').update(value,'utf8').digest('hex');
export function recoveryChallengeDigest(c:RecoveryChallenge){
 if(!exact(c,'barrierId,callsDigest,frozenDigest,gateDigest,scope')||!uuid(c.barrierId)||!hash(c.callsDigest)||!hash(c.frozenDigest)||!hash(c.gateDigest))return fail();
 return recoveryDigest(JSON.stringify(['tw-recovery-challenge-v1',hostedScopeDigest(c.scope),c.barrierId,c.frozenDigest,c.gateDigest,c.callsDigest]));
}
function issuer(i:Issuer){
 if(!exact(i,'audience,issuer,publicKey')||typeof i.issuer!=='string'||i.issuer.length>256||typeof i.audience!=='string'||! /^[A-Za-z0-9:._-]{1,128}$/.test(i.audience))return fail();
 const u=new URL(i.issuer),j=i.publicKey;
 if(u.protocol!=='https:'||u.username||u.password||u.hash||u.search||
 !j||j.kty!=='EC'||j.crv!=='P-256'||j.d!==undefined||
 typeof j.x!=='string'||typeof j.y!=='string'||typeof j.kid!=='string'||!j.kid||j.kid.length>128)return fail();
 return Object.freeze({issuer:i.issuer,audience:i.audience,publicKey:Object.freeze({...j})});
}
export async function createHostedRecoveryEvidenceVerifier(config:Readonly<{terminal:Issuer;outcome:Issuer}>,clock=Date.now){
 const t=issuer(config.terminal),o=issuer(config.outcome);
 if(t.issuer===o.issuer||t.publicKey.x===o.publicKey.x&&t.publicKey.y===o.publicKey.y||typeof clock!=='function')return fail();
 const keys=await Promise.all([importJWK(t.publicKey,'ES256'),importJWK(o.publicKey,'ES256')]);
 async function verify(token:string,i:Issuer,key:Awaited<ReturnType<typeof importJWK>>,purpose:'terminal'|'outcome',challenge:RecoveryChallenge,now:number){
  if(typeof token!=='string'||token.length>8192||! /^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/.test(token))return fail();
  const {payload:p,protectedHeader:h}=await jwtVerify(token,key,{algorithms:['ES256'],issuer:i.issuer,audience:i.audience,currentDate:new Date(now),
   requiredClaims:['iss','aud','iat','exp','jti','purpose','challenge','fact','evidence_digest']});
  if(!exact(p,'aud,challenge,evidence_digest,exp,fact,iat,iss,jti,purpose')||
   h.kid!==i.publicKey.kid||h.typ!=='JWT'||p.aud!==i.audience||p.purpose!=='tw-recovery-'+purpose+'-v1'||
   p.challenge!==recoveryChallengeDigest(challenge)||!uuid(p.jti)||!hash(p.evidence_digest)||
   typeof p.iat!=='number'||typeof p.exp!=='number'||!Number.isSafeInteger(p.iat)||!Number.isSafeInteger(p.exp)||
   p.iat>Math.floor(now/1000)||p.exp<=p.iat||p.exp-p.iat>300)return fail();
  // Terminal issuer must independently establish all relevant dispatch paths
  // are closed and no accepted remote work can complete later. Outcome
  // issuer must inspect exact canonical and physical state under that fence.
  // A no-effect/unknown/partial observation is not an authorized shortcut.
  const expected=purpose==='terminal'?'all-execution-terminal':
   challenge.scope.kind==='read'?'canonical-read-confirmed':
   challenge.scope.kind==='write'?'canonical-write-confirmed':'canonical-cleanup-step-confirmed';
  if(p.fact!==expected)return fail();
  return Object.freeze({id:p.jti,expiresAt:p.exp*1000,evidenceDigest:p.evidence_digest});
 }
 return async(challenge:RecoveryChallenge,pair:RecoveryEvidencePair)=>{
  const digest=recoveryChallengeDigest(challenge),now=clock();
  if(!Number.isSafeInteger(now)||now<0||!exact(pair,'outcome,terminal'))return fail();
  const pinned=Object.freeze({terminal:pair.terminal,outcome:pair.outcome});
  const terminal=await verify(pinned.terminal,t,keys[0],'terminal',challenge,now);
  const outcome=await verify(pinned.outcome,o,keys[1],'outcome',challenge,now);
  const until=Math.min(terminal.expiresAt,outcome.expiresAt),after=clock();
  if(terminal.id===outcome.id||!Number.isSafeInteger(after)||after<now||after>=until)return fail();
  return Object.freeze({proofDigest:recoveryDigest(JSON.stringify(['tw-recovery-proof-v1',digest,recoveryDigest(pinned.terminal),recoveryDigest(pinned.outcome)])),expiresAt:until});
 };
}
