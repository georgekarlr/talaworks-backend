// Server-side policy only. A provider adapter must verify the signature and
// claims against its approved keys. No browser-supplied proof flags are used.
export type BridgeScope = Readonly<{
  issuer: string; tenant: string; audience: string; integrationId: string;
  organizationId: string; groupId: string;
}>;
export type VerifiedHandoff = BridgeScope & Readonly<{
  subject: string; nonce: string; issuedAtMs: number; expiresAtMs: number;
}>;
type Redemption = Readonly<{principalId: string; organizationId: string; groupId: string}>;
export type BridgeDependencies = Readonly<{
  verify: (ticket: string, scope: BridgeScope) => Promise<VerifiedHandoff | null>;
  // In one transaction check the active grant, issuer/tenant/subject mapping,
  // consent, organization, group and expiry, then consume the issuer/tenant
  // nonce uniquely. Return null for revoked, expired or repeated handoffs.
  consumeOnce: (verified: VerifiedHandoff) => Promise<Redemption | null>;
  now: () => number;
}>;

const fields = ['issuer','tenant','audience','integrationId','organizationId','groupId'] as const;
const identifier = (x:unknown):x is string => typeof x==='string' && x.length>0 && x.trim()===x;
export async function redeemBridgeHandoff(ticket:string, scope:BridgeScope, deps:BridgeDependencies):Promise<Redemption|null> {
  if(!identifier(ticket) || !fields.every(k=>identifier(scope[k])))return null;
  const expected=Object.freeze({...scope});
  const proof=await deps.verify(ticket,expected);
  if(!proof || !fields.every(k=>proof[k]===expected[k]) ||
      !identifier(proof.subject) || !identifier(proof.nonce))return null;
  const now=deps.now();
  if(!Number.isSafeInteger(now) || !Number.isSafeInteger(proof.issuedAtMs) ||
      !Number.isSafeInteger(proof.expiresAtMs) || proof.issuedAtMs>now || proof.expiresAtMs<=now)return null;
  const grant=await deps.consumeOnce(Object.freeze({
    issuer:expected.issuer,tenant:expected.tenant,audience:expected.audience,integrationId:expected.integrationId,
    organizationId:expected.organizationId,groupId:expected.groupId,subject:proof.subject,nonce:proof.nonce,
    issuedAtMs:proof.issuedAtMs,expiresAtMs:proof.expiresAtMs,
  }));
  if(!grant || !identifier(grant.principalId) || grant.organizationId!==expected.organizationId ||
      grant.groupId!==expected.groupId)return null;
  return Object.freeze({principalId:grant.principalId,organizationId:expected.organizationId,groupId:expected.groupId});
}
