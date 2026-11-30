import test from 'node:test';
import assert from 'node:assert/strict';
import {buildDestinationManifest,parseByosTransferConfig,byosTransferAdapterConfig} from '../src/storage/destination-manifest.ts';
import {byosFingerprint} from '../src/storage/byos-binding.ts';
const managed={destinationId:'10000000-0000-4000-8000-000000000001',bucketId:'managed',prefix:'fixture/',keyId:'managed-key',applicationKey:'a'.repeat(32)};
const byos={destinationId:'10000000-0000-4000-8000-000000000002',accountId:'account',bucketId:'customer',prefix:'fixture/',keyId:'transfer-key',applicationKey:'b'.repeat(32)};
test('mixed manifest contains only ids, modes and credential-independent binding',()=>{
 assert.deepEqual(buildDestinationManifest([managed],[parseByosTransferConfig(byos)]),[{destinationId:managed.destinationId,mode:'talaworks_managed',fingerprint:null},{destinationId:byos.destinationId,mode:'byos',fingerprint:byosFingerprint(byos)}]);
 assert.equal(byosTransferAdapterConfig(byos).expectedAccountId,byos.accountId);
 assert.equal(buildDestinationManifest([], [byos])[0].mode,'byos');
});
test('duplicate destinations, empty manifest, cleanup secrets and arbitrary endpoints rejected',()=>{
 assert.throws(()=>buildDestinationManifest([managed],[{...byos,destinationId:managed.destinationId}]));
 assert.throws(()=>buildDestinationManifest([],[]));
 for(const v of [{...byos,cleanup:{keyId:'other',applicationKey:'secret'}},{...byos,endpoint:'https://example.invalid'},{...byos,prefix:'../'}])assert.throws(()=>parseByosTransferConfig(v));
});
