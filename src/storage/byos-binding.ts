import {createHash} from 'node:crypto';
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const opaque=/^[A-Za-z0-9._-]{1,512}$/;
const fail=():never=>{throw Error('BYOS_CONFIGURATION_INVALID');};
export type ByosBinding={destinationId:string;accountId:string;bucketId:string;prefix:string};
type Key={keyId:string;applicationKey:string};
export type ByosConnection=ByosBinding&{transfer:Key;cleanup:Key};
function record(v:unknown):Record<string,unknown>{
 if(!v||typeof v!=='object'||Array.isArray(v))return fail();return v as Record<string,unknown>;
}
function key(v:unknown):Key{
 const x=record(v);
 if(Object.keys(x).sort().join(',')!=='applicationKey,keyId'||typeof x.keyId!=='string'||!opaque.test(x.keyId)||typeof x.applicationKey!=='string'||!/^[!-~]{20,4096}$/.test(x.applicationKey))return fail();
 return {keyId:x.keyId,applicationKey:x.applicationKey};
}
export function parseByosConnection(value:unknown):ByosConnection{
 const x=record(value);
 if(Object.keys(x).sort().join(',')!=='accountId,bucketId,cleanup,destinationId,prefix,transfer'||typeof x.destinationId!=='string'||!uuid.test(x.destinationId)||typeof x.accountId!=='string'||!opaque.test(x.accountId)||typeof x.bucketId!=='string'||!opaque.test(x.bucketId)||typeof x.prefix!=='string'||!/^[a-z0-9-]{1,40}\/$/.test(x.prefix))return fail();
 const transfer=key(x.transfer),cleanup=key(x.cleanup);
 if(transfer.keyId===cleanup.keyId||transfer.applicationKey===cleanup.applicationKey)return fail();
 return {destinationId:x.destinationId,accountId:x.accountId,bucketId:x.bucketId,prefix:x.prefix,transfer,cleanup};
}
// Stable, credential-independent binding. A new physical namespace needs a new destination ID.
export function byosFingerprint(b:ByosBinding){
 return createHash('sha256').update(JSON.stringify(['b2-native-v4',b.destinationId,b.accountId,b.bucketId,b.prefix+b.destinationId+'/'])).digest('hex');
}
export function requireByosBinding(b:ByosBinding,expected:string){
 if(!/^[a-f0-9]{64}$/.test(expected)||byosFingerprint(b)!==expected)throw Error('BYOS_BINDING_MISMATCH');
}
