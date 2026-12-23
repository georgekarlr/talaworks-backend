import {createHash} from 'node:crypto';

type Env=Readonly<Record<string,unknown>>;
const identifier=(s:unknown):s is string=>typeof s==='string'&&/^[a-zA-Z0-9._-]{1,512}$/.test(s);
export const features=['listBuckets','listFiles','readFiles','writeFiles','deleteFiles'] as const;
export function managedKey(env:Env){
 const keyId=env.TALAWORKS_B2_KEY_ID, applicationKey=env.TALAWORKS_B2_APPLICATION_KEY;
 if(!identifier(keyId)||typeof applicationKey!=='string'||!/^[!-~]{20,4096}$/.test(applicationKey))return null;
 return {keyId,applicationKey};
}
export function matchesManagedBucket(account:unknown,bucket:unknown,name:unknown,pin:unknown){
 return identifier(account)&&identifier(bucket)&&identifier(name)&&
  createHash('sha256').update([account,bucket,name].join(':')).digest('hex')===pin;
}
export function validCapabilities(values:unknown):values is string[]{
 return Array.isArray(values)&&values.length<=128&&values.every(v=>typeof v==='string'&&/^[a-zA-Z][a-zA-Z0-9]{0,79}$/.test(v))&&new Set(values).size===values.length;
}
// A deployment may reference a shared secret, never a credential from request data.
export function managedRow(row:unknown,env:Env){
 if(!row||typeof row!=='object'||Object.keys(row).sort().join(',')!=='accountId,bucketId,destinationId,prefix')return row;
 const r=row as Record<string,unknown>,key=managedKey(env);
 if(!key||!matchesManagedBucket(r.accountId,r.bucketId,'talaworks-production',env.TALAWORKS_B2_BUCKET_PIN)||
    typeof r.prefix!=='string'||!/^org-[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\/$/.test(r.prefix))throw Error('MANAGED_BINDING_INVALID');
 return {...r,...key};
}
