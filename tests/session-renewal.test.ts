import test from 'node:test';
import assert from 'node:assert/strict';
import { createGateway, ApiError } from '../src/http/gateway.ts';
import { createApp } from '../src/http/app.ts';
import { once } from 'node:events';
import type { AddressInfo } from 'node:net';
import { generateKeyPairSync } from 'node:crypto';

const uid='22222222-2222-4222-8222-222222222222';
const sid='11111111-1111-4111-8111-111111111111';
const oldAccess='test-old-access-token-0000', newAccess='test-new-access-token-0000';
const oldRefresh='test-old-refresh', newRefresh='test-new-refresh';
const config={url:'https://example.invalid',publishableKey:'sb_publishable_test'};
function provider(scenario='normal') {
  let rotations=0, logouts=0;
  let release!:()=>void;
  let entered!:()=>void;
  const waiting=new Promise<void>(resolve=>{entered=resolve});
  const gate=new Promise<void>(resolve=>{release=resolve});
  const fake:typeof fetch=async(input,init)=>{
    const url=String(input), body=init?.body?JSON.parse(String(init.body)):{};
    const token=new Headers(init?.headers).get('authorization')?.slice(7);
    if(url.includes('grant_type=password')) return Response.json({access_token:oldAccess,refresh_token:oldRefresh,expires_in:3600});
    if(url.includes('grant_type=refresh_token')) {
      rotations++;assert.equal(body.refresh_token,oldRefresh);assert.equal(token,undefined);
      if(scenario==='concurrent'){entered();await gate;}
      if(scenario==='rejected')return Response.json({}, {status:400});
      if(scenario==='unavailable')return Response.json({}, {status:503});
      return Response.json({access_token:newAccess,refresh_token:scenario==='unchanged'?oldRefresh:newRefresh,expires_in:3600});
    }
    if(url.endsWith('/auth/v1/user')) {
      if(scenario==='expired'&&token===oldAccess)return Response.json({}, {status:401});
      return Response.json({id:token===newAccess&&scenario==='wrong_principal'?'other-user':uid,email:'test@example.invalid',email_confirmed_at:'2026-01-01'});
    }
    if(url.endsWith('/rpc/tw_c2_session')) {
      if(scenario==='revoked'&&token===oldAccess)return Response.json({code:'42501'}, {status:403});
      const id=token===newAccess&&scenario==='wrong_principal'?'other-user':uid;
      const identityId=token===newAccess&&scenario==='wrong_identity'?'other':'native';
      const issuer=token===newAccess&&scenario==='wrong_issuer'?'other':'talaworks://auth';
      return Response.json({principal:{principalId:id,accountState:'active'},
        session:{principalId:id,sessionId:token===newAccess&&scenario==='wrong_session'?'other-session':sid,
          authMethod:'native_tala',activeIdentityId:identityId,providerIssuer:issuer},
        identities:[{principalId:id,identityId,issuer,providerKind:'native_tala',status:'active'}]});
    }
    if(url.endsWith('/auth/v1/logout?scope=local')){logouts++;return Response.json({});}
    throw new Error('Unexpected provider endpoint');
  };
  return {fake,waiting,release,rotations:()=>rotations,logouts:()=>logouts};
}
test('renewal is disabled by default and sign-in requires explicit negotiation',async()=>{
  const p=provider();
  const off=createGateway(config,p.fake);
  assert.equal('refreshToken' in await off.signIn('test@example.invalid','password',true),false);
  await assert.rejects(off.refresh(oldAccess,oldRefresh), (e:unknown)=>e instanceof ApiError&&e.status===503);
  const on=createGateway({...config,renewalEnabled:true},p.fake);
  assert.equal('refreshToken' in await on.signIn('test@example.invalid','password'),false);
  const login=await on.signIn('test@example.invalid','password',true);
  assert.equal(login.refreshToken,oldRefresh);assert.equal(login.renewalVersion,1);
  const renewed=await on.refresh(oldAccess,oldRefresh);
  assert.equal(renewed.accessToken,newAccess);assert.equal(renewed.refreshToken,newRefresh);
  assert.equal(renewed.session.sessionId,sid);assert.equal(p.rotations(),1);
});
test('expired or revoked original sessions and malformed tokens do not rotate',async()=>{
  for(const scenario of ['expired','revoked','normal']){
    const p=provider(scenario),g=createGateway({...config,renewalEnabled:true},p.fake);
    await assert.rejects(g.refresh(oldAccess,scenario==='normal'?'invalid token':oldRefresh));
    assert.equal(p.rotations(),0);
  }
});
test('mismatched identities/sessions and nonrotating tokens fail closed with cleanup',async()=>{
  for(const scenario of ['wrong_principal','wrong_session','wrong_identity','wrong_issuer','unchanged']){
    const p=provider(scenario),g=createGateway({...config,renewalEnabled:true},p.fake);
    await assert.rejects(g.refresh(oldAccess,oldRefresh),(e:unknown)=>e instanceof ApiError&&e.status===401);
    assert.equal(p.logouts(),1);
  }
});
test('provider rejection or ambiguous transport failure is not retried',async()=>{
  for(const scenario of ['rejected','unavailable']){
    const p=provider(scenario),g=createGateway({...config,renewalEnabled:true},p.fake);
    await assert.rejects(g.refresh(oldAccess,oldRefresh),(e:unknown)=>e instanceof ApiError&&e.status===(scenario==='rejected'?401:503));
    assert.equal(p.rotations(),1);
  }
});
test('one in-flight refresh per canonical session in a gateway instance',async()=>{
  const p=provider('concurrent'),g=createGateway({...config,renewalEnabled:true},p.fake);
  const first=g.refresh(oldAccess,oldRefresh);
  await p.waiting;
  try{await assert.rejects(g.refresh(oldAccess,oldRefresh),(e:unknown)=>e instanceof ApiError&&e.status===409);assert.equal(p.rotations(),1);}
  finally{p.release();await first;}
});
test('HTTP renewal route is opt-in, strictly shaped, and noncacheable',async()=>{
  const {privateKey}=generateKeyPairSync('rsa',{modulusLength:3072});
  const credentials={privateKeyPem:privateKey.export({type:'pkcs8',format:'pem'}).toString(),keyId:'test',challengeSecret:'a'.repeat(64)};
  for(const enabled of [false,true]){
    const p=provider(),app=createApp({...config,credentialConfig:credentials,renewalEnabled:enabled},p.fake);
    app.listen(0,'127.0.0.1');await once(app,'listening');
    const base='http://127.0.0.1:'+(app.address() as AddressInfo).port;
    const post=(body:unknown,negotiate=true,auth=true)=>fetch(base+'/api/v1/auth/refresh',{method:'POST',headers:{'content-type':'application/json',...(negotiate?{'x-talaworks-session-renewal':'1'}:{}),...(auth?{authorization:'Bearer '+oldAccess}:{})},body:JSON.stringify(body)});
    try{
      if(!enabled){assert.equal((await post({refreshToken:oldRefresh})).status,503);continue;}
      assert.equal((await post({refreshToken:oldRefresh},false)).status,400);
      assert.equal((await post({refreshToken:oldRefresh},true,false)).status,401);
      assert.equal((await post({refreshToken:oldRefresh,principalId:uid})).status,400);
      const res=await post({refreshToken:oldRefresh});
      assert.equal(res.status,200);assert.equal(res.headers.get('cache-control'),'no-store');
      assert.equal((await res.json()).refreshToken,newRefresh);assert.equal(p.rotations(),1);
    }finally{await new Promise<void>((resolve,reject)=>app.close(e=>e?reject(e):resolve()));}
  }
});
