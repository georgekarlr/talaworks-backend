import test from 'node:test';
import assert from 'node:assert/strict';
import {randomUUID as id} from 'node:crypto';
import {firstPartyApplication,nativeAccount} from '../src/bridge/first-party.ts';
import {createManagement,nativeVersion} from '../src/bridge/management.ts';
import {keypair,partnerFixture} from './partner-fixture.ts';

const origin='https://api.invalid',site='https://site.invalid',principalId=id(),sessionId=id(),identityId=id();
const integrationId=id(),organizationId=id(),groupId=id(),owner=id();
const signal=new AbortController().signal;
const source=async()=>'Bearer native-fixture';
function account(time:number){
  return {principal:{principalId,accountState:'active'},
    session:{principalId,sessionId,authMethod:'native_tala',providerIssuer:'talaworks://auth',
      authenticatedAt:new Date(time).toISOString(),activeIdentityId:identityId},
    identities:[{principalId,identityId,verifiedAt:new Date(time).toISOString(),providerKind:'native_tala',status:'active',issuer:'talaworks://auth',subject:principalId}]};
}

test('only the exact native identity can sign in, without email matching or credential forwarding',async()=>{
  const good=account(Date.now());
  const verify=(body:unknown)=>nativeAccount(origin,async()=>Response.json(body))('Bearer native',signal);
  assert.equal((await verify(good)).principalId,principalId);
  for(const bad of [
    {...good,principal:{...good.principal,accountState:'locked'}},
    {...good,session:{...good.session,authMethod:'external_oidc'}},
    {...good,session:{...good.session,principalId:id()}},
    {...good,identities:[...good.identities,...good.identities]},
    {...good,identities:[{...good.identities[0],subject:id()}]},
    {...good,identities:[{...good.identities[0],status:'revoked'}]}
  ])await assert.rejects(verify(bad));
  await assert.rejects(nativeAccount(origin,async()=>Response.redirect(site))('Bearer test',signal));
  assert.throws(()=>nativeAccount(origin+'/other',fetch));
});

test('first-party apps require registration, fresh consent, an owner grant and a continuing native session',async t=>{
  const r=await partnerFixture(async()=>{throw Error('Unexpected application read');});
  t.after(()=>r.db.close());
  let body=account(r.now());
  let valid=true;
  const app=await firstPartyApplication({apiOrigin:origin,site,access:r.access,issuer:await keypair(),client:await keypair(),
    integrationId,organizationId,groupId,name:'Records desk',groupName:'Records',role:'applicant',permissions:['read','submit'],
    native:async req=>{
      assert.equal(req.url,origin+'/api/v1/auth/session');
      assert.equal(req.redirect,'manual');
      assert.equal(req.headers.get('authorization'),await source());
      return valid?Response.json(body):new Response(null,{status:401});
    }});
  const send:typeof r.api=req=>{
    assert.notEqual(req.headers.get('authorization'),'Bearer native-fixture');
    return r.api(req);
  };
  const manage=createManagement({db:r.db,access:r.access,partners:[app.partner],owner:async()=>owner,
    person:async()=>({name:'Applicant',eligible:true})});
  async function admin(action:string,params={}){
    const response=await manage(new Request(origin,{method:'POST',
      headers:{authorization:'Bearer owner','x-talaworks-contract':nativeVersion,'content-type':'application/json'},
      body:JSON.stringify({action,expectedActor:owner,...params})}),organizationId);
    assert.equal(response.status,200);
    return (await response.json()).clients[0];
  }
  const {revision}=await admin('list');
  const keys={client:integrationId,confirm:true,revision};
  const consent={integrationId,principalId,sessionId,confirm:true as const};
  await assert.rejects(app.requestAccess(source,signal,consent));
  await admin('register',keys);
  body=account(r.now()-60001);
  await assert.rejects(app.requestAccess(source,signal,consent));
  body=account(r.now());
  await assert.rejects(app.requestAccess(source,signal,{...consent,sessionId:id()}));
  r.state.consent=false;
  await assert.rejects(app.requestAccess(source,signal,consent));
  r.state.consent=true;
  assert.deepEqual(await app.requestAccess(source,signal,consent),{status:'pending'});
  await assert.rejects(app.connect(source,send,signal));
  const enrollment=(await admin('list')).roster[0].id;
  await admin('grant',{...keys,enrollment,minutes:60,permissions:['read']});
  const current=await app.connect(source,send,signal);
  assert.deepEqual((await (await current.request('/session',{signal})).json()).permissions,['read']);
  body.session.sessionId=id();
  await assert.rejects(current.request('/session',{signal}));
  body=account(r.now());
  await assert.rejects(current.request('/session',{signal}));
  const second=await app.connect(source,send,signal);
  valid=false;
  await assert.rejects(second.request('/session',{signal}));
  assert.equal((await r.db.query('SELECT * FROM talabridge.sessions')).rows.length,0);
  valid=true;
  const last=await app.connect(source,send,signal);
  await admin('revoke_client',keys);
  assert.equal((await last.request('/session',{signal})).status,401);
  await last.close();
  await assert.rejects(app.connect(source,send,signal));
});
