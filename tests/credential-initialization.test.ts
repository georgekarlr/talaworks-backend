import test from 'node:test';
import assert from 'node:assert/strict';
import {generateKeyPairSync} from 'node:crypto';
import {createCredentialService,CredentialInitializationError} from '../src/http/credentials.ts';
import type {OnlineGateway} from '../src/http/gateway.ts';
const gateway={publicRpc:async()=>({challenge:'10000000-0000-4000-8000-000000000001',expiresAt:'2030-01-01T00:00:00Z'})} as unknown as OnlineGateway;
const config={privateKeyPem:'invalid',keyId:'fixture',challengeSecret:'a'.repeat(64)};
test('credential initialization errors contain only fixed stage and message',()=>{
 assert.throws(()=>createCredentialService(config,gateway),e=>e instanceof CredentialInitializationError&&e.stage==='privateKeyParse'&&e.message==='Invalid private key');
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
