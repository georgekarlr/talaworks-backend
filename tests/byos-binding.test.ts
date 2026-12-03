import test from 'node:test';
import assert from 'node:assert/strict';
import {parseByosConnection,byosFingerprint,requireByosBinding} from '../src/storage/byos-binding.ts';
const input={destinationId:'10000000-0000-4000-8000-000000000001',accountId:'account',bucketId:'bucket',prefix:'fixture/',transfer:{keyId:'transfer',applicationKey:'a'.repeat(32)},cleanup:{keyId:'cleanup',applicationKey:'b'.repeat(32)}};
test('strict configuration accepts separate keys and rejects arbitrary endpoints and shared credentials',()=>{
 assert.deepEqual(parseByosConnection(input),input);
 for(const bad of [{...input,url:'https://example.invalid'},{...input,prefix:'../'},{...input,cleanup:input.transfer},{...input,cleanup:{...input.cleanup,applicationKey:input.transfer.applicationKey}},{...input,transfer:{...input.transfer,extra:true}}])assert.throws(()=>parseByosConnection(bad),/BYOS_CONFIGURATION_INVALID/);
});
test('key rotation preserves binding; changed namespace or destination requires a new binding',()=>{
 const first=parseByosConnection(input),fingerprint=byosFingerprint(first);
 const rotated=parseByosConnection({...input,transfer:{keyId:'new-key',applicationKey:'c'.repeat(32)}});
 assert.equal(byosFingerprint(rotated),fingerprint);
 requireByosBinding(rotated,fingerprint);
 for(const change of [{accountId:'other'},{bucketId:'other'},{prefix:'other/'},{destinationId:'10000000-0000-4000-8000-000000000002'}])assert.throws(()=>requireByosBinding(parseByosConnection({...input,...change}),fingerprint),/BYOS_BINDING_MISMATCH/);
});
