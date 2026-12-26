import {test} from 'node:test';
import assert from 'node:assert/strict';
import {randomBytes, randomUUID} from 'node:crypto';
import {createGateway} from '../src/http/gateway.ts';
import {serveDevice} from '../src/workers/device-session.mjs';

const origin='https://app.example.test';
const issuer='talaworks://auth';
function fixture(rejectRotation=false){
  const env={TALAWORKS_WORKER_SESSION_REVIEWED:'true',TALAWORKS_DEVICE_KEY:randomBytes(32).toString('hex')};
  const selector=randomUUID(), id=randomUUID(), sessionId=randomUUID(), identityId=randomUUID();
  let rotations=0;
  const revoked:string[]=[];
  const identity={principalId:id,identityId,issuer,providerKind:'native_tala',status:'active'};
  const details={
    principal:{principalId:id,accountState:'active'},
    session:{principalId:id,sessionId,activeIdentityId:identityId,providerIssuer:issuer,authMethod:'native_tala'},
    identities:[identity]
  };
  const provider:typeof fetch=async(input,init)=>{
    const url=String(input);
    if(url.includes('grant_type=refresh_token')){
      assert.equal(JSON.parse(String(init?.body)).refresh_token,'refresh-'+rotations);
      rotations++;
      if(rejectRotation)return Response.json({error:'invalid_grant'},{status:400});
    }
    if(url.includes('/auth/v1/token?'))return Response.json({
      access_token:'access-'+rotations,refresh_token:'refresh-'+rotations,expires_in:3600
    });
    if(url.endsWith('/auth/v1/user'))return Response.json({id,email:'test@example.invalid',email_confirmed_at:'2026-01-01'});
    if(url.endsWith('/rpc/tw_c2_session'))return Response.json(details);
    if(url.endsWith('/logout?scope=local')){
      revoked.push(new Headers(init?.headers).get('authorization')!);
      return Response.json({});
    }
    throw Error('Unexpected provider request');
  };
  const gateway=createGateway({url:'https://provider.example.test',publishableKey:'sb_publishable_test',renewalEnabled:true},provider);
  const credentials={decrypt:async()=>({email:'test@example.invalid',password:'test-password'})};
  async function send(action:string,cookie=''):Promise<Response>{
    const request=new Request('https://api.example.test/api/v1/auth/device/'+action,{
      method:'POST',body:'{}',headers:{origin,cookie,'content-type':'application/json',
        'x-talaworks-contract':'2026-11-30.v1','x-talaworks-device':selector}
    });
    return serveDevice(request,env,origin,{credentials,gateway},action,async()=>'allowed',async()=>({request}));
  }
  // Reproduce the old wire format with a disposable key. No live cookie is used.
  async function oldCookie(version='v1'){
    const name='__Host-tw-'+selector;
    const key=await crypto.subtle.importKey('raw',Buffer.from(env.TALAWORKS_DEVICE_KEY,'hex'),'AES-GCM',false,['encrypt']);
    const iv=randomBytes(12);
    const additionalData=Buffer.from('TalaWorks/device/'+version+':'+origin+':'+name);
    const old={principalId:id,sessionId,refreshToken:'refresh-0',until:Date.now()+60000};
    const bytes=await crypto.subtle.encrypt({name:'AES-GCM',iv,additionalData},key,Buffer.from(JSON.stringify(old)));
    return name+'='+Buffer.concat([iv,Buffer.from(bytes)]).toString('base64');
  }
  return {send,details,identity,revoked,oldCookie,rotations:()=>rotations};
}
function cookie(res:Response){
  assert.equal(res.status,200);
  const header=res.headers.get('set-cookie')!;
  assert.match(header,/HttpOnly; Secure; SameSite=Strict/);
  assert.doesNotMatch(header,/max-age|expires=/i);
  return header.split(';')[0];
}
async function denied(res:Response){
  assert.equal(res.status,401);
  assert.equal(res.headers.get('cache-control'),'no-store');
  assert.match(res.headers.get('set-cookie')!,/Max-Age=0;/);
  assert.deepEqual(await res.json(),{error:'SIGN_IN_REQUIRED'});
}

test('device rotation works before and after access expiry without exposing the refresh token',async t=>{
  t.mock.timers.enable({apis:['Date'],now:Date.UTC(2026,11,20)});
  const f=fixture();
  const login=await f.send('sign-in');
  const first=cookie(login);
  assert.equal('refreshToken' in await login.json(),false);
  t.mock.timers.tick(3600000-30000);
  const renewal=await f.send('refresh',first);
  const second=cookie(renewal);
  assert.notEqual(first,second);
  const body=await renewal.json();
  assert.equal(body.expiresIn,3600);
  assert.equal(body.renewalVersion,2);
  assert.equal('refreshToken' in body,false);
  t.mock.timers.tick(24*3600000);
  const afterSleep=await f.send('refresh',second);
  assert.notEqual(cookie(afterSleep),second);
  const restored=await afterSleep.json();
  assert.equal(restored.accessToken,'access-2');
  assert.equal('refreshToken' in restored,false);
  assert.equal(f.rotations(),2);
  assert.deepEqual(f.revoked,[]);
});

test('an expired access token and a revoked provider session force fresh sign-in',async t=>{
  t.mock.timers.enable({apis:['Date'],now:Date.UTC(2026,11,20)});
  const f=fixture(true);
  const first=cookie(await f.send('sign-in'));
  t.mock.timers.tick(24*3600000);
  await denied(await f.send('refresh',first));
  assert.equal(f.rotations(),1);
  assert.deepEqual(f.revoked,[]);
});

test('a cookie without the original identity and issuer expires before provider contact',async()=>{
  const f=fixture();
  await denied(await f.send('refresh',await f.oldCookie()));
  await denied(await f.send('refresh',await f.oldCookie('v2')));
  assert.equal(f.rotations(),0);
  assert.deepEqual(f.revoked,[]);
});

test('a different active identity or issuer cannot take over an existing device session',async()=>{
  for(const field of ['identity','issuer']){
    const f=fixture();
    const first=cookie(await f.send('sign-in'));
    if(field==='identity')f.identity.identityId=f.details.session.activeIdentityId=randomUUID();
    else f.identity.issuer=f.details.session.providerIssuer='https://other.example.test';
    await denied(await f.send('refresh',first));
    assert.equal(f.rotations(),1);
    assert.deepEqual(f.revoked,['Bearer access-1']);
  }
});

test('invalid account or identity records cannot produce a saved sign-in',async()=>{
  for(const mode of ['suspended','revoked','duplicate','missing','wrong-owner','external']){
    const f=fixture();
    if(mode==='suspended')f.details.principal.accountState='suspended';
    if(mode==='revoked')f.identity.status='revoked';
    if(mode==='duplicate')f.details.identities.push({...f.identity});
    if(mode==='missing')f.details.session.activeIdentityId='';
    if(mode==='wrong-owner')f.identity.principalId=randomUUID();
    if(mode==='external')f.identity.providerKind='external_oidc';
    const result=await f.send('sign-in');
    assert.equal(result.status,503);
    assert.equal(result.headers.has('set-cookie'),false);
    assert.deepEqual(await result.json(),{error:'SERVICE_UNAVAILABLE'});
    assert.deepEqual(f.revoked,['Bearer access-0']);
  }
});
