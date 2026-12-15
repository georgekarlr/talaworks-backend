// Test-only ephemeral custody issuer. No private key export or operational API.
import {generateKeyPairSync,sign} from 'node:crypto';
import {recoveryCustodyGenesis,recoveryCustodySigningMessage,recoveryCustodyRecordDigest,reviewRecoveryCustody} from '../src/storage/workflow-recovery-custody-review.ts';
export function issueDisposableRecoveryCustody(streamId:string,seals:readonly string[]){
 if(!Array.isArray(seals)||seals.length!==2)throw Error('INVALID_DISPOSABLE_CUSTODY_PLAN');
 const {privateKey,publicKey}=generateKeyPairSync('ed25519');
 const custodianId='10000000-0000-4000-8000-000000000904',publicKeySpkiHex=publicKey.export({format:'der',type:'spki'}).toString('hex');
 let previousDigest=recoveryCustodyGenesis(custodianId,streamId,publicKeySpkiHex);
 const records=seals.map((seal,i)=>{
  const body={custodianId,streamId,revision:i+1,seal,previousDigest};
  const signature=sign(null,Buffer.from(recoveryCustodySigningMessage(body),'utf8'),privateKey).toString('hex');
  const r={body,signature};previousDigest=recoveryCustodyRecordDigest(r);return r;
 });
 const pin={custodianId,streamId,publicKeySpkiHex,expectedRevision:records.length,expectedDigest:previousDigest};
 reviewRecoveryCustody(pin,records);
 return {pin,records};
}
