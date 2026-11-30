import test from 'node:test';
import assert from 'node:assert/strict';
import { once } from 'node:events';
import { generateKeyPairSync } from 'node:crypto';
import type { AddressInfo } from 'node:net';
import { CompactEncrypt, importJWK } from 'jose';
import { createApp } from '../src/http/app.ts';
const uid='22222222-2222-4222-8222-222222222222', sid='11111111-1111-4111-8111-111111111111';
const secret='a'.repeat(64), token='test-token-which-is-long-enough';
test('encrypted authentication, replay rejection, canonical session, and scoped org forwarding',async()=>{
 const {privateKey}=generateKeyPairSync('rsa',{modulusLength:3072});
 let issued=false,consumed=false,signIns=0;
 const calls:{url:string,init?:RequestInit}[]=[];
 const details={principal:{principalId:uid,displayName:'Test',accountState:'active',createdAt:'2026-01-01'},session:{principalId:uid,sessionId:sid},identities:[{identityId:sid,principalId:uid}]};
 const fake:typeof fetch=async(input,init)=>{
  const url=String(input);calls.push({url,init});
  const b=init?.body?JSON.parse(String(init.body)):{};
  if(url.endsWith('/rpc/tw_c2_version')) return Response.json('c2.1');
  if(url.endsWith('/rpc/tw_c2_issue_challenge')) {assert.equal(b.p_proof,secret);issued=true;return Response.json({challenge:sid,expiresAt:new Date(Date.now()+90000).toISOString()});}
  if(url.endsWith('/rpc/tw_c2_consume_challenge')) {assert.equal(b.p_proof,secret);assert.equal(b.p_id,sid);const ok=issued&&!consumed;consumed=true;return Response.json(ok);}
  if(url.includes('/auth/v1/token?')) {signIns++;assert.equal(b.password,' spaced password ');return Response.json({access_token:token,expires_in:3600});}
  if(url.endsWith('/auth/v1/user')) return Response.json({id:uid,email:'test@example.org',email_confirmed_at:'2026-01-01',is_anonymous:false});
  if(url.endsWith('/rpc/tw_c2_session')) return Response.json(details);
  if(url.endsWith('/rpc/tw_c2_create_org')) return Response.json({organizationId:sid,displayName:b.p_name});
  return Response.json([]);
 };
 const app=createApp({url:'https://example.org',publishableKey:'sb_publishable_test',allowedOrigin:'https://app.example.org',credentialConfig:{privateKeyPem:privateKey.export({type:'pkcs8',format:'pem'}).toString(),keyId:'test',challengeSecret:secret}},fake);
 app.listen(0,'127.0.0.1');await once(app,'listening');
 const base='http://127.0.0.1:'+(app.address() as AddressInfo).port;
 const post=(path:string,b:unknown,auth=false)=>fetch(base+path,{method:'POST',headers:{'content-type':'application/json',...(auth?{authorization:'Bearer '+token}:{})},body:JSON.stringify(b)});
 try{
  assert.equal((await fetch(base+'/ready')).status,200);
  assert.equal((await post('/api/v1/auth/sign-in',{email:'test@example.org',password:' spaced password '})).status,400);
  assert.equal(signIns,0);
  const challenge=await (await fetch(base+'/api/v1/auth/encryption-key')).json();
  const key=await importJWK(challenge.publicKey,'RSA-OAEP-256');
  const encryptedPayload=await new CompactEncrypt(new TextEncoder().encode(JSON.stringify({email:'test@example.org',password:' spaced password ',challenge:challenge.challenge,audience:challenge.audience,purpose:'sign-in'}))).setProtectedHeader({alg:'RSA-OAEP-256',enc:'A256GCM',kid:'test'}).encrypt(key);
  const envelope={version:1,encryptedPayload};
  const logged=await post('/api/v1/auth/sign-in',envelope);
  assert.equal(logged.status,200);assert.equal((await logged.json()).principal.principalId,uid);
  assert.equal((await post('/api/v1/auth/sign-in',envelope)).status,400);assert.equal(signIns,1);
  assert.equal((await fetch(base+'/api/v1/organizations')).status,401);
  assert.equal((await post('/api/v1/organizations',{name:'New organization',ownerId:sid},true)).status,201);
  assert.deepEqual(JSON.parse(String(calls.at(-1)!.init!.body)),{p_name:'New organization'});
  assert.equal((await fetch(base+'/api/v1/groups',{headers:{authorization:'Bearer '+token}})).status,503);
  assert.equal((await fetch(base+'/api/v1/organizations',{headers:{origin:'https://other.example.org'}})).status,403);
 }finally{await new Promise<void>((resolve,reject)=>app.close(e=>e?reject(e):resolve()));}
});
test('rejects privileged provider keys',()=>{assert.throws(()=>createApp({url:'https://example.org',publishableKey:'sb_secret_test'}));});
