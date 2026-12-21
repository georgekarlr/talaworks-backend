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
  const createsBefore=calls.filter(c=>c.url.endsWith('/rpc/tw_c2_create_org')).length;
  assert.equal((await post('/api/v1/organizations',{name:'New organization',ownerId:sid},true)).status,400);
  assert.equal(calls.filter(c=>c.url.endsWith('/rpc/tw_c2_create_org')).length,createsBefore);
  assert.equal((await post('/api/v1/organizations',{name:'New organization'},true)).status,201);
  assert.deepEqual(JSON.parse(String(calls.at(-1)!.init!.body)),{p_name:'New organization'});
  assert.equal((await fetch(base+'/api/v1/groups',{headers:{authorization:'Bearer '+token}})).status,503);
  assert.equal((await fetch(base+'/api/v1/organizations',{headers:{origin:'https://other.example.org'}})).status,403);
 }finally{await new Promise<void>((resolve,reject)=>app.close(e=>e?reject(e):resolve()));}
});
test('rejects privileged provider keys',()=>{assert.throws(()=>createApp({url:'https://example.org',publishableKey:'sb_secret_test'}));});

test('registration and email verification are purpose-bound, disabled by default, and never expose a provider session',async()=>{
 const {privateKey}=generateKeyPairSync('rsa',{modulusLength:3072});
 const secret='b'.repeat(64);
 const challenges=new Set<string>();
 let sequence=0,signups=0,verifications=0,resends=0,logouts=0;
 const fake:typeof fetch=async(input,init)=>{
  const url=String(input),b=init?.body?JSON.parse(String(init.body)):{};
  if(url.endsWith('/rpc/tw_c2_issue_challenge')){
   const challenge='33333333-3333-4333-8333-'+String(++sequence).padStart(12,'0');
   challenges.add(challenge);return Response.json({challenge,expiresAt:new Date(Date.now()+90000).toISOString()});
  }
  if(url.endsWith('/rpc/tw_c2_consume_challenge'))return Response.json(challenges.delete(b.p_id));
  if(url.endsWith('/auth/v1/signup')){signups++;assert.equal(b.password,'long test password');return Response.json({id:uid});}
  if(url.endsWith('/auth/v1/resend')){resends++;assert.equal(b.type,'signup');return Response.json({});}
  if(url.endsWith('/auth/v1/verify')){verifications++;assert.equal(b.token,'123456');assert.equal(b.type,'email');return Response.json({access_token:token});}
  if(url.endsWith('/auth/v1/user'))return Response.json({id:uid,email:'test@example.invalid',email_confirmed_at:'2026-01-01',is_anonymous:false});
  if(url.endsWith('/auth/v1/logout?scope=local')){logouts++;return Response.json({});}
  return Response.json(null,{status:404});
 };
 const config={url:'https://example.org',publishableKey:'sb_publishable_test',credentialConfig:{privateKeyPem:privateKey.export({type:'pkcs8',format:'pem'}).toString(),keyId:'test',challengeSecret:secret}};
 const disabled=createApp(config,fake);disabled.listen(0,'127.0.0.1');await once(disabled,'listening');
 try{
  const base='http://127.0.0.1:'+(disabled.address() as AddressInfo).port;
  assert.deepEqual(await (await fetch(base+'/api/v1/auth/options')).json(),{registrationAvailable:false});
  assert.equal((await fetch(base+'/api/v1/auth/register',{method:'POST',headers:{'content-type':'application/json'},body:'{}'})).status,503);
 }finally{await new Promise<void>((resolve,reject)=>disabled.close(e=>e?reject(e):resolve()));}
 const app=createApp({...config,registrationEnabled:true},fake);app.listen(0,'127.0.0.1');await once(app,'listening');
 const base='http://127.0.0.1:'+(app.address() as AddressInfo).port;
 const post=(path:string,b:unknown)=>fetch(base+'/api/v1/auth/'+path,{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify(b)});
 async function envelope(purpose:string,fields:Record<string,string>){
  const challenge=await (await fetch(base+'/api/v1/auth/encryption-key')).json();
  const key=await importJWK(challenge.publicKey,'RSA-OAEP-256');
  const encryptedPayload=await new CompactEncrypt(new TextEncoder().encode(JSON.stringify({email:'test@example.invalid',challenge:challenge.challenge,audience:challenge.audience,purpose,...fields}))).setProtectedHeader({alg:'RSA-OAEP-256',enc:'A256GCM',kid:'test'}).encrypt(key);
  return {version:1,encryptedPayload};
 }
 try{
  assert.deepEqual(await (await fetch(base+'/api/v1/auth/options')).json(),{registrationAvailable:true});
  assert.equal((await post('register',{email:'test@example.invalid',password:'long test password'})).status,400);
  const register=await envelope('register',{password:'long test password'});
  assert.equal((await post('verify-email',register)).status,400);
  const created=await post('register',register);assert.equal(created.status,202);
  assert.deepEqual(await created.json(),{status:'verification_required'});
  assert.equal((await post('register',register)).status,400);assert.equal(signups,1);
  const verification=await post('verify-email',await envelope('verify-email',{code:'123456'}));
  assert.equal(verification.status,200);assert.deepEqual(await verification.json(),{status:'verified'});
  assert.equal(verifications,1);assert.equal(logouts,1);
  const resend=await post('resend-confirmation',await envelope('resend-confirmation',{}));
  assert.equal(resend.status,202);assert.equal(resends,1);
 }finally{await new Promise<void>((resolve,reject)=>app.close(e=>e?reject(e):resolve()));}
});
