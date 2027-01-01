import test from 'node:test';
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {generateKeyPair} from 'jose';
import {partnerFixture} from './partner-fixture.ts';
import {providerFixture} from './bridge-provider-fixture.mjs';
import {openProvider} from '../src/bridge/provider.ts';

const registry=await partnerFixture(async()=>assert.fail());
const scope={organizationId:randomUUID(),groupId:randomUUID()};
const fixture=await providerFixture(registry,scope,'applicant',['read'],'verified-person');
const {authority,config,callback,provider,finish}=fixture;
test.after(async()=>{await fixture.close();await registry.db.close();});

test('discovery must match the operator-approved issuer and all three HTTPS endpoints',async()=>{
  for(const patch of [{issuer:'https://elsewhere.invalid/'},{token_endpoint:'https://elsewhere.invalid/token'},
    {authorization_endpoint:'https://elsewhere.invalid/'},{jwks_uri:'https://elsewhere.invalid/keys'},
    {code_challenge_methods_supported:['plain']},{id_token_signing_alg_values_supported:['none']}]){
    authority.metadata=patch;
    await assert.rejects(openProvider(config));
  }
  authority.metadata={};
  await assert.rejects(openProvider({...config,endpoints:{...config.endpoints,token:'http://example.invalid/token'}}));
  await assert.rejects(openProvider({...config,client:{...config.client,audience:'https://elsewhere.invalid/'}}));
});

test('callback binds the browser, exact redirect, one-use state, deployment, lifetime and purpose',async()=>{
  const key=randomUUID(),url=await callback(key);
  const count=authority.exchanges;
  for(const other of [url+'&state=other',url+'&code=other',url+'&iss=https://elsewhere.invalid/',
    url.replace('/complete','/elsewhere'),url.replace('portal.invalid','another.invalid')])
    await assert.rejects(provider.finish(key,other));
  await assert.rejects(provider.finish(randomUUID(),url));
  assert.equal(authority.exchanges,count);
  const pair=await Promise.allSettled([provider.finish(key,url),provider.finish(key,url)]);
  assert.equal(pair.filter(r=>r.status==='fulfilled').length,1);
  assert.equal(authority.exchanges,count+1);
  const later=await callback(key);
  registry.state.time+=300001;
  await assert.rejects(provider.finish(key,later));
  await registry.access.admin.prune();
  assert.equal((await registry.db.query('select * from talabridge.oidc_flows')).rows.length,0);
});

test('invalid issuer, audience, tenant, nonce, subject and stale authentication never create a link',async()=>{
  const at=registry.seconds();
  for(const patch of [{iss:'https://wrong.invalid/'},{aud:'another-client'},{azp:'foreign'},{tid:'elsewhere'},
    {nonce:randomUUID()},{sub:''},{iat:at+30},{auth_time:at-61},{exp:at}]){
    authority.claims=patch;
    await assert.rejects(finish(randomUUID()));
  }
  authority.claims={};
  registry.state.consent=false;
  await assert.rejects(finish(randomUUID()));
  registry.state.consent=true;
  assert.equal((await registry.db.query('select * from talabridge.links')).rows.length,0);
});

test('key rotation, fresh native consent, approved delegation and revocation during sign-in',async()=>{
  await assert.rejects(fixture.connect());
  await fixture.enroll(randomUUID());
  authority.keys=await generateKeyPair('ES256');
  authority.kid=randomUUID();
  const portal=await fixture.connect();
  const profile=await portal.request('/session',{signal:new AbortController().signal});
  assert.equal((await profile.json()).groupId,scope.groupId);
  const binding=randomUUID(),pending=await callback(binding);
  await registry.access.admin.revokeClient(config.client.integrationId);
  await assert.rejects(provider.finish(binding,pending));
  await assert.rejects(provider.begin(binding));
  assert.equal((await portal.request('/session',{signal:new AbortController().signal})).status,401);
});
