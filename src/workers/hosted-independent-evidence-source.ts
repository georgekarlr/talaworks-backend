// Read-only adapter for independently administered evidence services.
// No signer, provider mutation, mock, automatic issuance or HTTP fallback.
// The ports must authenticate the actual private caller, read immutable
// signed receipts, check revocation/current validity, and preserve the
// execution barrier through release. Distinct callbacks are not proof of
// distinct administration or actual provider cessation.
import {recoveryChallengeDigest,type RecoveryChallenge,type RecoveryEvidenceSource} from './hosted-recovery-evidence.ts';
const fail=():never=>{throw Error('HOSTED_INDEPENDENT_EVIDENCE_UNAVAILABLE');};
type Receipt=Readonly<{challengeDigest:string;assertion:string}>;
type Port=Readonly<{read:(challenge:RecoveryChallenge,digest:string)=>Promise<Receipt>}>;
function checked(r:Receipt,digest:string){
 if(!r||Object.keys(r).sort().join(',')!=='assertion,challengeDigest'||r.challengeDigest!==digest||
 typeof r.assertion!=='string'||r.assertion.length>8192||! /^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/.test(r.assertion))return fail();
 return r.assertion;
}
export function createIndependentHostedEvidenceSource(terminal:Port,outcome:Port):RecoveryEvidenceSource{
 if(!terminal||!outcome||terminal===outcome||typeof terminal.read!=='function'||typeof outcome.read!=='function'||terminal.read===outcome.read)return fail();
 return async(input)=>{
  const c=Object.freeze({...input,scope:Object.freeze({...input.scope})}),d=recoveryChallengeDigest(c);
  // No retries, no partial receipt acceptance. Both signatures are verified
  // separately by the existing pinned-key verifier after retrieval.
  const t=checked(await terminal.read(c,d),d),o=checked(await outcome.read(c,d),d);
  if(t===o)return fail();
  return Object.freeze({terminal:t,outcome:o});
 };
}
