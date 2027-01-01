import assert from 'node:assert/strict';
import {randomUUID as id} from 'node:crypto';
import {once} from 'node:events';
import {readFileSync} from 'node:fs';
import test from 'node:test';
import {PGlite} from '@electric-sql/pglite';
import {createAccess} from '../src/bridge/access.ts';
import {createApp} from '../src/http/app.ts';
import {nativeConfirmations,reviewDetails,type LinkReview} from '../src/bridge/confirmation.ts';
import {createLoginRoutes} from '../src/bridge/host.ts';
import {approvedPartner,nativeVersion} from '../src/bridge/management.ts';
import {base,partnerFixture} from './partner-fixture.ts';
import {providerFixture} from './bridge-provider-fixture.mjs';

const origin='https://native.invalid',portal='https://portal.invalid',reviewURL=portal+'/confirm';
const principalId=id(),sessionId=id(),accessToken=id(),binding=id();
const session={binding,principalId};
const scope={organizationId:id(),groupId:id()};
const decision=(review:{id:string})=>({reviewId:review.id,confirmed:true,accessToken,sessionId});

// Use the native HTTP session route and identity migration in a second database.
// Only the provider user check and RPC transport are synthetic.
async function nativeFixture(now:()=>number){
  const db=new PGlite();
  await db.exec(`
    CREATE ROLE anon; CREATE ROLE authenticated; CREATE SCHEMA auth;
    CREATE TABLE auth.users(id uuid PRIMARY KEY,email text,email_confirmed_at timestamptz,
      banned_until timestamptz,is_anonymous boolean DEFAULT false);
    CREATE TABLE auth.sessions(id uuid PRIMARY KEY,user_id uuid,created_at timestamptz,not_after timestamptz);
    CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql AS $$ SELECT current_setting('test.actor')::uuid $$;
    CREATE FUNCTION auth.jwt() RETURNS jsonb LANGUAGE sql AS $$
      SELECT jsonb_build_object('session_id',current_setting('test.session')) $$;
  `);
  await db.exec(readFileSync(new URL('../docs/sql/c2-identity.sql',import.meta.url),'utf8'));
  const email='same@example.invalid';
  await db.query('INSERT INTO auth.users(id,email,email_confirmed_at) VALUES($1,$2,$3)',
    [principalId,email,new Date(now()-100000)]);
  await db.query('INSERT INTO auth.sessions VALUES($1,$2,$3)',[sessionId,principalId,new Date(now())]);
  const app=createApp({url:'https://auth.invalid',publishableKey:'sb_publishable_test'},async(url,init)=>{
    if(new Headers(init?.headers).get('authorization')!=='Bearer '+accessToken)
      return Response.json({},{status:401});
    if(String(url).endsWith('/auth/v1/user'))return Response.json({id:principalId,email,email_confirmed_at:'2026-01-01'});
    assert.equal(String(url),'https://auth.invalid/rest/v1/rpc/tw_c2_session');
    return db.transaction(async tx=>{
      await tx.query("SELECT set_config('test.actor',$1,true),set_config('test.session',$2,true)",[principalId,sessionId]);
      await tx.exec('SET LOCAL ROLE authenticated');
      const {rows}=await tx.query('SELECT public.tw_c2_session() AS data');
      return Response.json(rows[0].data);
    }).catch(()=>Response.json({code:'42501'},{status:403}));
  });
  app.listen(0,'127.0.0.1');await once(app,'listening');
  const address=app.address();
  assert.ok(address&&typeof address==='object');
  let reads=0;
  async function send(request:Request){
    reads++;
    assert.equal(request.url,origin+'/api/v1/auth/session');
    assert.equal(request.method,'GET');
    assert.equal(request.headers.get('x-talaworks-contract'),nativeVersion);
    assert.equal(request.headers.get('cookie'),null);
    assert.equal(request.cache,'no-store');
    assert.equal(request.redirect,'manual');
    assert.equal(request.credentials,'omit');
    return fetch('http://127.0.0.1:'+address.port+'/api/v1/auth/session',{
      headers:request.headers,redirect:'manual',signal:request.signal});
  }
  return {db,send,reads:()=>reads,async close(){app.close();app.closeAllConnections();await db.close();}};
}

const registry=await partnerFixture(async()=>assert.fail());
const {db,now}=registry;
test.after(()=>db.close());
const native=await nativeFixture(now);
test.after(()=>native.close());
const changes=nativeConfirmations({origin,base,db,now,send:native.send});
const f=await providerFixture(registry,scope,'applicant',['read'],'citizen',registry.api,true);
test.after(()=>f.close());
const partner=await approvedPartner('Records','Requests',f.config);
await f.provider.register();
const {integrationId}=partner.registration;
const rows=async(sql:string)=>(await db.query(sql)).rows;
async function reviewLink(){
  let stored:LinkReview|undefined;
  const routes=createLoginRoutes({partner,returnUrl:portal+'/home',session:async()=>session,
    signedIn:async()=>assert.fail(),review:{url:reviewURL,save:async(_,value)=>{stored=value;}}});
  const callback=await f.callback(binding,principalId);
  const response=await routes(new Request(callback));
  assert.equal(response.status,303);
  assert.equal(response.headers.get('location'),reviewURL);
  assert.match(response.headers.get('cache-control')!,/no-store/);
  assert.equal(await response.text(),'');
  assert.equal((await routes(new Request(callback))).status,401);
  assert.ok(stored);
  return stored as LinkReview;
}

test('the callback separates sign-in from review and rejects a changed principal or destination',async()=>{
  let signedIn=false;
  const options={partner,returnUrl:portal+'/home',session:async()=>({...session,principalId:id()}),
    signedIn:async()=>{signedIn=true;},review:{url:reviewURL,save:async()=>assert.fail()}};
  for(const url of ['https://wrong.invalid/confirm',reviewURL+'?proof=1',partner.registration.redirectUri])
    assert.throws(()=>createLoginRoutes({...options,review:{...options.review,url}}));
  const routes=createLoginRoutes(options);
  assert.equal((await routes(new Request(await f.callback(binding,principalId)))).status,403);
  assert.equal(signedIn,false);
  const login=await routes(new Request(await f.callback(binding)));
  assert.equal(login.headers.get('location'),options.returnUrl);
  assert.equal(signedIn,true);
});

test('cancel, account or session changes, a different subject, client or expired review cannot enroll',async()=>{
  const review=await reviewLink(),ok=decision(review),count=native.reads();
  assert.deepEqual(reviewDetails(review),{operation:'link',reviewId:review.id,issuer:partner.registration.issuer,
    tenant:'office',subjectHint:'itizen',integrationId,...scope,role:'applicant',permissions:['read'],expiresAt:review.expiresAt});
  assert.deepEqual(await rows('SELECT id FROM talabridge.links'),[]);
  for(const other of [{...session,principalId:id()},{...session,binding:id()}])
    await assert.rejects(changes.confirm(other,review,ok));
  for(const patch of [{reviewId:id()},{confirmed:false}])
    await assert.rejects(changes.confirm(session,review,{...ok,...patch}));
  for(const patch of [{subject:'same@example.invalid'},{tenant:'other'},{expiresAt:now()},
    {registration:{...review.registration,groupId:id()}}])
    await assert.rejects(changes.confirm(session,{...review,...patch},ok));
  assert.equal(native.reads(),count);
  await assert.rejects(changes.confirm(session,review,{...ok,accessToken:id()}));
  await assert.rejects(changes.confirm(session,review,{...ok,sessionId:id()}));
  assert.deepEqual(await rows('SELECT id FROM talabridge.enrollments'),[]);
  assert.deepEqual(await rows('SELECT id FROM talabridge.identity_log'),[]);
});

test('renewal cannot make an old session fresh, and ambiguous or external methods do not qualify',async()=>{
  const review=await reviewLink();
  for(const age of [60001,-1]){
    await native.db.query('UPDATE auth.sessions SET created_at=$1',[new Date(now()-age)]);
    await assert.rejects(changes.confirm(session,review,decision(review)),/denied/);
  }
  await native.db.query('UPDATE auth.sessions SET created_at=$1',[new Date(now())]);
  const identityId=id();
  const method={identityId,principalId,providerKind:'native_tala',status:'active',issuer:'talaworks://auth',
    verifiedAt:new Date(now()).toISOString(),subject:principalId};
  const value={principal:{principalId,accountState:'active'},identities:[method],session:{
    sessionId,principalId,authMethod:'native_tala',providerIssuer:method.issuer,activeIdentityId:identityId,
    authenticatedAt:new Date(now()).toISOString()}};
  for(const response of [Response.redirect(origin+'/other'),Response.json({},{status:503}),
    ...[[],[method,method],[{...method,subject:id()}],[{...method,verifiedAt:null}],
      [{...method,status:'revoked'}],[{...method,providerKind:'external_oidc'}]]
      .map(identities=>Response.json({...value,identities}))]){
    const service=nativeConfirmations({origin,base,db,now,send:async()=>response});
    await assert.rejects(service.confirm(session,review,decision(review)),/denied/);
  }
  assert.deepEqual(await rows('SELECT id FROM talabridge.links'),[]);
});

test('one approval persists one enrollment, a missing native method blocks unlink, and audit failure rolls back',async()=>{
  const review=await reviewLink();
  const approve=()=>changes.confirm(session,review,decision(review));
  await db.exec("ALTER TABLE talabridge.identity_log ADD CONSTRAINT fail_audit CHECK(action<>'enroll')");
  await assert.rejects(approve(),/fail_audit/);
  assert.deepEqual(await rows('SELECT id FROM talabridge.links'),[]);
  assert.deepEqual(await rows('SELECT id FROM talabridge.identity_log'),[]);
  assert.deepEqual(await rows('SELECT digest FROM talabridge.proofs'),[]);
  await db.exec('ALTER TABLE talabridge.identity_log DROP CONSTRAINT fail_audit');
  const closed=createAccess(db,base,undefined,now);
  await assert.rejects(closed.admin.link(integrationId,principalId,review.handoff,true),/denied/);
  const attempts=await Promise.allSettled([approve(),approve()]);
  assert.equal(attempts.filter(r=>r.status==='fulfilled').length,1);
  const [{id:link}]=await rows('SELECT id FROM talabridge.links');
  assert.equal(typeof link,'string');
  assert.deepEqual(await rows('SELECT identity_id,grant_id FROM talabridge.enrollments'),
    [{identity_id:link,grant_id:null}]);
  await assert.rejects(f.connect());
  await registry.access.admin.grant(integrationId,String(link),['read'],now()+60000);
  const other=id();
  await registry.access.admin.register({...partner.registration,groupId:id(),integrationId:other,role:'staff'});
  const secondary=await registry.access.admin.grant(other,String(link),['read'],now()+60000);
  assert.ok(await registry.access.current(secondary));
  const client=await f.connect();
  const status=async()=> (await client.request('/session',{signal:new AbortController().signal})).status;
  assert.equal(await status(),200);
  await assert.rejects(closed.admin.unlink(String(link)),/denied/);
  await assert.rejects(changes.reviewUnlink({...session,principalId:id()},String(link)));
  const unlink=await changes.reviewUnlink(session,String(link));
  assert.deepEqual(reviewDetails(unlink),{operation:'unlink',reviewId:unlink.id,issuer:partner.registration.issuer,
    tenant:'office',subjectHint:'itizen',expiresAt:unlink.expiresAt});
  const remove=()=>changes.confirm(session,unlink,decision(unlink));
  await assert.rejects(changes.confirm(session,unlink,decision(review)));
  await native.db.exec("UPDATE tw_identity.identities SET status='revoked'");
  await assert.rejects(remove(),/denied/);
  await native.db.exec("UPDATE tw_identity.identities SET status='active'; UPDATE tw_identity.principals SET state='locked'");
  await assert.rejects(remove(),/denied/);
  await native.db.exec("UPDATE tw_identity.principals SET state='active'");
  await db.exec("ALTER TABLE talabridge.identity_log ADD CONSTRAINT fail_audit CHECK(action<>'unlink')");
  await assert.rejects(remove(),/fail_audit/);
  assert.equal(await status(),200);
  await db.exec('ALTER TABLE talabridge.identity_log DROP CONSTRAINT fail_audit');
  const removals=await Promise.allSettled([remove(),remove()]);
  assert.equal(removals.filter(r=>r.status==='fulfilled').length,1);
  assert.equal(await status(),401);
  await assert.rejects(f.connect());
  assert.equal(await registry.access.current(secondary),undefined);
  assert.deepEqual(await rows('SELECT revoked FROM talabridge.grants'),[{revoked:true},{revoked:true}]);
  assert.deepEqual(await rows('SELECT action,actor,identity_id,client FROM talabridge.identity_log ORDER BY id'),
    ['link','enroll','unlink'].map(action=>({action,actor:principalId,identity_id:link,
      client:action==='unlink'?null:integrationId})));
  assert.deepEqual((await native.db.query('SELECT status FROM tw_identity.identities')).rows,[{status:'active'}]);
});

test('expiry or client revocation during native verification prevents a new link and audit entry',async()=>{
  const review=await reviewLink();
  const before=await rows('SELECT id FROM talabridge.identity_log ORDER BY id');
  let time=now();
  const late=nativeConfirmations({origin,base,db,now:()=>time,send:async request=>{
    const response=await native.send(request);
    time=review.expiresAt;
    return response;
  }});
  await assert.rejects(late.confirm(session,review,decision(review)));
  const revoked=nativeConfirmations({origin,base,db,now,send:async request=>{
    const response=await native.send(request);
    await registry.access.admin.revokeClient(integrationId);
    return response;
  }});
  await assert.rejects(revoked.confirm(session,review,decision(review)));
  assert.deepEqual(await rows('SELECT id FROM talabridge.links WHERE NOT revoked'),[]);
  assert.deepEqual(await rows('SELECT id FROM talabridge.identity_log ORDER BY id'),before);
});
