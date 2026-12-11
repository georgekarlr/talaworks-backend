import test from 'node:test';
import assert from 'node:assert/strict';
import {generateKeyPairSync} from 'node:crypto';
import {createCredentialService,CredentialInitializationError} from '../src/http/credentials.ts';
import type {OnlineGateway} from '../src/http/gateway.ts';
const gateway={publicRpc:async()=>({challenge:'10000000-0000-4000-8000-000000000001',expiresAt:'2030-01-01T00:00:00Z'})} as unknown as OnlineGateway;
const config={privateKeyPem:'invalid',keyId:'fixture',challengeSecret:'a'.repeat(64)};
test('credential initialization errors contain only fixed stage and message',()=>{
 assert.throws(()=>createCredentialService(config,gateway),e=>e instanceof CredentialInitializationError&&e.stage==='privateKeyFormat'&&e.message==='Invalid PKCS8 encoding');
 assert.throws(()=>createCredentialService({...config,keyId:'invalid key'},gateway),e=>e instanceof CredentialInitializationError&&e.stage==='credentialConfig');
 const small=generateKeyPairSync('rsa',{modulusLength:2048}).privateKey.export({type:'pkcs8',format:'pem'}).toString();
 assert.throws(()=>createCredentialService({...config,privateKeyPem:small},gateway),e=>e instanceof CredentialInitializationError&&e.stage==='privateKeyPolicy');
});
test('ordinary CRLF and outer whitespace are normalized without changing key material',async()=>{
 const key=generateKeyPairSync('rsa',{modulusLength:3072}).privateKey.export({type:'pkcs8',format:'pem'}).toString();
 const service=createCredentialService({...config,privateKeyPem:'  '+key.replace(/\n/g,'\r\n')+'  '},gateway);
 const result=await service.issue();
 assert.equal(result.publicKey.e,'AQAB');assert.equal(result.publicKey.n.length,512);
});

test('canonical single-line DER and multiline PEM derive identical public keys',async()=>{
 const key=generateKeyPairSync('rsa',{modulusLength:3072}).privateKey;
 const pem=key.export({type:'pkcs8',format:'pem'}).toString();
 const single='pkcs8-base64:'+key.export({type:'pkcs8',format:'der'}).toString('base64');
 const a=await createCredentialService({...config,privateKeyPem:pem},gateway).issue();
 const b=await createCredentialService({...config,privateKeyPem:single},gateway).issue();
 assert.deepEqual(a.publicKey,b.publicKey);
 for(const malformed of ['pkcs8-base64:!!!!','pkcs8-base64:AB==','"'+pem+'"',pem.replace(/\n/g,'\\n')]){
  assert.throws(()=>createCredentialService({...config,privateKeyPem:malformed},gateway),e=>e instanceof CredentialInitializationError&&e.stage==='privateKeyFormat');
 }
 assert.throws(()=>createCredentialService({...config,privateKeyPem:'pkcs8-base64:AAAA'},gateway),e=>e instanceof CredentialInitializationError&&e.stage==='privateKeyParse');
});
