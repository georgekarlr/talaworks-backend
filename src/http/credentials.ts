import { createPrivateKey, createPublicKey } from 'node:crypto';
import { compactDecrypt, decodeProtectedHeader, importPKCS8 } from 'jose';
import { ApiError } from './gateway.ts';
import {decodeCredentialKey} from './credential-key-format.ts';
import type { OnlineGateway } from './gateway.ts';

export interface CredentialConfig {
  privateKeyPem: string;
  keyId: string;
  challengeSecret: string;
}
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const algorithm = 'RSA-OAEP-256';
const encryption = 'A256GCM';
export const CREDENTIAL_AUDIENCE = 'talaworks:auth:v1';
export type CredentialPurpose = 'device-sign-in' | 'sign-in' | 'register' | 'verify-email' | 'resend-confirmation' | 'request-recovery' | 'reset-password';
export interface CredentialPayload { email: string; password?: string; code?: string }

export const credentialInitializationStages=['credentialConfig','privateKeyFormat','privateKeyParse','privateKeyPolicy','publicKeyExport','publicKeyPolicy'] as const;
export type CredentialInitializationStage=typeof credentialInitializationStages[number];
export class CredentialInitializationError extends Error{
  readonly stage:CredentialInitializationStage;
  constructor(stage:CredentialInitializationStage,message:string){super(message);this.stage=stage;}
}

export function createCredentialService(config: CredentialConfig, gateway: OnlineGateway) {
  if (!/^[A-Za-z0-9_-]{1,80}$/.test(config.keyId) || !/^[0-9a-f]{64}$/.test(config.challengeSecret)) {
    throw new CredentialInitializationError('credentialConfig','Invalid credential key configuration');
  }
  let material:ReturnType<typeof decodeCredentialKey>;
  try{material=decodeCredentialKey(config.privateKeyPem);}catch{throw new CredentialInitializationError('privateKeyFormat','Invalid PKCS8 encoding');}
  const {pem,der}=material;
  let privateKey:ReturnType<typeof createPrivateKey>;
  try{privateKey=createPrivateKey({key:der,format:'der',type:'pkcs8'});}catch{throw new CredentialInitializationError('privateKeyParse','Invalid private key');}
  finally{der.fill(0);}
  if (privateKey.asymmetricKeyType !== 'rsa' || (privateKey.asymmetricKeyDetails?.modulusLength ?? 0) < 3072) {
    throw new CredentialInitializationError('privateKeyPolicy','Credential key must be RSA with at least 3072 bits');
  }
  let publicJwk:ReturnType<ReturnType<typeof createPublicKey>['export']>;
  try{publicJwk=createPublicKey(privateKey).export({format:'jwk'});}catch{throw new CredentialInitializationError('publicKeyExport','Unable to export credential public key');}
  const {n,e}=publicJwk as {n?:string;e?:string};
  if (!n || n.length < 512 || n.length > 2048 || e !== 'AQAB') throw new CredentialInitializationError('publicKeyPolicy','Unsupported RSA credential public key');
  const publicKey = { kty: 'RSA', n, e, alg: algorithm, use: 'enc', kid: config.keyId };
  async function issue() {
    const c = await gateway.publicRpc('tw_c2_issue_challenge', { p_proof: config.challengeSecret, p_kid: config.keyId });
    if (!c || typeof c.challenge !== 'string' || !uuid.test(c.challenge) || !Number.isFinite(Date.parse(c.expiresAt))) {
      throw new ApiError(503, 'SERVICE_UNAVAILABLE');
    }
    return { version: 1, publicKey, challenge: c.challenge, expiresAt: c.expiresAt, audience: CREDENTIAL_AUDIENCE };
  }
  async function decrypt(body: Record<string, unknown>, purpose: CredentialPurpose): Promise<CredentialPayload> {
    if (Object.keys(body).sort().join(',') !== 'encryptedPayload,version' || body.version !== 1 ||
      typeof body.encryptedPayload !== 'string' || body.encryptedPayload.length > 12000 ||
      !/^[A-Za-z0-9_-]+(?:\.[A-Za-z0-9_-]+){4}$/.test(body.encryptedPayload)) {
      throw new ApiError(400, 'ENCRYPTED_CREDENTIALS_REQUIRED');
    }
    let payload: any;
    try {
      const header = decodeProtectedHeader(body.encryptedPayload);
      if (Object.keys(header).sort().join(',') !== 'alg,enc,kid' ||
          header.alg !== algorithm || header.enc !== encryption || header.kid !== config.keyId) throw new Error();
      // Use an explicit WebCrypto key instead of JOSE's Node KeyObject conversion.
      const decryptKey=await importPKCS8(pem,algorithm);
      const result = await compactDecrypt(body.encryptedPayload, decryptKey, {
        keyManagementAlgorithms: [algorithm], contentEncryptionAlgorithms: [encryption],
      });
      payload = JSON.parse(new TextDecoder('utf-8', { fatal: true }).decode(result.plaintext));
      const needsCode = purpose === 'verify-email' || purpose === 'reset-password';
      const needsPassword = purpose === 'device-sign-in' || purpose === 'sign-in' || purpose === 'register' || purpose === 'reset-password';
      const expected = ['audience', 'challenge', 'email', 'purpose', ...(needsCode ? ['code'] : []), ...(needsPassword ? ['password'] : [])].sort().join(',');
      if (!payload || Object.keys(payload).sort().join(',') !== expected ||
          payload.audience !== CREDENTIAL_AUDIENCE || payload.purpose !== purpose ||
          typeof payload.challenge !== 'string' || !uuid.test(payload.challenge) ||
          typeof payload.email !== 'string' || payload.email.length > 254 || !/^[^\s@]+@[^\s@]+$/.test(payload.email) ||
          (needsPassword && (typeof payload.password !== 'string' || payload.password.length < 1 || payload.password.length > 1024)) ||
          (needsCode && (typeof payload.code !== 'string' || !/^\d{6,10}$/.test(payload.code)))) throw new Error();
    } catch { throw new ApiError(400, 'INVALID_CREDENTIAL_ENVELOPE'); }
    const consumed = await gateway.publicRpc('tw_c2_consume_challenge', {
      p_proof: config.challengeSecret, p_id: payload.challenge, p_kid: config.keyId,
    });
    if (consumed !== true) throw new ApiError(400, 'INVALID_CREDENTIAL_ENVELOPE');
    return { email: payload.email as string, ...(typeof payload.password === 'string' ? {password: payload.password} : {}), ...(typeof payload.code === 'string' ? {code: payload.code} : {}) };
  }
  return { issue, decrypt };
}
