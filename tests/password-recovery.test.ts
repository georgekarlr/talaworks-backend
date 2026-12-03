import test from 'node:test';
import assert from 'node:assert/strict';
import {createGateway,ApiError} from '../src/http/gateway.ts';
import {createApp} from '../src/http/app.ts';
import {once} from 'node:events';
import type {AddressInfo} from 'node:net';
import {generateKeyPairSync} from 'node:crypto';
import {CompactEncrypt,importJWK} from 'jose';

const uid='22222222-2222-4222-8222-222222222222',sid='11111111-1111-4111-8111-111111111111';
const email='account@example.invalid',password='new test password',token='test-recovery-access-token';
const config={url:'https://example.invalid',publishableKey:'sb_publishable_test'};
function provider(mode='normal'){
  const calls:string[]=[];
  const used=new Set<string>();let sequence=0;
  const fake:typeof fetch=async(input,init)=>{
    const url=String(input),b=init?.body?JSON.parse(String(init.body)):{};
    const authorization=new Headers(init?.headers).get('authorization');
    if(url.endsWith('/rpc/tw_c2_issue_challenge'))return Response.json({challenge:'33333333-3333-4333-8333-'+String(++sequence).padStart(12,'0'),expiresAt:new Date(Date.now()+90000).toISOString()});
    if(url.endsWith('/rpc/tw_c2_consume_challenge')){const fresh=!used.has(b.p_id);used.add(b.p_id);return Response.json(fresh);}
    if(url.endsWith('/auth/v1/recover')){
      calls.push('recover');assert.equal(b.email,email);
      return mode==='unknown'?Response.json({error_code:'user_not_found'},{status:400}):mode==='limited'?Response.json({},{status:429}):Response.json({});
    }
    if(url.endsWith('/auth/v1/verify')){
      calls.push('verify');assert.deepEqual(b,{type:'recovery',email,token:'123456'});
      return mode==='invalid'?Response.json({},{status:403}):Response.json({access_token:token,refresh_token:'never-return'});
    }
    assert.equal(authorization,'Bearer '+token);
    if(url.endsWith('/auth/v1/user')&&init?.method==='GET'){
      calls.push('user');return Response.json({id:uid,email:mode==='wrong_email'?'other@example.invalid':email,email_confirmed_at:mode==='unverified'?null:'2026-01-01',is_anonymous:false,factors:mode==='mfa'?[{status:'verified'}]:[]});
    }
    if(url.endsWith('/rpc/tw_c2_session')){
      calls.push('canonical');return Response.json({principal:{principalId:uid},session:{principalId:uid,sessionId:sid,authMethod:mode==='external'?'external_oidc':'native_tala'},identities:[{principalId:uid}]});
    }
    if(url.endsWith('/auth/v1/user')&&init?.method==='PUT'){
      calls.push('update');assert.deepEqual(b,{password});return mode==='ambiguous'?Response.json({},{status:503}):Response.json({id:uid});
    }
    if(url.endsWith('/auth/v1/logout?scope=global')){calls.push('global');return Response.json({}, {status:mode==='logout_failure'?503:200});}
    if(url.endsWith('/auth/v1/logout?scope=local')){calls.push('local');return Response.json({});}
    throw new Error('Unexpected provider call');
  };
  return {fake,calls};
}
test('recovery disabled by default; request is generic and preserves rate limits',async()=>{
  const p=provider(),off=createGateway(config,p.fake);
  await assert.rejects(off.requestRecovery(email),(e:unknown)=>e instanceof ApiError&&e.status===503);
  await assert.rejects(off.resetPassword(email,'123456',password));assert.deepEqual(p.calls,[]);
  for(const mode of ['normal','unknown']){
    const p=provider(mode),g=createGateway({...config,recoveryEnabled:true},p.fake);
    assert.deepEqual(await g.requestRecovery(email),{status:'recovery_requested'});assert.deepEqual(p.calls,['recover']);
  }
  const limited=provider('limited');
  await assert.rejects(createGateway({...config,recoveryEnabled:true},limited.fake).requestRecovery(email),(e:unknown)=>e instanceof ApiError&&e.status===429);
});
test('recovery updates verified native user password, attempts global logout and never exposes session',async()=>{
  const p=provider(),g=createGateway({...config,recoveryEnabled:true},p.fake);
  assert.deepEqual(await g.resetPassword(email,'123456',password),{status:'password_updated',globalSignOutConfirmed:true});
  assert.deepEqual(p.calls,['verify','user','user','canonical','update','global','local']);
});
test('policy and invalid recovery code reject before password update',async()=>{
  const p=provider(),g=createGateway({...config,recoveryEnabled:true},p.fake);
  await assert.rejects(g.resetPassword(email,'123456','short'));assert.deepEqual(p.calls,[]);
  const invalid=provider('invalid');await assert.rejects(createGateway({...config,recoveryEnabled:true},invalid.fake).resetPassword(email,'123456',password),(e:unknown)=>e instanceof ApiError&&e.code==='RECOVERY_FAILED');
  assert.deepEqual(invalid.calls,['verify']);
});
test('mismatched, unverified, MFA or external account cannot be reset by this flow',async()=>{
  for(const mode of ['wrong_email','unverified','mfa','external']){
    const p=provider(mode),g=createGateway({...config,recoveryEnabled:true},p.fake);
    await assert.rejects(g.resetPassword(email,'123456',password));assert.ok(!p.calls.includes('update'));assert.ok(!p.calls.includes('global'));assert.equal(p.calls.at(-1),'local');
  }
});
test('global logout failure is reported separately; uncertain update is never retried',async()=>{
  const p=provider('logout_failure'),g=createGateway({...config,recoveryEnabled:true},p.fake);
  assert.deepEqual(await g.resetPassword(email,'123456',password),{status:'password_updated',globalSignOutConfirmed:false});
  const q=provider('ambiguous'),h=createGateway({...config,recoveryEnabled:true},q.fake);
  await assert.rejects(h.resetPassword(email,'123456',password),(e:unknown)=>e instanceof ApiError&&e.code==='RECOVERY_OUTCOME_UNKNOWN');
  assert.equal(q.calls.filter(x=>x==='update').length,1);assert.ok(q.calls.includes('global'));assert.equal(q.calls.at(-1),'local');
});
test('HTTP recovery requires encrypted purpose-bound one-time envelope and independent feature flag',async()=>{
  const {privateKey}=generateKeyPairSync('rsa',{modulusLength:3072});
  const credentialConfig={privateKeyPem:privateKey.export({type:'pkcs8',format:'pem'}).toString(),keyId:'test',challengeSecret:'a'.repeat(64)};
  for(const enabled of [false,true]){
    const p=provider(),app=createApp({...config,credentialConfig,recoveryEnabled:enabled},p.fake);
    app.listen(0,'127.0.0.1');await once(app,'listening');
    const base='http://127.0.0.1:'+(app.address() as AddressInfo).port+'/api/v1/auth/';
    const post=(path:string,b:unknown)=>fetch(base+path,{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify(b)});
    async function envelope(purpose:string,fields:Record<string,string>={}){
      const c=await (await fetch(base+'encryption-key')).json();
      const key=await importJWK(c.publicKey,'RSA-OAEP-256');
      const encryptedPayload=await new CompactEncrypt(new TextEncoder().encode(JSON.stringify({audience:c.audience,challenge:c.challenge,purpose,email,...fields}))).setProtectedHeader({alg:'RSA-OAEP-256',enc:'A256GCM',kid:'test'}).encrypt(key);
      return {version:1,encryptedPayload};
    }
    try{
      const options=await (await fetch(base+'options')).json();
      assert.equal(Boolean(options.recoveryAvailable),enabled);assert.equal(options.registrationAvailable,false);
      if(!enabled){assert.equal((await post('request-recovery',{})).status,503);continue;}
      assert.equal((await post('request-recovery',{email})).status,400);
      const request=await envelope('request-recovery');
      assert.equal((await post('reset-password',request)).status,400);
      const accepted=await post('request-recovery',request);assert.equal(accepted.status,202);assert.deepEqual(await accepted.json(),{status:'recovery_requested'});
      assert.equal((await post('request-recovery',request)).status,400);
      const reset=await envelope('reset-password',{code:'123456',password});
      const result=await post('reset-password',reset);assert.equal(result.status,200);
      assert.equal(result.headers.get('cache-control'),'no-store');assert.deepEqual(await result.json(),{status:'password_updated',globalSignOutConfirmed:true});
      assert.equal((await post('reset-password',reset)).status,400);assert.equal(p.calls.filter(x=>x==='update').length,1);
    }finally{await new Promise<void>((resolve,reject)=>app.close(e=>e?reject(e):resolve()));}
  }
});
