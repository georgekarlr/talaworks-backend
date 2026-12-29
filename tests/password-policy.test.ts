import test from 'node:test';
import assert from 'node:assert/strict';
import {ApiError, createGateway} from '../src/http/gateway.ts';

const accepted = ['a'.repeat(8), 'a'.repeat(12), 'a'.repeat(72), 'é'.repeat(36), '🌊'.repeat(8), '🌊'.repeat(18)];
const rejected = ['', 'a'.repeat(7), '🌊'.repeat(7), 'a'.repeat(73), 'é'.repeat(36)+'a', '🌊'.repeat(19)];
const email='fixture@example.invalid';
function setup() {
  const calls:string[]=[];
  const gateway=createGateway({
    url:'https://example.invalid',publishableKey:'sb_publishable_fixture',
    registrationEnabled:true,recoveryEnabled:true,
  },async url=>{
    const path=new URL(String(url)).pathname;
    calls.push(path);
    if(path==='/auth/v1/signup') return Response.json({id:'fixture'});
    if(path==='/auth/v1/verify') return Response.json({access_token:'fixture'});
    if(path==='/auth/v1/user') return Response.json({id:'fixture',email,email_confirmed_at:'2026-12-29'});
    if(path==='/rest/v1/rpc/tw_c2_session') return Response.json({
      principal:{principalId:'fixture'},session:{principalId:'fixture',authMethod:'native_tala'},identities:[{}],
    });
    if(path==='/auth/v1/logout') return Response.json({});
    return Response.json({},{status:400});
  });
  return {gateway,calls};
}

test('registration and recovery accept the same character and byte boundaries',async()=>{
  const {gateway}=setup();
  for(const value of accepted){
    assert.equal((await gateway.register(email,value)).status,'verification_required');
    assert.equal((await gateway.resetPassword(email,'12345678',value)).status,'password_updated');
  }
});
test('reject before creating an account or consuming a recovery code',async()=>{
  const {gateway,calls}=setup();
  const policy=(e:unknown)=>e instanceof ApiError && e.code==='PASSWORD_POLICY' && e.status===400;
  for(const value of rejected){
    await assert.rejects(gateway.register(email,value),policy);
    await assert.rejects(gateway.resetPassword(email,'12345678',value),policy);
  }
  assert.deepEqual(calls,[]);
});
test('sign-in still delegates existing credentials to the provider',async()=>{
  const {gateway,calls}=setup();
  await assert.rejects(gateway.signIn(email,'short'));
  assert.deepEqual(calls,['/auth/v1/token']);
});
