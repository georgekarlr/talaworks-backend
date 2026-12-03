import test from 'node:test';
import assert from 'node:assert/strict';
import { createGateway, ApiError } from '../src/http/gateway.ts';

const token = 'test-provider-access-token';
const uid = '22222222-2222-4222-8222-222222222222';
const session = {principal:{principalId:uid},session:{principalId:uid},identities:[{principalId:uid}]};

test('failed canonical sign-in revokes provider session without exposing tokens', async () => {
  for (const scenario of ['unverified', 'bootstrap_unavailable', 'mismatch', 'invalid_expiry', 'cleanup_unavailable'] as const) {
    let logout = 0;
    const fake: typeof fetch = async (input, init) => {
      const url = String(input);
      if (url.includes('/auth/v1/token?')) return Response.json({access_token:token,expires_in:scenario==='invalid_expiry'?0:3600});
      if (url.endsWith('/auth/v1/user')) return Response.json({id:uid,email:'test@example.invalid',email_confirmed_at:scenario==='unverified'?null:'2026-01-01',is_anonymous:false});
      if (url.endsWith('/rpc/tw_c2_session')) {
        if (scenario==='bootstrap_unavailable' || scenario==='cleanup_unavailable') return Response.json({}, {status:503});
        return Response.json(scenario==='mismatch'?{...session,principal:{principalId:'wrong'}}:session);
      }
      if (url.endsWith('/auth/v1/logout?scope=local')) {
        logout++;
        assert.equal(new Headers(init?.headers).get('authorization'),'Bearer '+token);
        return Response.json({}, {status:scenario==='cleanup_unavailable'?503:200});
      }
      throw new Error('Unexpected provider endpoint');
    };
    const gateway = createGateway({url:'https://example.invalid',publishableKey:'sb_publishable_test'},fake);
    await assert.rejects(gateway.signIn('test@example.invalid','test password'),(e:unknown)=>e instanceof ApiError && e.code===(scenario==='unverified'?'VERIFIED_ACCOUNT_REQUIRED':'SERVICE_UNAVAILABLE'));
    assert.equal(logout,1,scenario);
  }
});

test('successful canonical sign-in preserves provider session and excludes refresh token', async () => {
  let logout = 0;
  const fake: typeof fetch = async input => {
    const url = String(input);
    if (url.includes('/auth/v1/token?')) return Response.json({access_token:token,refresh_token:'test-refresh',expires_in:3600});
    if (url.endsWith('/auth/v1/user')) return Response.json({id:uid,email:'test@example.invalid',email_confirmed_at:'2026-01-01',is_anonymous:false});
    if (url.endsWith('/rpc/tw_c2_session')) return Response.json(session);
    if (url.endsWith('/auth/v1/logout?scope=local')) { logout++; return Response.json({}); }
    throw new Error('Unexpected provider endpoint');
  };
  const gateway = createGateway({url:'https://example.invalid',publishableKey:'sb_publishable_test'},fake);
  const result = await gateway.signIn('test@example.invalid','test password');
  assert.equal(result.accessToken,token);
  assert.equal(result.principal.principalId,uid);
  assert.equal('refreshToken' in result,false);
  assert.equal('refresh_token' in result,false);
  assert.equal(logout,0);
});
