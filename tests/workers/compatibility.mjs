import {checkAnnualProfiles} from './annual-profiles.mjs';
import {nativeSession} from '../fixtures/native-session.ts';
import assert from 'node:assert/strict';
import {createRequire} from 'node:module';
import {resolve} from 'node:path';
const require=createRequire(process.env.WORKERS_TEST_DIR+'/package.json');
const {Miniflare}=require('miniflare');
const mf=new Miniflare({modules:true,modulesRoot:process.env.WORKERS_TEST_DIR,scriptPath:resolve(process.env.WORKERS_TEST_DIR,'worker.mjs'),compatibilityDate:'2026-07-30',compatibilityFlags:['nodejs_compat','enable_nodejs_http_server_modules'],cf:false,host:'127.0.0.1'});
try{
 for(const [path,method,status,body] of [
  ['/health','GET',200,{status:'ok',service:'talaworks-backend',phase:'c2-identity'}],
  ['/ready','GET',503,{status:'not_ready'}],
  ['/api/v1/auth/options','GET',503,{error:'SERVICE_UNAVAILABLE'}],
  ['/api/v1/capabilities','GET',503,{error:'SERVICE_UNAVAILABLE'}],
  ['/api/v1/data-submissions/10000000-0000-4000-8000-000000000001/attachment-reservations/10000000-0000-4000-8000-000000000002/multipart','POST',503,{error:'SERVICE_UNAVAILABLE'}],
  ['/unknown','GET',404,{error:'NOT_FOUND'}],
 ]){
  const r=await mf.dispatchFetch('https://worker.invalid'+path,{method});
  assert.equal(r.status,status,path);assert.deepEqual(await r.json(),body);assert.equal(r.headers.get('cache-control'),'no-store');
 }
 const bad=await mf.dispatchFetch('https://talaworks-api.ceintelly.com/api/v1/capabilities',{headers:{'content-encoding':'gzip'}});
 assert.equal(bad.status,400);
 console.log('WORKER BRIDGE: 7 checks passed');
}finally{await mf.dispose();}

// Synthetic credentials only. No provider requests or production configuration.
const {generateKeyPairSync}=await import('node:crypto');
const {privateKey}=generateKeyPairSync('rsa',{modulusLength:3072});
const bindings={TALAWORKS_WORKER_API_REVIEWED:'true',SUPABASE_URL:'https://example.supabase.co',SUPABASE_PUBLISHABLE_KEY:'sb_publishable_test',FRONTEND_ORIGIN:'https://app.example.test',TALAWORKS_AUTH_PRIVATE_KEY_PEM:privateKey.export({type:'pkcs8',format:'pem'}).toString(),TALAWORKS_AUTH_KEY_ID:'test',TALAWORKS_AUTH_CHALLENGE_SECRET:'a'.repeat(64)};
const runtime=(bindings)=>new Miniflare({modules:true,modulesRoot:process.env.WORKERS_TEST_DIR,scriptPath:resolve(process.env.WORKERS_TEST_DIR,'worker.mjs'),compatibilityDate:'2026-07-30',compatibilityFlags:['nodejs_compat','enable_nodejs_http_server_modules'],cf:false,host:'127.0.0.1',bindings});
await checkAnnualProfiles(Miniflare,bindings);
const enabled=runtime({...bindings,TALAWORKS_WORKER_PUBLIC_API_REVIEWED:'true'});
try{
 const options=await enabled.dispatchFetch('https://talaworks-api.ceintelly.com/api/v1/auth/options');
 assert.equal(options.status,200);assert.deepEqual(await options.json(),{registrationAvailable:false});
 const unknown=await enabled.dispatchFetch('https://talaworks-api.ceintelly.com/api/v1/organizations');
 assert.equal(unknown.status,503);
 const query=await enabled.dispatchFetch('https://talaworks-api.ceintelly.com/api/v1/auth/options?x=1');
 assert.equal(query.status,400);
 const origin=await enabled.dispatchFetch('https://talaworks-api.ceintelly.com/api/v1/auth/options',{headers:{origin:'https://other.invalid'}});
 assert.equal(origin.status,403);
 const invalid=await enabled.dispatchFetch('https://talaworks-api.ceintelly.com/api/v1/auth/encryption-key',{headers:{'cf-connecting-ip':'192.0.2.1'}});
 assert.equal(invalid.status,503); // Missing native limiter must fail closed, without a POST transport-body guard.
 const preflight=await enabled.dispatchFetch('https://talaworks-api.ceintelly.com/api/v1/auth/sign-in',{method:'OPTIONS',headers:{origin:'https://app.example.test','access-control-request-method':'POST','access-control-request-headers':'content-type,x-talaworks-contract'}});
 assert.equal(preflight.status,204);assert.equal(preflight.headers.get('access-control-allow-origin'),'https://app.example.test');
 const alternate=await enabled.dispatchFetch('https://worker.invalid/api/v1/auth/options');assert.equal(alternate.status,503);
 console.log('CONFIGURED WORKER: 7 checks passed');
}finally{await enabled.dispose();}
for(const patch of [{TALAWORKS_ATTACHMENT_TRANSFER_ENABLED:'true'},{TALAWORKS_AUTH_PRIVATE_KEY_PEM:'invalid'}]){
 const blocked=runtime({...bindings,...patch});
 try{
  const response=await blocked.dispatchFetch('https://talaworks-api.ceintelly.com/api/v1/auth/options');
  assert.equal(response.status,503);assert.equal(response.headers.get('cache-control'),'no-store');
 }finally{await blocked.dispose();}
}
console.log('INVALID CONFIGURATION: 2 checks passed');

const restricted=runtime({...bindings,TALAWORKS_WORKER_PROBE_REVIEWED:'true',TALAWORKS_API_PROBE_SECRET:'b'.repeat(64)});
try{
 const options=await restricted.dispatchFetch('https://talaworks-api.ceintelly.com/api/v1/auth/options');assert.equal(options.status,503);
 const unauthorized=await restricted.dispatchFetch('https://talaworks-api.ceintelly.com/api/v1/_operator/worker-check',{method:'POST'});assert.equal(unauthorized.status,503);
 const probe=await restricted.dispatchFetch('https://talaworks-api.ceintelly.com/api/v1/_operator/worker-check',{method:'POST',headers:{'x-talaworks-operator-proof':'b'.repeat(64),'cf-connecting-ip':'192.0.2.1'}});assert.equal(probe.status,503);assert.deepEqual(await probe.json(),{ready:false,checks:{rateLimiter:503}}); // Missing rate-limit binding.
 console.log('PROBE-ONLY WORKER: 3 checks passed');
}finally{await restricted.dispose();}

const probeRuntime=new Miniflare({modules:true,modulesRoot:process.env.WORKERS_TEST_DIR,scriptPath:resolve(process.env.WORKERS_TEST_DIR,'worker.mjs'),compatibilityDate:'2026-07-30',compatibilityFlags:['nodejs_compat','enable_nodejs_http_server_modules'],cf:false,host:'127.0.0.1',bindings:{...bindings,TALAWORKS_AUTH_PRIVATE_KEY_PEM:'invalid',TALAWORKS_WORKER_PROBE_REVIEWED:'true',TALAWORKS_API_PROBE_SECRET:'b'.repeat(64)},ratelimits:{TALAWORKS_AUTH_RATE_LIMITER:{namespace_id:'12345',simple:{limit:1,period:60}}}});
try{
 const url='https://talaworks-api.ceintelly.com/api/v1/_operator/worker-check',request={method:'POST',headers:{'x-talaworks-operator-proof':'b'.repeat(64),'cf-connecting-ip':'192.0.2.1'}};
 const first=await probeRuntime.dispatchFetch(url,request);
 assert.equal(first.status,503);assert.deepEqual(await first.json(),{ready:false,checks:{health:200,readiness:503,privateKeyFormat:503}});
 const denied=await probeRuntime.dispatchFetch(url,request);
 assert.equal(denied.status,503);assert.deepEqual(await denied.json(),{ready:false,checks:{rateLimiter:429}});
 console.log('NATIVE PROTECTED PROBE: 2 checks passed');
}finally{await probeRuntime.dispose();}

 // Test every protected stage using actual workerd fetch and a strictly local provider mock.
 // Do not use real project URLs, keys, or credentials in CI.
 for(const redirect of [false,true]){
  const calls=[];
  const mock=new Miniflare({
   modules:true,modulesRoot:process.env.WORKERS_TEST_DIR,scriptPath:resolve(process.env.WORKERS_TEST_DIR,'worker.mjs'),
   compatibilityDate:'2026-07-30',compatibilityFlags:['nodejs_compat','enable_nodejs_http_server_modules'],cf:false,host:'127.0.0.1',
   bindings:{...bindings,TALAWORKS_WORKER_PROBE_REVIEWED:'true',TALAWORKS_API_PROBE_SECRET:'b'.repeat(64)},
   ratelimits:{TALAWORKS_AUTH_RATE_LIMITER:{namespace_id:'12346',simple:{limit:20,period:60}}},
   outboundService:async req=>{
    const url=new URL(req.url);calls.push(url.pathname);
    assert.equal(url.origin,'https://example.supabase.co');assert.equal(req.method,'POST');
    assert.equal(req.headers.get('apikey'),'sb_publishable_test');assert.equal(req.headers.has('authorization'),false);
    if(url.pathname==='/rest/v1/rpc/tw_c2_version'){
     assert.deepEqual(await req.json(),{});
     if(redirect)return new Response(null,{status:307,headers:{location:'https://untrusted.invalid/'}});
     return Response.json('c2.1');
    }
    if(url.pathname==='/rest/v1/rpc/tw_c2_issue_challenge'){
     assert.deepEqual(await req.json(),{p_proof:'a'.repeat(64),p_kid:'test'});
     return Response.json({challenge:'10000000-0000-4000-8000-000000000001',expiresAt:'2030-01-01T00:00:00Z'});
    }
    throw Error('Unexpected outbound request');
   },
  });
  try{
   const res=await mock.dispatchFetch('https://talaworks-api.ceintelly.com/api/v1/_operator/worker-check',{method:'POST',headers:{'x-talaworks-operator-proof':'b'.repeat(64),'cf-connecting-ip':'192.0.2.1'}});
   assert.equal(res.status,redirect?503:200);
   assert.deepEqual(await res.json(),redirect?{ready:false,checks:{health:200,readiness:503,providerRequest:503}}:{ready:true,checks:{health:200,readiness:200,options:200,challenge:200}});
   assert.deepEqual(calls,redirect?['/rest/v1/rpc/tw_c2_version']:['/rest/v1/rpc/tw_c2_version','/rest/v1/rpc/tw_c2_issue_challenge']);
  }finally{await mock.dispose();}
 }
 console.log('WORKER PROVIDER TRANSPORT: 2 checks passed');

 // Full synthetic sign-in/session/sign-out through the actual public HTTP adapter.
 // No actual provider networking, production credentials, or public deployment.
 const {CompactEncrypt,importJWK}=await import('jose');
 const principalId='10000000-0000-4000-8000-000000000002',sessionId='10000000-0000-4000-8000-000000000003',challengeId='10000000-0000-4000-8000-000000000004';
 const accessToken='synthetic.fixture.access-token',email='fixture@example.invalid',password='synthetic-only-password';
 const details={principal:{principalId},session:{principalId,sessionId,authMethod:'native_tala'},identities:[{identityId:principalId}]};
 for(const acceptance of [false,true]){
 const calls=[];
 const identityHttp=new Miniflare({
  modules:true,modulesRoot:process.env.WORKERS_TEST_DIR,scriptPath:resolve(process.env.WORKERS_TEST_DIR,'worker.mjs'),
  compatibilityDate:'2026-07-30',compatibilityFlags:['nodejs_compat','enable_nodejs_http_server_modules'],cf:false,host:'127.0.0.1',
  bindings:{...bindings,TALAWORKS_AUTH_PRIVATE_KEY_PEM:'pkcs8-base64:'+privateKey.export({type:'pkcs8',format:'der'}).toString('base64'),TALAWORKS_WORKER_PUBLIC_API_REVIEWED:acceptance?'false':'true',TALAWORKS_WORKER_ACCEPTANCE_REVIEWED:acceptance?'true':'false',TALAWORKS_WORKER_ACCEPTANCE_UNTIL:new Date(Date.now()+600000).toISOString().replace(/\.\d{3}Z$/,'Z'),TALAWORKS_API_PROBE_SECRET:'b'.repeat(64)},
  ratelimits:{TALAWORKS_AUTH_RATE_LIMITER:{namespace_id:'12347',simple:{limit:20,period:60}}},
  outboundService:async req=>{
   const url=new URL(req.url),path=url.pathname;
   assert.equal(url.origin,'https://example.supabase.co');
   assert.equal(req.headers.get('apikey'),'sb_publishable_test');
   calls.push(path);
   if(path==='/rest/v1/rpc/tw_c2_issue_challenge'){
    assert.deepEqual(await req.json(),{p_proof:'a'.repeat(64),p_kid:'test'});
    return Response.json({challenge:challengeId,expiresAt:'2030-01-01T00:00:00Z'});
   }
   if(path==='/rest/v1/rpc/tw_c2_consume_challenge'){
    assert.deepEqual(await req.json(),{p_proof:'a'.repeat(64),p_id:challengeId,p_kid:'test'});
    return Response.json(true);
   }
   if(path==='/auth/v1/token'){
    assert.equal(url.search,'?grant_type=password');assert.deepEqual(await req.json(),{email,password});
    return Response.json({access_token:accessToken,expires_in:3600});
   }
   assert.equal(req.headers.get('authorization'),'Bearer '+accessToken);
   if(path==='/auth/v1/user')return Response.json({id:principalId,email,email_confirmed_at:'2026-01-01T00:00:00Z',is_anonymous:false});
   if(path==='/rest/v1/rpc/tw_c2_session')return Response.json(details);
   if(path==='/auth/v1/logout'){assert.equal(url.search,'?scope=local');return new Response(null,{status:204});}
   throw Error('Unexpected synthetic provider request');
  }
 });
 try{
  const origin='https://app.example.test',base='https://talaworks-api.ceintelly.com/api/v1';
  const accessHeaders=acceptance?{'x-talaworks-operator-proof':'b'.repeat(64),'cf-connecting-ip':'192.0.2.1'}:{origin};
  const hdr={...accessHeaders,'cf-connecting-ip':'192.0.2.1','content-type':'application/json'};
  if(acceptance){
   const blocked=await identityHttp.dispatchFetch(base+'/auth/encryption-key',{headers:{'cf-connecting-ip':'192.0.2.1'}});assert.equal(blocked.status,503);
   const browser=await identityHttp.dispatchFetch(base+'/auth/encryption-key',{headers:{...hdr,origin}});assert.equal(browser.status,503);
  }
  const challenge=await identityHttp.dispatchFetch(base+'/auth/encryption-key',{headers:hdr});
  assert.equal(challenge.status,200);const ch=await challenge.json();assert.equal(ch.challenge,challengeId);
  const payload={audience:'talaworks:auth:v1',challenge:challengeId,email,purpose:'sign-in',password};
  const encryptedPayload=await new CompactEncrypt(new TextEncoder().encode(JSON.stringify(payload))).setProtectedHeader({alg:'RSA-OAEP-256',enc:'A256GCM',kid:'test'}).encrypt(await importJWK(ch.publicKey,'RSA-OAEP-256'));
  const invalid=await identityHttp.dispatchFetch(base+'/auth/sign-in',{method:'POST',headers:hdr,body:'{}'});
  assert.equal(invalid.status,400);assert.deepEqual(await invalid.json(),{error:'ENCRYPTED_CREDENTIALS_REQUIRED'});
  const oversized=await identityHttp.dispatchFetch(base+'/auth/sign-in',{method:'POST',headers:hdr,body:'x'.repeat(16385)});
  assert.equal(oversized.status,413);assert.equal(oversized.headers.get('access-control-allow-origin'),acceptance?null:origin);
  const sign=await identityHttp.dispatchFetch(base+'/auth/sign-in',{method:'POST',headers:hdr,body:JSON.stringify({version:1,encryptedPayload})});
  assert.equal(sign.status,200,sign.status===200?'synthetic sign-in':JSON.stringify(await sign.clone().json()));assert.equal(sign.headers.get('cache-control'),'no-store');assert.equal(sign.headers.get('access-control-allow-origin'),acceptance?null:origin);
  const signed=await sign.json();assert.equal(signed.accessToken,accessToken);assert.equal(signed.principal.principalId,principalId);
  const session=await identityHttp.dispatchFetch(base+'/auth/session',{headers:{...accessHeaders,authorization:'Bearer '+accessToken}});
  assert.equal(session.status,200);assert.deepEqual(await session.json(),details);
  const logout=await identityHttp.dispatchFetch(base+'/auth/sign-out',{method:'POST',headers:{...hdr,authorization:'Bearer '+accessToken},body:'{}'});
  assert.equal(logout.status,200);assert.deepEqual(await logout.json(),{status:'signed_out'});
  assert.deepEqual(calls,['/rest/v1/rpc/tw_c2_issue_challenge','/rest/v1/rpc/tw_c2_consume_challenge','/auth/v1/token','/auth/v1/user','/rest/v1/rpc/tw_c2_session','/auth/v1/user','/rest/v1/rpc/tw_c2_session','/auth/v1/user','/auth/v1/logout']);
  console.log(acceptance?'PROTECTED IDENTITY ACCEPTANCE: 8 checks passed':'SYNTHETIC IDENTITY HTTP: 6 checks passed');
 }finally{await identityHttp.dispose();}
 }

 // Seven existing C2 organization operations via actual workerd HTTP adapter.
 // Provider responses are synthetic; live database tenant checks are separate.
 {
 const oid='20000000-0000-4000-8000-000000000001',iid='20000000-0000-4000-8000-000000000002',target='20000000-0000-4000-8000-000000000003',foreign='20000000-0000-4000-8000-000000000004';
 const owner='synthetic.organization.owner-token',member='synthetic.organization.member-token';
 const projection={organizationId:oid,ownerPrincipalId:principalId};
 const ops=[
  ['GET','/organizations',undefined,'tw_c2_orgs',{},200,[projection]],
  ['POST','/organizations',{name:'Fixture'},'tw_c2_create_org',{p_name:'Fixture'},201,projection],
  ['GET','/organizations/'+oid,undefined,'tw_c2_org_detail',{p_org:oid},200,{organization:projection,permissions:{isActiveOwner:true}}],
  ['GET','/invitations',undefined,'tw_c2_invites',{},200,[]],
  ['POST','/organizations/'+oid+'/invitations',{email:'member@example.invalid',createGroups:false},'tw_c2_invite',{p_org:oid,p_email:'member@example.invalid',p_create:false},201,{invitationId:iid,status:'pending'}],
  ['POST','/invitations/'+iid+'/accept',{},'tw_c2_accept_invite',{p_invite:iid},200,projection],
  ['DELETE','/organizations/'+oid+'/members/'+target,undefined,'tw_c2_revoke_member',{p_org:oid,p_target:target},200,projection],
 ];
 const calls=[];
 const orgHttp=new Miniflare({
  modules:true,modulesRoot:process.env.WORKERS_TEST_DIR,scriptPath:resolve(process.env.WORKERS_TEST_DIR,'worker.mjs'),compatibilityDate:'2026-07-30',compatibilityFlags:['nodejs_compat','enable_nodejs_http_server_modules'],cf:false,host:'127.0.0.1',
  bindings:{...bindings,TALAWORKS_WORKER_ACCEPTANCE_REVIEWED:'true',TALAWORKS_WORKER_ORGANIZATION_REVIEWED:'true',TALAWORKS_WORKER_ACCEPTANCE_UNTIL:new Date(Date.now()+600000).toISOString().replace(/\.\d{3}Z$/,'Z'),TALAWORKS_API_PROBE_SECRET:'b'.repeat(64)},
  ratelimits:{TALAWORKS_AUTH_RATE_LIMITER:{namespace_id:'12348',simple:{limit:20,period:60}}},
  outboundService:async req=>{
   const url=new URL(req.url),auth=req.headers.get('authorization');
   assert.equal(url.origin,'https://example.supabase.co');assert.equal(req.headers.get('apikey'),'sb_publishable_test');assert.equal(req.headers.has('x-talaworks-operator-proof'),false);
   assert.ok(auth==='Bearer '+owner||auth==='Bearer '+member);
   if(url.pathname==='/auth/v1/user')return Response.json({id:auth.endsWith('owner-token')?principalId:target,email:'fixture@example.invalid',email_confirmed_at:'2026-01-01T00:00:00Z',is_anonymous:false});
   assert.equal(req.method,'POST');const rpc=url.pathname.split('/').at(-1),args=await req.json();calls.push({rpc,args,auth});
   if(args.p_org===foreign||rpc==='tw_c2_revoke_member'&&auth==='Bearer '+member||rpc==='tw_c2_accept_invite'&&auth==='Bearer '+owner)return Response.json({code:'42501'},{status:403});
   const op=ops.find(x=>x[3]===rpc);assert.ok(op);assert.deepEqual(args,op[4]);return Response.json(op[6]);
  }
 });
 try{
  const base='https://talaworks-api.ceintelly.com/api/v1',hdr={'x-talaworks-operator-proof':'b'.repeat(64),'cf-connecting-ip':'192.0.2.2'};
  async function run(method,path,body,token=owner,headers=hdr){
   return orgHttp.dispatchFetch(base+path,{method,headers:{...headers,...(token?{authorization:'Bearer '+token}:{}),...(body===undefined?{}:{'content-type':'application/json'})},...(body===undefined?{}:{body:JSON.stringify(body)})});
  }
  assert.equal((await run('GET','/organizations',undefined,owner,{'cf-connecting-ip':'192.0.2.2'})).status,503);
  assert.equal((await run('GET','/organizations',undefined,null)).status,401);
  for(const [method,path,body,rpc,args,status,value] of ops){
   const res=await run(method,path,body,rpc==='tw_c2_accept_invite'?member:owner);
   assert.equal(res.status,status);assert.equal(res.headers.get('cache-control'),'no-store');assert.deepEqual(await res.json(),value);
  }
  assert.equal((await run('GET','/organizations/'+foreign,undefined,member)).status,403);
  assert.equal((await run('POST','/invitations/'+iid+'/accept',{},owner)).status,403);
  assert.equal((await run('DELETE','/organizations/'+oid+'/members/'+target,undefined,member)).status,403);
  assert.equal((await run('POST','/organizations',{name:'Fixture',ownerId:target})).status,400);
  assert.equal((await run('POST','/invitations/'+iid+'/accept',{principalId:target},member)).status,400);
  // workerd can frame body-bearing unsupported methods as chunked; reject framing first.
  assert.equal((await run('PATCH','/organizations/'+oid,{})).status,400);
  assert.equal((await run('PATCH','/organizations/'+oid)).status,405);
  assert.equal((await run('POST','/organizations/'+oid+'/transfer-ownership')).status,503);
  assert.equal(calls.length,10);assert.deepEqual(calls.slice(0,7).map(x=>x.rpc),ops.map(x=>x[3]));
  console.log('SYNTHETIC ORGANIZATION HTTP: 17 checks passed');
 }finally{await orgHttp.dispose();}
 }

 // Capability discovery through the public adapter must reflect independent
 // feature review, not merely the presence of the backend RPC implementation.
 for(const orgOn of [false,true]){
  const capabilityRuntime=new Miniflare({
   modules:true,modulesRoot:process.env.WORKERS_TEST_DIR,scriptPath:resolve(process.env.WORKERS_TEST_DIR,'worker.mjs'),compatibilityDate:'2026-07-30',compatibilityFlags:['nodejs_compat','enable_nodejs_http_server_modules'],cf:false,host:'127.0.0.1',
   bindings:{...bindings,TALAWORKS_WORKER_PUBLIC_API_REVIEWED:'true',TALAWORKS_WORKER_ORGANIZATION_REVIEWED:String(orgOn)},
   outboundService:async req=>{
    assert.equal(new URL(req.url).pathname,'/auth/v1/user');
    assert.equal(req.headers.get('authorization'),'Bearer '+accessToken);
    return Response.json({id:principalId,email,email_confirmed_at:'2026-01-01T00:00:00Z',is_anonymous:false});
   }
  });
  try{
   const res=await capabilityRuntime.dispatchFetch('https://talaworks-api.ceintelly.com/api/v1/capabilities',{headers:{authorization:'Bearer '+accessToken,origin:'https://app.example.test'}});
   assert.equal(res.status,200);assert.equal(res.headers.get('cache-control'),'no-store');
   const {capabilities:c}=await res.json();assert.equal(c.acceptedInvitationFlow,orgOn);assert.equal(c.approvalRulePublication,false);
   for(const key of ['organizationProfileEditing','organizationOwnershipTransfer','organizationMultiGroupAssignment','groupInvitationAcceptance','groupDirectory'])assert.equal(c[key],false);
  }finally{await capabilityRuntime.dispose();}
 }
 console.log('ORGANIZATION CAPABILITY DISCOVERY: 2 checks passed');

 // Exercise all six C3 route mappings on the real HTTP adapter, with synthetic
 // provider responses and no production traffic.
 {
 const oid='30000000-0000-4000-8000-000000000001',gid='30000000-0000-4000-8000-000000000002',target='30000000-0000-4000-8000-000000000003',key='30000000-0000-4000-8000-000000000004',foreign='30000000-0000-4000-8000-000000000005';
 const root='/organizations/'+oid+'/group-directory',detail=root+'/'+gid,scope={p_org:oid,p_group:gid},projection={organizationId:oid,groupId:gid};
 const command={command:'assign_role',expectedRevision:1,targetPrincipalId:target,preset:'Viewer'};
 const settings={command:'update_intake',expectedRevision:2,instructions:' Test ',metadataFields:[]};
 const ops=[
 ['GET',root,undefined,'tw_c3_group_directory_list',{p_org:oid},200,{groups:[projection],canCreateGroups:true}],
 ['POST',root,{displayName:'Fixture',idempotencyKey:key},'tw_c3_group_directory_create',{p_org:oid,p_name:'Fixture',p_key:key},201,projection],
 ['GET',detail,undefined,'tw_c3_group_directory_detail',scope,200,{group:projection}],
 ['POST',detail+'/commands',command,'tw_c3_group_directory_command',{...scope,p_revision:1,p_command:'assign_role',p_target:target,p_preset:'Viewer'},200,{group:projection}],
 ['GET',detail+'/intake-settings',undefined,'tw_c3_group_intake_detail',scope,200,projection],
 ['POST',detail+'/intake-settings',settings,'tw_c3_group_intake_command',{...scope,p_revision:2,p_command:'update_intake',p_payload:{instructions:'Test',metadataFields:[]}},200,projection],
 ];
 const calls=[];
 const runtime=new Miniflare({
  modules:true,modulesRoot:process.env.WORKERS_TEST_DIR,scriptPath:resolve(process.env.WORKERS_TEST_DIR,'worker.mjs'),compatibilityDate:'2026-07-30',compatibilityFlags:['nodejs_compat','enable_nodejs_http_server_modules'],cf:false,host:'127.0.0.1',
  bindings:{...bindings,TALAWORKS_WORKER_PUBLIC_API_REVIEWED:'true',TALAWORKS_WORKER_ORGANIZATION_REVIEWED:'true',TALAWORKS_WORKER_GROUP_DIRECTORY_REVIEWED:'true',TALAWORKS_WORKER_GROUP_INTAKE_REVIEWED:'true'},
  ratelimits:{TALAWORKS_AUTH_RATE_LIMITER:{namespace_id:'12349',simple:{limit:20,period:60}}},
  outboundService:async req=>{
   const url=new URL(req.url);assert.equal(url.origin,'https://example.supabase.co');assert.equal(req.headers.get('authorization'),'Bearer '+accessToken);assert.equal(req.headers.get('apikey'),'sb_publishable_test');
   if(url.pathname==='/auth/v1/user')return Response.json({id:principalId,email,email_confirmed_at:'2026-01-01T00:00:00Z',is_anonymous:false});
   assert.equal(req.method,'POST');const rpc=url.pathname.split('/').at(-1),args=await req.json();calls.push(rpc);
   if(args.p_org===foreign)return Response.json({code:'42501'},{status:403});
   if(args.p_revision===99)return Response.json({code:'40001'},{status:409});
   const op=ops.find(x=>x[3]===rpc);assert.ok(op);assert.deepEqual(args,op[4]);return Response.json(op[6]);
  }
 });
 try{
  const base='https://talaworks-api.ceintelly.com/api/v1',origin='https://app.example.test',headers={origin,'cf-connecting-ip':'192.0.2.3',authorization:'Bearer '+accessToken};
  const run=(method,path,body)=>runtime.dispatchFetch(base+path,{method,headers:{...headers,...(body===undefined?{}:{'content-type':'application/json'})},...(body===undefined?{}:{body:JSON.stringify(body)})});
  const caps=await run('GET','/capabilities');assert.equal(caps.status,200);
  const {capabilities}=await caps.json();assert.equal(capabilities.groupDirectory,true);assert.equal(capabilities.groupIntakeSettings,true);assert.equal(capabilities.dataIntake,false);
  for(const [method,path,body,rpc,args,status,value] of ops){
   const response=await run(method,path,body);assert.equal(response.status,status);assert.equal(response.headers.get('cache-control'),'no-store');assert.equal(response.headers.get('access-control-allow-origin'),origin);assert.deepEqual(await response.json(),value);
  }
  assert.equal((await run('GET','/organizations/'+foreign+'/group-directory/'+gid)).status,403);
  assert.equal((await run('POST',detail+'/commands',{...command,expectedRevision:99})).status,409);
  assert.equal((await run('POST',detail+'/commands',{...command,preset:'Owner'})).status,400);
  assert.equal((await run('POST',detail+'/intake-settings',{...settings,ownerId:target})).status,400);
  assert.equal((await run('GET',detail+'/publish-rules')).status,503);
  assert.deepEqual(calls,[...ops.map(x=>x[3]),'tw_c3_group_directory_detail','tw_c3_group_directory_command']);
  console.log('SYNTHETIC C3 DIRECTORY AND INTAKE: 12 checks passed');
 }finally{await runtime.dispose();}
 }

 // D1 data-only transport: existing SQL remains authoritative for actual state.
 {
 const oid='40000000-0000-4000-8000-000000000001',gid='40000000-0000-4000-8000-000000000002',sid='40000000-0000-4000-8000-000000000003',key='40000000-0000-4000-8000-000000000004',field='40000000-0000-4000-8000-000000000005',foreign='40000000-0000-4000-8000-000000000006';
 const org='/organizations/'+oid,group=org+'/group-directory/'+gid,intake='/data-intake/'+oid+'/'+gid,mine='/data-submissions',sub=mine+'/'+sid,staff=org+'/data-received/'+gid+'/'+sid,scope={p_org:oid,p_group:gid},projection={organizationId:oid,groupId:gid,submissionId:sid};
 const save={command:'save',expectedRevision:1,values:{[field]:'Fixture'}},review={command:'start_review',expectedRevision:2,reason:''};
 const ops=[
 ['POST',group+'/publish-rules',{expectedRevision:1,repeatPolicy:'after_closure'},'tw_d1_publish_rules',{...scope,p_revision:1,p_repeat:'after_closure'},200,{...scope,intakeOpened:false}],
 ['GET',intake+'/form',undefined,'tw_d1_data_form',scope,200,projection],
 ['POST',intake+'/drafts',{ruleVersion:1,idempotencyKey:key},'tw_d1_create_draft',{...scope,p_version:1,p_key:key},201,projection],
 ['GET',mine,undefined,'tw_d1_my_list',{},200,{items:[projection]}],
 ['GET',sub,undefined,'tw_d1_my_submission',{p_id:sid},200,projection],
 ['POST',sub+'/commands',save,'tw_d1_draft_command',{p_id:sid,p_command:'save',p_revision:1,p_values:save.values},200,projection],
 ['GET',group+'/intake-control',undefined,'tw_d1_intake_control',scope,200,projection],
 ['POST',group+'/intake-control',{expectedRevision:2,command:'open',confirm:true},'tw_d1_set_intake',{...scope,p_revision:2,p_command:'open',p_confirm:true},200,projection],
 ['GET',org+'/data-received',undefined,'tw_d1_received',{p_org:oid},200,{items:[projection]}],
 ['GET',staff,undefined,'tw_d1_staff_detail',{...scope,p_id:sid},200,projection],
 ['POST',staff+'/commands',review,'tw_d1_staff_command',{...scope,p_id:sid,p_revision:2,p_command:'start_review',p_reason:''},200,projection],
 ['GET',sub+'/history',undefined,'tw_d1_my_history',{p_id:sid},200,{submissionId:sid}],
 ];
 const calls=[];
 const runtime=new Miniflare({
  modules:true,modulesRoot:process.env.WORKERS_TEST_DIR,scriptPath:resolve(process.env.WORKERS_TEST_DIR,'worker.mjs'),compatibilityDate:'2026-07-30',compatibilityFlags:['nodejs_compat','enable_nodejs_http_server_modules'],cf:false,host:'127.0.0.1',
  bindings:{...bindings,TALAWORKS_WORKER_PUBLIC_API_REVIEWED:'true',TALAWORKS_WORKER_ORGANIZATION_REVIEWED:'true',TALAWORKS_WORKER_GROUP_DIRECTORY_REVIEWED:'true',TALAWORKS_WORKER_GROUP_INTAKE_REVIEWED:'true',TALAWORKS_WORKER_DATA_INTAKE_REVIEWED:'true',TALAWORKS_WORKER_DATA_PROCESSING_REVIEWED:'true'},
  ratelimits:{TALAWORKS_AUTH_RATE_LIMITER:{namespace_id:'12350',simple:{limit:20,period:60}}},
  outboundService:async req=>{
   const url=new URL(req.url);assert.equal(url.origin,'https://example.supabase.co');assert.equal(req.headers.get('authorization'),'Bearer '+accessToken);assert.equal(req.headers.get('apikey'),'sb_publishable_test');
   if(url.pathname==='/auth/v1/user')return Response.json({id:principalId,email,email_confirmed_at:'2026-01-01T00:00:00Z',is_anonymous:false});
   assert.equal(req.method,'POST');const rpc=url.pathname.split('/').at(-1),args=await req.json();calls.push(rpc);
   if(args.p_org===foreign||args.p_id===foreign)return Response.json({code:'42501'},{status:403});
   if(args.p_revision===99)return Response.json({code:'40001'},{status:409});
   const op=ops.find(x=>x[3]===rpc);assert.ok(op);assert.deepEqual(args,op[4]);return Response.json(op[6]);
  }
 });
 try{
  const base='https://talaworks-api.ceintelly.com/api/v1',origin='https://app.example.test',headers={origin,'cf-connecting-ip':'192.0.2.4',authorization:'Bearer '+accessToken};
  const run=(method,path,body)=>runtime.dispatchFetch(base+path,{method,headers:{...headers,...(body===undefined?{}:{'content-type':'application/json'})},...(body===undefined?{}:{body:JSON.stringify(body)})});
  const caps=await run('GET','/capabilities');assert.equal(caps.status,200);
  const {capabilities}=await caps.json();assert.equal(capabilities.dataIntake,true);assert.equal(capabilities.dataProcessing,true);assert.equal(capabilities.attachmentPlanning,false);assert.equal(capabilities.attachmentTransfer,false);
  for(const [method,path,body,rpc,args,status,value] of ops){
   const response=await run(method,path,body);assert.equal(response.status,status);assert.equal(response.headers.get('cache-control'),'no-store');assert.equal(response.headers.get('access-control-allow-origin'),origin);assert.deepEqual(await response.json(),value);
  }
  assert.equal((await run('GET','/data-submissions/'+foreign)).status,403);
  assert.equal((await run('GET','/organizations/'+foreign+'/data-received')).status,403);
  assert.equal((await run('POST',staff+'/commands',{...review,expectedRevision:99})).status,409);
  assert.equal((await run('POST',sub+'/commands',{...save,values:{[field]:'x'.repeat(2001)}})).status,400);
  assert.equal((await run('POST',staff+'/commands',{command:'approve',expectedRevision:2,reason:''})).status,400);
  assert.equal((await run('GET',sub+'/attachments')).status,503);
  assert.deepEqual(calls,[...ops.map(x=>x[3]),'tw_d1_my_submission','tw_d1_received','tw_d1_staff_command']);
  console.log('SYNTHETIC D1 DATA AND PROCESSING: 19 checks passed');
 }finally{await runtime.dispose();}
 }

 // D2 metadata planning only; no object service or privileged SQL connection.
 {
 const oid='50000000-0000-4000-8000-000000000001',gid='50000000-0000-4000-8000-000000000002',slot='50000000-0000-4000-8000-000000000003',foreign='50000000-0000-4000-8000-000000000004';
 const group='/organizations/'+oid+'/group-directory/'+gid,scope={p_org:oid,p_group:gid};
 const payload={confirm:true,mode:'talaworks_managed',destinationId:null,slots:[{slotId:slot,label:' Supporting document ',minFiles:1,maxFiles:2,maxBytes:10485760,allowedMimeTypes:['application/pdf']}]};
 const projection={organizationId:oid,groupId:gid,uploadsAvailable:false};
 const ops=[
 ['GET',group+'/attachment-plan',undefined,'tw_d2_attachment_plan',scope],
 ['POST',group+'/attachment-plan',{...payload,expectedRevision:1},'tw_d2_save_attachment_plan',{...scope,p_revision:1,p_payload:{...payload,slots:[{...payload.slots[0],label:'Supporting document'}]}}],
 ['POST',group+'/publish-attachment-rules',{expectedRevision:2,confirm:true},'tw_d2_publish_attachment_rules',{...scope,p_revision:2,p_confirm:true}]
 ];
 const calls=[];
 const runtime=new Miniflare({
  modules:true,modulesRoot:process.env.WORKERS_TEST_DIR,scriptPath:resolve(process.env.WORKERS_TEST_DIR,'worker.mjs'),compatibilityDate:'2026-07-30',compatibilityFlags:['nodejs_compat','enable_nodejs_http_server_modules'],cf:false,host:'127.0.0.1',
  bindings:{...bindings,TALAWORKS_WORKER_PUBLIC_API_REVIEWED:'true',TALAWORKS_WORKER_ORGANIZATION_REVIEWED:'true',TALAWORKS_WORKER_GROUP_DIRECTORY_REVIEWED:'true',TALAWORKS_WORKER_GROUP_INTAKE_REVIEWED:'true',TALAWORKS_WORKER_DATA_INTAKE_REVIEWED:'true',TALAWORKS_WORKER_DATA_PROCESSING_REVIEWED:'true',TALAWORKS_WORKER_ATTACHMENT_PLANNING_REVIEWED:'true'},
  ratelimits:{TALAWORKS_AUTH_RATE_LIMITER:{namespace_id:'12351',simple:{limit:20,period:60}}},
  outboundService:async req=>{
   const url=new URL(req.url);assert.equal(url.origin,'https://example.supabase.co');assert.equal(req.headers.get('authorization'),'Bearer '+accessToken);assert.equal(req.headers.get('apikey'),'sb_publishable_test');
   if(url.pathname==='/auth/v1/user')return Response.json({id:principalId,email,email_confirmed_at:'2026-01-01T00:00:00Z',is_anonymous:false});
   assert.equal(req.method,'POST');const rpc=url.pathname.split('/').at(-1),args=await req.json();calls.push(rpc);
   if(args.p_org===foreign)return Response.json({code:'42501'},{status:403});
   if(args.p_revision===99)return Response.json({code:'40001'},{status:409});
   const op=ops.find(x=>x[3]===rpc);assert.ok(op);assert.deepEqual(args,op[4]);return Response.json(projection);
  }
 });
 try{
  const base='https://talaworks-api.ceintelly.com/api/v1',origin='https://app.example.test',headers={origin,'cf-connecting-ip':'192.0.2.5',authorization:'Bearer '+accessToken};
  const run=(method,path,body)=>runtime.dispatchFetch(base+path,{method,headers:{...headers,...(body===undefined?{}:{'content-type':'application/json'})},...(body===undefined?{}:{body:JSON.stringify(body)})});
  const caps=await run('GET','/capabilities');assert.equal(caps.status,200);
  const {capabilities}=await caps.json();assert.equal(capabilities.attachmentPlanning,true);
  for(const key of ['attachmentTransfer','attachmentDownload','fileLifecycle','attachmentPages','approvalOutputManagement','staffOutputTransfers','attachmentMultipart'])assert.equal(capabilities[key],false);
  for(const [method,path,body] of ops){const response=await run(method,path,body);assert.equal(response.status,200);assert.equal(response.headers.get('cache-control'),'no-store');assert.equal(response.headers.get('access-control-allow-origin'),origin);assert.deepEqual(await response.json(),projection);}
  assert.equal((await run('GET','/organizations/'+foreign+'/group-directory/'+gid+'/attachment-plan')).status,403);
  assert.equal((await run('POST',group+'/publish-attachment-rules',{expectedRevision:99,confirm:true})).status,409);
  assert.equal((await run('POST',group+'/attachment-plan',{...payload,expectedRevision:1,slots:[{...payload.slots[0],filename:'private.pdf'}]})).status,400);
  assert.equal((await run('POST',group+'/publish-attachment-rules',{expectedRevision:2,confirm:false})).status,400);
  assert.equal((await run('GET','/data-submissions/'+gid+'/attachments')).status,503);
  assert.equal((await run('POST','/data-submissions/'+gid+'/attachment-reservations',{})).status,400); // Unsupported chunked body rejected before admission.
  assert.equal((await run('POST','/data-submissions/'+gid+'/attachment-reservations')).status,503);
  assert.deepEqual(calls,[...ops.map(x=>x[3]),'tw_d2_attachment_plan','tw_d2_publish_attachment_rules']);
  console.log('SYNTHETIC D2 ATTACHMENT PLANNING: 11 checks passed');
 }finally{await runtime.dispose();}
 }

 // Separate CI-only harness uses actual workerd fetch, synthetic scoped keys
 // and local outbound service. The harness is never packaged for production.
 {
 const config={destinationId:'60000000-0000-4000-8000-000000000001',accountId:'fixture-account',bucketId:'fixture-bucket',prefix:'review/',keyId:'fixture-key',applicationKey:'synthetic-not-a-real-key-123'};
 const auth='https://api.backblazeb2.com/b2api/v4/b2_authorize_account',list='https://api001.backblazeb2.com/b2api/v4/b2_list_buckets';
 for(const [mode,expected,count] of [['disabled','disabled',0],['enabled-feature','unconfirmed',0],['private','verified',2],['public','unconfirmed',2],['wrong-scope','unconfirmed',1],['redirect','unconfirmed',1],['bucket-redirect','unconfirmed',2]]){
  const calls=[];
  const runtime=new Miniflare({
   modules:true,modulesRoot:process.env.WORKERS_TEST_DIR,scriptPath:resolve(process.env.WORKERS_TEST_DIR,'b2-probe-test.mjs'),compatibilityDate:'2026-07-30',compatibilityFlags:['nodejs_compat','enable_nodejs_http_server_modules'],cf:false,host:'127.0.0.1',
   bindings:{TALAWORKS_B2_PROBE_REVIEWED:mode==='disabled'?'false':'true',TALAWORKS_B2_PROBE_CONFIG:JSON.stringify(config),...(mode==='enabled-feature'?{TALAWORKS_ATTACHMENT_TRANSFER_ENABLED:'true'}:{})},
   outboundService:async req=>{
    calls.push(req.url);
    if(req.url===auth){
     assert.equal(req.method,'GET');assert.equal(req.headers.get('authorization'),'Basic '+Buffer.from(config.keyId+':'+config.applicationKey).toString('base64'));
     if(mode==='redirect')return new Response(null,{status:307,headers:{location:'https://untrusted.invalid/redirect'}});
     return Response.json({accountId:config.accountId,authorizationToken:'synthetic-provider-token',apiInfo:{storageApi:{apiUrl:'https://api001.backblazeb2.com',downloadUrl:'https://f001.backblazeb2.com',allowed:{buckets:[{id:config.bucketId}],namePrefix:mode==='wrong-scope'?'foreign/':config.prefix+config.destinationId+'/',capabilities:['listBuckets','listFiles','readFiles','writeFiles']}}}});
    }
    assert.equal(req.url,list);assert.equal(req.method,'POST');assert.equal(req.headers.get('authorization'),'synthetic-provider-token');assert.deepEqual(await req.json(),{accountId:config.accountId,bucketId:config.bucketId});
    if(mode==='bucket-redirect')return new Response(null,{status:302,headers:{location:'https://untrusted.invalid/redirect'}});
    return Response.json({buckets:[{bucketId:config.bucketId,bucketType:mode==='public'?'allPublic':'allPrivate'}]});
   }
  });
  try{
   const response=await runtime.dispatchFetch('https://ci.invalid/');
   assert.equal(response.status,200);assert.equal(response.headers.get('cache-control'),'no-store');assert.deepEqual(await response.json(),{status:expected},mode);
   assert.deepEqual(calls,[auth,list].slice(0,count),mode);
  }finally{await runtime.dispose();}
 }
 console.log('SYNTHETIC B2 PROVIDER COMPATIBILITY: 7 checks passed');
 }

// Hosted machine identity: actual workerd fetch + WebCrypto verification,
// synthetic signing keys and provider replies. No real Auth requests.
{
 const {generateKeyPair,exportJWK,SignJWT}=await import('jose');
 const {privateKey,publicKey}=await generateKeyPair('ES256');
 const key={...await exportJWK(publicKey),kid:'fixture',alg:'ES256'};
 const other=await generateKeyPair('ES256');
 const url='https://example.supabase.co',issuer=url+'/auth/v1';
 const session='22222222-2222-4222-8222-222222222222';
 const cases=[
  {mode:'valid',purpose:'transfer',ready:true,dispatches:2},
  {mode:'valid',purpose:'cleanup',ready:true,dispatches:2},
  ...['disabled','redirect','rate-limit','oversize','wrong-user','wrong-role','wrong-subject','wrong-issuer','long-expiry','anonymous','bad-signature','jwks-redirect','rpc-denied','rpc-redirect'].map(mode=>({mode,purpose:'transfer',ready:false,dispatches:1}))
 ];
 for(const {mode,purpose,ready,dispatches} of cases){
  const subject=purpose==='transfer'?'11111111-1111-4111-8111-111111111111':'33333333-3333-4333-8333-333333333333';
  const config={reviewed:true,issuanceReviewed:mode!=='disabled',url,publishableKey:'sb_publishable_fixture',purpose,subject,email:purpose+'@example.invalid',password:'x'.repeat(40)};
  const expectedRole='tw_attachment_http_'+purpose;
  const calls=[];let tokenCount=0;const tokens=new Set();
  const runtime=new Miniflare({
   modules:true,modulesRoot:process.env.WORKERS_TEST_DIR,scriptPath:resolve(process.env.WORKERS_TEST_DIR,'machine-identity-test.mjs'),compatibilityDate:'2026-07-30',compatibilityFlags:['nodejs_compat','enable_nodejs_http_server_modules'],cf:false,host:'127.0.0.1',
   bindings:{MACHINE_FIXTURE_CONFIG:JSON.stringify(config)},
   outboundService:async req=>{
    const u=new URL(req.url);assert.equal(u.origin,url,mode);calls.push(u.pathname+u.search);
    if(u.pathname==='/auth/v1/token'){
     assert.equal(u.search,'?grant_type=password');assert.equal(req.method,'POST');
     assert.equal(req.headers.get('apikey'),config.publishableKey);assert.equal(req.headers.get('authorization'),null);
     assert.deepEqual(await req.json(),{email:config.email,password:config.password});
     tokenCount++;
     if(mode==='redirect')return new Response(null,{status:307,headers:{location:'https://foreign.invalid/'}});
     if(mode==='rate-limit')return Response.json({error:'synthetic private detail'},{status:429});
     if(mode==='oversize')return Response.json('x'.repeat(33000));
     const now=Math.floor(Date.now()/1000);
     const token=await new SignJWT({iss:mode==='wrong-issuer'?'https://other.supabase.co/auth/v1':issuer,aud:'authenticated',sub:mode==='wrong-subject'?session:subject,role:mode==='wrong-role'?'authenticated':expectedRole,session_id:session,is_anonymous:mode==='anonymous',iat:now,exp:now+(mode==='long-expiry'?301:240),jti:'fixture-'+tokenCount}).setProtectedHeader({alg:'ES256',kid:'fixture'}).sign(mode==='bad-signature'?other.privateKey:privateKey);
     tokens.add(token);
     return Response.json({access_token:token,refresh_token:'fixture-refresh-'+tokenCount,token_type:'bearer',user:{id:mode==='wrong-user'?session:subject}});
    }
    if(u.pathname==='/auth/v1/.well-known/jwks.json'){
     assert.equal(req.method,'GET');assert.equal(req.headers.get('authorization'),null);assert.equal(req.headers.get('apikey'),null);
     if(mode==='jwks-redirect')return new Response(null,{status:307,headers:{location:'https://foreign.invalid/'}});
     return Response.json({keys:[key]});
    }
    assert.equal(u.pathname,'/rest/v1/rpc/'+expectedRole+'_probe');assert.equal(req.method,'POST');
    assert.equal(req.headers.get('apikey'),config.publishableKey);
    assert.ok(tokens.has((req.headers.get('authorization')??'').replace(/^Bearer /,'')));
    assert.deepEqual(await req.json(),{});
    if(mode==='rpc-denied')return Response.json({code:'42501'},{status:403});
    if(mode==='rpc-redirect')return new Response(null,{status:307,headers:{location:'https://foreign.invalid/'}});
    return Response.json(true);
   }
  });
  try{
   for(let i=0;i<dispatches;i++){
    const response=await runtime.dispatchFetch('https://ci.invalid/');
    assert.equal(response.status,200,mode);assert.equal(response.headers.get('cache-control'),'no-store');
    assert.deepEqual(await response.json(),{ready},mode);
   }
   const tokenPath='/auth/v1/token?grant_type=password',jwksPath='/auth/v1/.well-known/jwks.json',rpcPath='/rest/v1/rpc/'+expectedRole+'_probe';
   const count=path=>calls.filter(x=>x===path).length;
   assert.equal(count(tokenPath),mode==='disabled'?0:dispatches,mode);
   const beforeVerify=['disabled','redirect','rate-limit','oversize','wrong-user'].includes(mode);
   const reachesRpc=mode==='valid'||mode==='rpc-denied'||mode==='rpc-redirect';
   assert.equal(count(jwksPath),beforeVerify?0:reachesRpc?3*dispatches:dispatches,mode);
   assert.equal(count(rpcPath),reachesRpc?2*dispatches:0,mode);
   assert.equal(calls.length,count(tokenPath)+count(jwksPath)+count(rpcPath),mode);
  }finally{await runtime.dispose();}
 }
 console.log('SYNTHETIC HOSTED MACHINE IDENTITY: 16 cases passed');
}

// Actual workerd storage edge normalization. No production app or provider
// registration: a separate synthetic dispatcher observes only normalized data.
{
 const sub='10000000-0000-4000-8000-000000000001',res='10000000-0000-4000-8000-000000000002',sid='10000000-0000-4000-8000-000000000003';
 const base='https://talaworks-api.ceintelly.com/api/v1/data-submissions/'+sub,transfer=base+'/attachment-reservations/'+res+'/transfer',mp=base+'/attachment-reservations/'+res+'/multipart/'+sid;
 const caps={fileLifecycle:true,attachmentTransfer:true,attachmentDownload:true,staffOutputPages:true,staffOutputTransfers:true,releasedOutputPages:true,approvalOutputDownloads:true,attachmentMultipart:true,staffMultipart:false};
 const flags=Object.fromEntries(['API','PUBLIC_API','STORAGE_ROUTES','ORGANIZATION','GROUP_DIRECTORY','GROUP_INTAKE','DATA_INTAKE','DATA_PROCESSING','ATTACHMENT_PLANNING'].map(x=>['TALAWORKS_WORKER_'+x+'_REVIEWED','true']));
 const auth={authorization:'Bearer fixture-user-token-000000000000',origin:'https://app.example.test','cf-connecting-ip':'192.0.2.1'};
 const runtime=new Miniflare({
  modules:true,modulesRoot:process.env.WORKERS_TEST_DIR,scriptPath:resolve(process.env.WORKERS_TEST_DIR,'storage-edge-test.mjs'),compatibilityDate:'2026-07-30',compatibilityFlags:['nodejs_compat','enable_nodejs_http_server_modules'],cf:false,host:'127.0.0.1',
  bindings:{...flags,STORAGE_FIXTURE_CAPS:JSON.stringify(caps)},ratelimits:{TALAWORKS_STORAGE_RATE_LIMITER:{namespace_id:'12358',simple:{limit:50,period:60}}}
 });
 try{
  const run=(url,method='GET',headers={},body)=>runtime.dispatchFetch(url,{method,headers:{...auth,...headers},...(body===undefined?{}:{body})});
  const binary={'content-type':'application/octet-stream','content-length':'3','x-talaworks-draft-revision':'7','x-private-fixture':'discard'};
  const upload=await run(transfer,'POST',binary,new Uint8Array([1,2,3]));
  assert.equal(upload.status,200,await upload.clone().text());assert.equal(upload.headers.get('set-cookie'),null);assert.equal(upload.headers.get('x-private-fixture'),null);
  assert.deepEqual(await upload.json(),{method:'POST',query:'',length:'3',bytes:3,revision:'7',caseRevision:null,part:null,forwarded:null});
  const part=await run(mp+'/part','POST',{...binary,'x-talaworks-case-revision':'7','x-talaworks-part-number':'1','x-talaworks-part-offset':'0'},new Uint8Array([1,2,3]));
  assert.equal(part.status,200,await part.clone().text());assert.equal((await part.json()).part,'1');
  const empty=await run(mp+'/commit','POST',{'x-talaworks-case-revision':'7','x-talaworks-draft-revision':'7'});
  assert.equal(empty.status,200,await empty.clone().text());assert.equal((await empty.json()).length,'0');
  const page=await run(base+'/draft-attachment-pages?revision=7&limit=2');assert.equal(page.status,200);assert.equal((await page.json()).query,'?revision=7&limit=2');
  const json=await run(base+'/file-commands','POST',{'content-type':'application/json'},'{}');assert.equal(json.status,200);assert.equal((await json.json()).length,'2');
  const pre=await run(mp+'/part','OPTIONS',{'access-control-request-method':'POST','access-control-request-headers':'authorization,x-talaworks-case-revision,x-talaworks-part-offset'});assert.equal(pre.status,204);
  assert.equal((await run(base+'/draft-attachment-pages?revision=7&limit=101')).status,400);
  assert.equal((await run(base+'/approval-outputs')).status,503);
  assert.equal((await run(transfer,'POST',{...binary,'content-type':'text/plain'},new Uint8Array([1,2,3]))).status,415);
  assert.equal((await run(mp+'/part','POST',{...binary,'x-talaworks-case-revision':'8','x-talaworks-part-number':'1','x-talaworks-part-offset':'0'},new Uint8Array([1,2,3]))).status,400);
  assert.equal((await run(base+'/attachments','GET',{authorization:''})).status,401);
  assert.equal((await run(base+'/attachments','GET',{origin:'https://foreign.invalid'})).status,403);
  console.log('SYNTHETIC STORAGE EDGE ADMISSION: 12 checks passed');
 }finally{await runtime.dispose();}
}
// Actual workerd application bridge + real HTTP repositories and B2 adapters.
// Synthetic provider state is maintained exclusively by the local outbound service.
// This is not a live database/hosted Auth acceptance test.
{
 const {createHash}=await import('node:crypto');
 const {generateKeyPair,exportJWK,SignJWT}=await import('jose');
 const {privateKey,publicKey}=await generateKeyPair('ES256'),jwk={...await exportJWK(publicKey),kid:'fixture',alg:'ES256'};
 const uid=n=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
 const subject=uid(1),machineSession=uid(2),principal=uid(3),actorSession=uid(4),submissionId=uid(5),destinationId=uid(6),reservationId=uid(7),slotId=uid(8),attachmentId=uid(9),objectId=uid(10),attemptId=uid(11),cleanupSubject=uid(12),cleanupKey=uid(13);
 const origin='https://example.supabase.co',userToken='fixture-user-token-000000000000',generation='fixture-generation',mime='text/plain';
 const store={destinationId,accountId:'fixture-account',bucketId:'fixture-bucket',prefix:'review/',keyId:'fixture-transfer-key',applicationKey:'synthetic-transfer-secret-123'};
 const cleanupStore={...store,keyId:'fixture-cleanup-key',applicationKey:'synthetic-cleanup-secret-123'};
 const name=store.prefix+destinationId+'/'+objectId;
 const fingerprint=createHash('sha256').update(JSON.stringify(['b2-native-v4-managed',destinationId,store.accountId,store.bucketId,store.prefix+destinationId+'/'])).digest('hex');
 const manifest=[{destinationId,mode:'talaworks_managed',fingerprint}];
 const machine=(purpose,subject)=>({reviewed:true,issuanceReviewed:true,url:origin,publishableKey:'sb_publishable_fixture',purpose,subject,email:purpose+'@example.invalid',password:'x'.repeat(40)});
 const storageCfg={review:{enabled:true,reviewed:true,fileLifecycle:true,multipart:true},machine:machine('transfer',subject),managed:[store]};
 const cleanupCfg={review:{enabled:true,reviewed:true,applicant:true},machine:machine('cleanup',cleanupSubject),mode:'talaworks_managed',single:cleanupStore,transferInventory:{subject,keyIds:[store.keyId]}};
 const flags=Object.fromEntries(['API','PUBLIC_API','STORAGE_ROUTES','ORGANIZATION','GROUP_DIRECTORY','GROUP_INTAKE','DATA_INTAKE','DATA_PROCESSING','ATTACHMENT_PLANNING'].map(x=>['TALAWORKS_WORKER_'+x+'_REVIEWED','true']));
 const auth={authorization:'Bearer '+userToken,origin:'https://app.example.test','cf-connecting-ip':'192.0.2.1'};
 const base='https://talaworks-api.ceintelly.com/api/v1/data-submissions/'+submissionId,route=base+'/attachment-reservations',download=base+'/submitted-attachments/'+attachmentId+'/download';
 for(const size of [41,10*1024*1024]){
  const bytes=Buffer.alloc(size,65),sha256=createHash('sha256').update(bytes).digest('hex'),sha1=createHash('sha1').update(bytes).digest('hex');
  const reserve={expectedRevision:1,slotId,idempotencyKey:uid(14),bytes:size,mime,sha256};
  const receipt={attachmentId,submissionId,slotId,revision:2,bytes:size,mime};
  const events=[],tokens=new Map();let issuance=0,reserved=false,claimed=false,stored=false,recorded=false,committed=false,removalRequested=false,released=false,corrupt=false,denyCleanup=false,changeSession=false,sessionChecks=0;
  const expiresAt=Date.now()+300000;
  const outboundService=async req=>{
   const u=new URL(req.url),op=u.pathname.split('/').at(-1),auth=req.headers.get('authorization');
   events.push(op);
   if(u.origin===origin){
    if(op==='user'){
     assert.equal(auth,'Bearer '+userToken);
     return Response.json({id:principal,email:'fixture@example.invalid',email_confirmed_at:'2026-01-01',is_anonymous:false});
    }
    if(op==='tw_c2_session'){
     assert.equal(auth,'Bearer '+userToken);
     sessionChecks++;return Response.json(nativeSession(principal,changeSession&&sessionChecks>1?uid(99):actorSession));
    }
    if(op==='token'){
     assert.equal(u.search,'?grant_type=password');assert.equal(auth,null);
     const a=await req.json(),purpose=a.email==='transfer@example.invalid'?'transfer':'cleanup';
     assert.deepEqual(a,{email:purpose+'@example.invalid',password:'x'.repeat(40)});
     const sub=purpose==='transfer'?subject:cleanupSubject,now=Math.floor(Date.now()/1000);
     const token=await new SignJWT({iss:origin+'/auth/v1',aud:'authenticated',role:'tw_attachment_http_'+purpose,sub,session_id:machineSession,is_anonymous:false,iat:now,exp:now+240,jti:'fixture-'+(++issuance)}).setProtectedHeader({alg:'ES256',kid:'fixture'}).sign(privateKey);
     tokens.set('Bearer '+token,purpose);
     return Response.json({access_token:token,refresh_token:'fixture-refresh-'+issuance,token_type:'bearer',user:{id:sub}});
    }
    if(op==='jwks.json'){assert.equal(auth,null);return Response.json({keys:[jwk]});}
    const a=await req.json();
    if(op==='tw_d2_request_attachment_removal'){
     assert.equal(auth,'Bearer '+userToken);assert.ok(committed);assert.deepEqual(a,{p_submission:submissionId,p_res:reservationId,p_revision:2,p_confirm:true});removalRequested=true;
     return Response.json({summary:{submissionId},items:[]});
    }
    if(op==='tw_d2_submitted_attachment_page'){
     assert.equal(auth,'Bearer '+userToken);assert.ok(committed);assert.deepEqual(a,{p_submission:submissionId,p_after:null,p_limit:1});
     return Response.json({submissionId,items:[{attachmentId,slotId,label:'Document',bytes:size,mime}],nextCursor:null});
    }
    if(op.startsWith('tw_attachment_http_cleanup_')){
     assert.equal(tokens.get(auth),'cleanup');assert.equal(a.p_destination,destinationId);assert.equal(a.p_fingerprint,fingerprint);assert.equal(a.p_mode,'talaworks_managed');assert.equal(a.p_res,reservationId);assert.equal(Object.hasOwn(a,'p_actor'),false);
     if(denyCleanup||!removalRequested)return Response.json({code:'42501'},{status:403});
     if(op==='tw_attachment_http_cleanup_applicant_target')return Response.json({reservationId,cleanupKey,destinationId,objectId,generation});
     assert.equal(op,'tw_attachment_http_cleanup_applicant_finish');assert.equal(stored,false);assert.equal(a.p_generation,generation);assert.equal(a.p_key,cleanupKey);released=true;return Response.json(true);
    }
    assert.equal(tokens.get(auth),'transfer');assert.deepEqual(a.p_manifest,manifest);assert.equal(a.p_submission,submissionId);
    if(op!=='tw_attachment_http_record_stored'){assert.equal(a.p_actor,principal);assert.equal(a.p_session,actorSession);}
    if(op==='tw_attachment_http_reserve'){
     assert.equal(a.p_bytes,size);assert.equal(a.p_sha256,sha256);reserved=true;return Response.json({reservationId,submissionId,slotId,expiresAt,bytes:size,mime});
    }
    if(op==='tw_attachment_http_claim'){
     assert.ok(reserved&&!claimed);assert.equal(a.p_res,reservationId);claimed=true;
     return Response.json({reservationId,destinationId,objectId,attemptId,draftRevision:1,expectedBytes:size,expectedSha256:sha256,expectedMime:mime,allowedMimeTypes:[mime],expiresAt});
    }
    if(op==='tw_attachment_http_record_stored'){
     assert.ok(stored&&!recorded);assert.equal(Object.hasOwn(a,'p_actor'),false);assert.equal(a.p_generation,generation);recorded=true;return Response.json(true);
    }
    if(op==='tw_attachment_http_commit_verified'){
     assert.ok(recorded&&stored);assert.equal(a.p_sha256,sha256);assert.equal(a.p_generation,generation);assert.equal(a.p_bytes,size);committed=true;return Response.json(receipt);
    }
    assert.equal(op,'tw_attachment_http_read_target');assert.ok(committed&&!removalRequested);assert.equal(a.p_attachment,attachmentId);
    return Response.json({submissionId,attachmentId,destinationId,objectId,generation,bytes:size,sha256,mime});
   }
   if(op==='b2_authorize_account'){
    const isCleanup=auth==='Basic '+Buffer.from(cleanupStore.keyId+':'+cleanupStore.applicationKey).toString('base64');
    if(!isCleanup)assert.equal(auth,'Basic '+Buffer.from(store.keyId+':'+store.applicationKey).toString('base64'));
    return Response.json({accountId:store.accountId,authorizationToken:isCleanup?'cleanup-provider-token':'transfer-provider-token',apiInfo:{storageApi:{apiUrl:'https://api001.backblazeb2.com',downloadUrl:'https://f001.backblazeb2.com',allowed:{buckets:[{id:store.bucketId}],namePrefix:store.prefix+destinationId+'/',capabilities:isCleanup?['listFiles','deleteFiles','listBuckets']:['listFiles','readFiles','writeFiles','listBuckets']}}}});
   }
   if(op==='b2_list_buckets')return Response.json({buckets:[{bucketId:store.bucketId,bucketType:'allPrivate'}]});
   if(op==='b2_get_upload_url'){
    assert.ok(claimed&&!stored);assert.equal(auth,'transfer-provider-token');
    return Response.json({bucketId:store.bucketId,authorizationToken:'fixture-upload-token',uploadUrl:'https://pod-fixture.backblaze.com/b2api/v4/b2_upload_file/'+store.bucketId+'/fixture'});
   }
   if(u.hostname==='pod-fixture.backblaze.com'){
    assert.equal(auth,'fixture-upload-token');assert.equal(decodeURIComponent(req.headers.get('x-bz-file-name')),name);assert.equal(req.headers.get('x-bz-content-sha1'),sha1);
    const body=Buffer.from(await req.arrayBuffer());assert.equal(body.length,size);assert.equal(createHash('sha256').update(body).digest('hex'),sha256);stored=true;
    return Response.json({bucketId:store.bucketId,fileName:name,contentLength:size,contentSha1:sha1,action:'upload',fileId:generation});
   }
   if(op==='b2_download_file_by_id'){
    assert.equal(auth,'transfer-provider-token');assert.ok(stored&&recorded);assert.equal(u.searchParams.get('fileId'),generation);
    return new Response(corrupt?Buffer.alloc(size,66):bytes,{headers:{'X-Bz-File-Id':generation,'X-Bz-File-Name':name,'Content-Length':String(size)}});
   }
   assert.equal(auth,'cleanup-provider-token');assert.ok(removalRequested);
   const a=await req.json();
   if(op==='b2_list_file_versions'){
    assert.equal(a.prefix,name);return Response.json({files:stored?[{bucketId:store.bucketId,fileName:name,fileId:generation,action:'upload'}]:[],nextFileId:null,nextFileName:null});
   }
   if(op==='b2_list_unfinished_large_files')return Response.json({files:[],nextFileId:null});
   assert.equal(op,'b2_delete_file_version');assert.deepEqual(a,{fileName:name,fileId:generation});stored=false;return Response.json({fileName:name,fileId:generation});
  };
  const common={modules:true,modulesRoot:process.env.WORKERS_TEST_DIR,compatibilityDate:'2026-07-30',compatibilityFlags:['nodejs_compat','enable_nodejs_http_server_modules'],cf:false,host:'127.0.0.1',outboundService};
  const runtime=new Miniflare({...common,scriptPath:resolve(process.env.WORKERS_TEST_DIR,'integrated-storage-test.mjs'),bindings:{...flags,INTEGRATED_STORAGE_FIXTURE:JSON.stringify(storageCfg)},ratelimits:{TALAWORKS_STORAGE_RATE_LIMITER:{namespace_id:'12359',simple:{limit:50,period:60}}}});
  const cleanup=new Miniflare({...common,scriptPath:resolve(process.env.WORKERS_TEST_DIR,'integrated-cleanup-test.mjs'),bindings:{INTEGRATED_CLEANUP_FIXTURE:JSON.stringify(cleanupCfg)}});
  try{
   const run=(url,method='GET',headers={},body)=>runtime.dispatchFetch(url,{method,headers:{...auth,...headers},...(body===undefined?{}:{body})});
   const json={'content-type':'application/json'},binary={'content-type':'application/octet-stream','content-length':String(size),'x-talaworks-draft-revision':'1'};
   changeSession=true;sessionChecks=0;const before=events.length;
   let denied=await run(route,'POST',{...json,'x-talaworks-internal-admission':uid(99)},JSON.stringify(reserve));
   assert.equal(denied.status,403,await denied.clone().text());assert.ok(sessionChecks>=2,'must reach application actor recheck');assert.equal(events.slice(before).some(x=>x==='token'||x.startsWith('tw_attachment_http_')||x.startsWith('b2_')),false);
   changeSession=false;
   let r=await run(route,'POST',json,JSON.stringify(reserve));assert.equal(r.status,201,await r.clone().text());assert.equal((await r.json()).reservationId,reservationId);
   r=await run(route+'/'+reservationId+'/transfer','POST',binary,bytes);assert.equal(r.status,200,await r.clone().text());assert.deepEqual(await r.json(),receipt);
   r=await run(base+'/submitted-attachment-pages?limit=1');assert.equal(r.status,200,await r.clone().text());assert.equal((await r.json()).items[0].attachmentId,attachmentId);
   r=await run(download);assert.equal(r.status,200,await r.clone().text());assert.equal(r.headers.get('content-length'),String(size));assert.equal(r.headers.get('content-type'),'application/octet-stream');assert.equal(r.headers.get('content-disposition'),'attachment');assert.equal(r.headers.get('cache-control'),'private, no-store');
   assert.equal(createHash('sha256').update(Buffer.from(await r.arrayBuffer())).digest('hex'),sha256);
   corrupt=true;r=await run(download);assert.equal(r.status,403,await r.clone().text());assert.deepEqual(await r.json(),{error:'ATTACHMENT_READ_UNAVAILABLE'});corrupt=false;
   r=await run(route+'/'+reservationId+'/remove','POST',json,JSON.stringify({expectedRevision:2,confirm:true}));assert.equal(r.status,200,await r.clone().text());await r.json();assert.equal(removalRequested,true);
   denyCleanup=true;const n=events.length;r=await cleanup.dispatchFetch('https://ci.invalid/');assert.equal(r.status,503);assert.equal(events.slice(n).some(x=>x.startsWith('b2_')),false);denyCleanup=false;
   r=await cleanup.dispatchFetch('https://ci.invalid/');assert.equal(r.status,200,await r.clone().text());assert.deepEqual(await r.json(),{status:'released'});assert.equal(released,true);
   const ops=events.filter(x=>x.startsWith('tw_attachment_http_'));
   assert.deepEqual(ops,['tw_attachment_http_reserve','tw_attachment_http_claim','tw_attachment_http_record_stored','tw_attachment_http_commit_verified','tw_attachment_http_read_target','tw_attachment_http_read_target','tw_attachment_http_read_target','tw_attachment_http_cleanup_applicant_target','tw_attachment_http_cleanup_applicant_target','tw_attachment_http_cleanup_applicant_finish']);
   assert.equal(events.filter(x=>x==='b2_delete_file_version').length,1);assert.equal(issuance,6);
   assert.ok(events.indexOf('tw_attachment_http_claim')<events.indexOf('b2_get_upload_url'));assert.ok(events.indexOf('tw_attachment_http_record_stored')<events.indexOf('b2_download_file_by_id'));assert.ok(events.indexOf('b2_download_file_by_id')<events.indexOf('tw_attachment_http_commit_verified'));
  }finally{await runtime.dispose();await cleanup.dispose();}
  console.log('INTEGRATED STORAGE + ISOLATED CLEANUP: '+size+' bytes passed');
 }
}

// Full multipart wire path in workerd. Existing integrated app and separate
// cleanup harness, synthetic durable intent and provider state; no live I/O.
{
 const {createHash}=await import('node:crypto');
 const {generateKeyPair,exportJWK,SignJWT}=await import('jose');
 const {privateKey,publicKey}=await generateKeyPair('ES256'),jwk={...await exportJWK(publicKey),kid:'fixture',alg:'ES256'};
 const uid=n=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
 const subject=uid(1),machineSession=uid(2),principal=uid(3),actorSession=uid(4),submissionId=uid(5),destinationId=uid(6),reservationId=uid(7),slotId=uid(8),attachmentId=uid(9),objectId=uid(10),transferAttemptId=uid(11),cleanupSubject=uid(12),cleanupKey=uid(13),draft=uid(14),sessionId=uid(15);
 const origin='https://example.supabase.co',userToken='fixture-user-token-000000000000',providerId='fixture-multipart-generation',mime='application/pdf';
 const store={destinationId,accountId:'fixture-account',bucketId:'fixture-bucket',prefix:'review/',keyId:'fixture-transfer-key',applicationKey:'synthetic-transfer-secret-123'};
 const cleanupStore={...store,keyId:'fixture-multipart-cleanup-key',applicationKey:'synthetic-multipart-cleanup-secret-123'};
 const name=store.prefix+destinationId+'/'+objectId;
 const machine=(purpose,subject)=>({reviewed:true,issuanceReviewed:true,url:origin,publishableKey:'sb_publishable_fixture',purpose,subject,email:purpose+'@example.invalid',password:'x'.repeat(40)});
 const flags=Object.fromEntries(['API','PUBLIC_API','STORAGE_ROUTES','ORGANIZATION','GROUP_DIRECTORY','GROUP_INTAKE','DATA_INTAKE','DATA_PROCESSING','ATTACHMENT_PLANNING'].map(x=>['TALAWORKS_WORKER_'+x+'_REVIEWED','true']));
 const auth={authorization:'Bearer '+userToken,origin:'https://app.example.test','cf-connecting-ip':'192.0.2.1'};
 for(const scenario of ['applicant-commit','staff-reconcile-commit','staff-cleanup-recovery']){
  const staff=scenario.startsWith('staff'),recover=scenario==='staff-cleanup-recovery',loseFinish=staff;
  const mode=staff?'byos':'talaworks_managed',fingerprint=createHash('sha256').update(JSON.stringify([staff?'b2-native-v4':'b2-native-v4-managed',destinationId,store.accountId,store.bucketId,store.prefix+destinationId+'/'])).digest('hex');
  const manifest=[{destinationId,mode,fingerprint}],size=staff?10*1024*1024:5000001,bytes=Buffer.alloc(size,65),sha256=createHash('sha256').update(bytes).digest('hex');
  const partBytes=Math.min(size-1,8*1024*1024),g={bytes:size,partBytes,partCount:Math.ceil(size/partBytes)},expiresAt=Date.now()+300000;
  const target={...g,sessionId,objectId,destinationId,sha256,expiresAt};
  const intents=Array.from({length:g.partCount},(_,index)=>{
   const offset=index*partBytes,b=bytes.subarray(offset,Math.min(offset+partBytes,size));
   return {partNumber:index+1,offset,bytes:b.length,sha1:createHash('sha1').update(b).digest('hex'),sha256:createHash('sha256').update(b).digest('hex')};
  });
  const storageCfg={review:{enabled:true,reviewed:true,fileLifecycle:true,multipart:true,staffPages:staff,staffTransfers:staff,staffMultipart:staff},machine:machine('transfer',subject),[staff?'byos':'managed']:[store]};
  const cleanupCfg={review:{enabled:true,reviewed:true,multipart:true},machine:machine('cleanup',cleanupSubject),mode,multipart:cleanupStore,transferInventory:{subject,keyIds:[store.keyId]}};
  const revision=3,caseRevision=staff?7:3,receipt={attachmentId,submissionId,slotId,revision:4,bytes:size,mime,...(staff?{draftId:draft}:{})};
  const base='https://talaworks-api.ceintelly.com/api/v1/data-submissions/'+submissionId;
  const route=base+(staff?'/output-drafts/'+draft+'/output-reservations':'/attachment-reservations')+'/'+reservationId+'/multipart';
  const rpc='tw_attachment_http_'+(staff?'staff_':'')+'multipart_';
  const events=[],tokens=new Map(),parts=new Map();
  let issuance=0,state='start_pending',provider='absent',started=false,confirmed=0,pending=null,finished=false,committed=false,cleanupRequested=false,cleanupState='none',released=false,lostFinish=false,lostCommit=false;
  const progress=()=>({...g,sessionId,state,confirmedParts:confirmed,confirmedBytes:Math.min(size,confirmed*partBytes),pendingPart:pending});
  const work=(action,partAttemptId=null)=>({action,progress:progress(),target,transferAttemptId,fingerprint,mode,providerId:state==='start_pending'?null:providerId,partAttemptId,intents:action==='finish'?intents:[],finished});
  const cleanupWork=action=>({action,cleanupKey:action==='recovery_required'?null:cleanupKey,cleanupKind:action==='recovery_required'?null:'delete',providerId,transferAttemptId,mode,fingerprint,target});
  const file=action=>({accountId:store.accountId,bucketId:store.bucketId,fileName:name,action,contentLength:action==='start'?0:size,contentType:'application/octet-stream',contentSha1:'none',fileId:providerId,fileInfo:{tw_session_id:sessionId,tw_sha256:sha256}});
  const outboundService=async req=>{
   const u=new URL(req.url),op=u.pathname.split('/').at(-1),authorization=req.headers.get('authorization');
   events.push(op);
   if(u.origin===origin){
    if(op==='user'){
     assert.equal(authorization,'Bearer '+userToken);return Response.json({id:principal,email:'fixture@example.invalid',email_confirmed_at:'2026-01-01',is_anonymous:false});
    }
    if(op==='tw_c2_session'){
     assert.equal(authorization,'Bearer '+userToken);return Response.json(nativeSession(principal,actorSession));
    }
    if(op==='token'){
     assert.equal(u.search,'?grant_type=password');assert.equal(authorization,null);
     const a=await req.json(),purpose=a.email==='transfer@example.invalid'?'transfer':'cleanup',sub=purpose==='transfer'?subject:cleanupSubject,now=Math.floor(Date.now()/1000);
     assert.deepEqual(a,{email:purpose+'@example.invalid',password:'x'.repeat(40)});
     const token=await new SignJWT({iss:origin+'/auth/v1',aud:'authenticated',role:'tw_attachment_http_'+purpose,sub,session_id:machineSession,is_anonymous:false,iat:now,exp:now+240,jti:'fixture-'+(++issuance)}).setProtectedHeader({alg:'ES256',kid:'fixture'}).sign(privateKey);
     tokens.set('Bearer '+token,purpose);return Response.json({access_token:token,refresh_token:'fixture-refresh-'+issuance,token_type:'bearer',user:{id:sub}});
    }
    if(op==='jwks.json'){assert.equal(authorization,null);return Response.json({keys:[jwk]});}
    const a=await req.json();
    if(tokens.get(authorization)==='cleanup'){
     assert.equal(a.p_session,sessionId);assert.equal(a.p_destination,destinationId);assert.equal(a.p_fingerprint,fingerprint);assert.equal(a.p_mode,mode);assert.equal(Object.hasOwn(a,'p_actor'),false);
     if(!cleanupRequested)return Response.json({code:'42501'},{status:403});
     if(op==='tw_attachment_http_multipart_cleanup_begin'){
      if(!finished)return Response.json(cleanupWork('recovery_required'));
      const action=cleanupState==='none'?'delete':cleanupState;if(action==='delete')cleanupState='verify_absence';
      return Response.json(cleanupWork(action));
     }
     if(op==='tw_attachment_http_multipart_recovery_target')return Response.json({kind:'finish',work:cleanupWork('recovery_required'),partAttemptId:null,intent:null});
     if(op==='tw_attachment_http_multipart_record_recovered'){
      assert.equal(a.p_kind,'finish');assert.equal(a.p_provider,providerId);assert.equal(a.p_bytes,size);assert.equal(a.p_sha256,sha256);assert.equal(provider,'upload');finished=true;return Response.json(progress());
     }
     if(op==='tw_attachment_http_multipart_cleanup_absent'){
      assert.equal(provider,'absent');assert.equal(a.p_key,cleanupKey);assert.equal(a.p_provider,providerId);cleanupState='confirmed';return Response.json(cleanupWork('confirmed'));
     }
     assert.equal(op,'tw_attachment_http_multipart_release_capacity');assert.equal(cleanupState,'confirmed');released=true;
     return Response.json({sessionId,released:true,bytes:size,revision:4});
    }
    assert.equal(tokens.get(authorization),'transfer');assert.ok(op.startsWith(rpc),op);assert.deepEqual(a.p_manifest,manifest);
    const kind=op.slice(rpc.length);
    if(kind==='record'){
     assert.equal(Object.hasOwn(a,'p_actor'),false);assert.equal(a.p_session,sessionId);assert.equal(a.p_attempt,transferAttemptId);assert.equal(a.p_object,objectId);assert.equal(a.p_destination,destinationId);assert.equal(a.p_provider,providerId);assert.equal(a.p_fingerprint,fingerprint);assert.equal(a.p_mode,mode);
     if(a.p_kind==='start'){assert.equal(provider,'start');state='uploading';}
     else if(a.p_kind==='part'){
      const i=intents[confirmed];assert.equal(a.p_part_attempt,uid(100+i.partNumber));assert.equal(a.p_number,i.partNumber);assert.equal(a.p_bytes,i.bytes);assert.equal(a.p_sha1,i.sha1);assert.equal(a.p_sha256,i.sha256);assert.ok(parts.has(i.partNumber));confirmed++;pending=null;
     }else{assert.equal(a.p_kind,'finish');assert.equal(provider,'upload');assert.equal(a.p_bytes,size);assert.equal(a.p_sha256,sha256);finished=true;}
     return Response.json(progress());
    }
    assert.equal(a.p_actor,principal);assert.equal(a.p_actor_session,actorSession);assert.equal(a.p_submission,submissionId);assert.equal(a.p_draft,staff?draft:null);assert.equal(a.p_res,reservationId);assert.equal(a.p_case_revision,caseRevision);assert.equal(a.p_revision,revision);
    if(kind==='begin'){assert.equal(started,false);started=true;return Response.json(work('start'));}
    assert.equal(a.p_session,sessionId);
    if(kind==='lookup')return Response.json(committed?receipt:null);
    if(kind==='commit'){
     assert.ok(finished&&provider==='upload'&&!cleanupRequested);assert.equal(a.p_generation,providerId);assert.equal(a.p_bytes,size);assert.equal(a.p_sha256,sha256);assert.equal(a.p_expires_ms,expiresAt);committed=true;
     if(staff&&!lostCommit){lostCommit=true;return Response.json({code:'synthetic-lost-acknowledgement'},{status:503});}
     return Response.json(receipt);
    }
    assert.equal(kind,'work');
    if(a.p_kind==='status')return Response.json(work('status'));
    if(a.p_kind==='part'){
     const i=intents[a.p_part-1];assert.ok(i);assert.deepEqual([a.p_offset,a.p_bytes,a.p_sha1,a.p_sha256],[i.offset,i.bytes,i.sha1,i.sha256]);
     if(confirmed>=i.partNumber)return Response.json(work('confirmed',uid(100+i.partNumber)));
     assert.equal(i.partNumber,confirmed+1);
     const action=pending===i.partNumber?'reconcile':'write';pending=i.partNumber;return Response.json(work(action,uid(100+i.partNumber)));
    }
    assert.equal(a.p_kind,'finish');assert.equal(confirmed,g.partCount);
    const action=finished?'finished':state==='finalize_pending'?'reconcile_finish':'finish';state='finalize_pending';return Response.json(work(action));
   }
   if(op==='b2_authorize_account'){
    const isCleanup=authorization==='Basic '+Buffer.from(cleanupStore.keyId+':'+cleanupStore.applicationKey).toString('base64');
    if(!isCleanup)assert.equal(authorization,'Basic '+Buffer.from(store.keyId+':'+store.applicationKey).toString('base64'));
    return Response.json({accountId:store.accountId,authorizationToken:isCleanup?'cleanup-provider-token':'transfer-provider-token',apiInfo:{storageApi:{apiUrl:'https://api001.backblazeb2.com',downloadUrl:'https://f001.backblazeb2.com',allowed:{buckets:[{id:store.bucketId}],namePrefix:store.prefix+destinationId+'/',capabilities:isCleanup?['listFiles','deleteFiles','listBuckets','writeFiles']:['listFiles','readFiles','writeFiles','listBuckets']}}}});
   }
   if(op==='b2_download_file_by_id'){
    assert.equal(authorization,'transfer-provider-token');assert.ok(finished&&provider==='upload');assert.equal(u.searchParams.get('fileId'),providerId);
    return new Response(bytes,{headers:{'X-Bz-File-Id':providerId,'X-Bz-File-Name':name,'Content-Length':String(size)}});
   }
   if(u.hostname==='pod-fixture.backblaze.com'){
    assert.equal(authorization,'fixture-part-token');assert.equal(u.pathname,'/b2api/v4/b2_upload_part/'+providerId+'/fixture');
    const i=intents[Number(req.headers.get('x-bz-part-number'))-1],body=Buffer.from(await req.arrayBuffer());
    assert.equal(pending,i.partNumber);assert.equal(provider,'start');assert.equal(parts.has(i.partNumber),false);assert.equal(req.headers.get('x-bz-content-sha1'),i.sha1);assert.equal(body.length,i.bytes);assert.equal(createHash('sha256').update(body).digest('hex'),i.sha256);
    const row={fileId:providerId,partNumber:i.partNumber,contentLength:i.bytes,contentSha1:i.sha1};parts.set(i.partNumber,row);return Response.json(row);
   }
   const a=await req.json();
   if(op==='b2_list_buckets')return Response.json({buckets:[{bucketId:store.bucketId,bucketType:'allPrivate'}]});
   if(op==='b2_list_unfinished_large_files'){assert.equal(a.namePrefix,name);return Response.json({files:provider==='start'?[file('start')]:[],nextFileId:null});}
   if(op==='b2_list_file_versions'){assert.equal(a.prefix,name);return Response.json({files:provider==='absent'?[]:[file(provider)],nextFileId:null,nextFileName:null});}
   if(op==='b2_start_large_file'){
    assert.ok(started&&provider==='absent');assert.equal(authorization,'transfer-provider-token');assert.deepEqual(a,{bucketId:store.bucketId,fileName:name,contentType:'application/octet-stream',fileInfo:{tw_session_id:sessionId,tw_sha256:sha256}});provider='start';return Response.json(file('start'));
   }
   if(op==='b2_list_parts'){
    assert.equal(a.fileId,providerId);const rows=[...parts.values()].filter(x=>x.partNumber>=a.startPartNumber),selected=rows.slice(0,a.maxPartCount);
    return Response.json({parts:selected,nextPartNumber:rows.length>selected.length?rows[selected.length].partNumber:null});
   }
   if(op==='b2_get_upload_part_url'){assert.equal(a.fileId,providerId);return Response.json({fileId:providerId,authorizationToken:'fixture-part-token',uploadUrl:'https://pod-fixture.backblaze.com/b2api/v4/b2_upload_part/'+providerId+'/fixture'});}
   if(op==='b2_finish_large_file'){
    assert.equal(authorization,'transfer-provider-token');assert.equal(provider,'start');assert.equal(state,'finalize_pending');assert.deepEqual(a,{fileId:providerId,partSha1Array:intents.map(i=>i.sha1)});provider='upload';
    if(loseFinish&&!lostFinish){lostFinish=true;return Response.json({error:'synthetic lost acknowledgement'},{status:503});}
    return Response.json(file('upload'));
   }
   if(op==='b2_get_file_info'){assert.equal(a.fileId,providerId);assert.equal(provider,'upload');return Response.json(file('upload'));}
   assert.equal(op,'b2_delete_file_version');assert.equal(authorization,'cleanup-provider-token');assert.ok(cleanupRequested&&finished&&!committed);assert.deepEqual(a,{fileName:name,fileId:providerId});provider='absent';return Response.json({fileName:name,fileId:providerId});
  };
  const common={modules:true,modulesRoot:process.env.WORKERS_TEST_DIR,compatibilityDate:'2026-07-30',compatibilityFlags:['nodejs_compat','enable_nodejs_http_server_modules'],cf:false,host:'127.0.0.1',outboundService};
  const runtime=new Miniflare({...common,scriptPath:resolve(process.env.WORKERS_TEST_DIR,'integrated-storage-test.mjs'),bindings:{...flags,INTEGRATED_STORAGE_FIXTURE:JSON.stringify(storageCfg)},ratelimits:{TALAWORKS_STORAGE_RATE_LIMITER:{namespace_id:'12360',simple:{limit:50,period:60}}}});
  const cleanup=new Miniflare({...common,scriptPath:resolve(process.env.WORKERS_TEST_DIR,'integrated-cleanup-test.mjs'),bindings:{INTEGRATED_CLEANUP_FIXTURE:JSON.stringify(cleanupCfg)}});
  try{
   const rev={'x-talaworks-draft-revision':String(revision),'x-talaworks-case-revision':String(caseRevision)};
   const run=(suffix='',headers={},body)=>runtime.dispatchFetch(route+suffix,{method:'POST',headers:{...auth,...rev,...headers},...(body===undefined?{}:{body})});
   const ok=async r=>{assert.equal(r.status,200,await r.clone().text());return r.json();};
   assert.equal((await ok(await run())).state,'uploading');
   const scope='/'+sessionId;
   assert.equal((await ok(await run(scope+'/status'))).confirmedParts,0);
   // A wrong offset is rejected after read-only status, never a provider write.
   const first=intents[0],bad=await run(scope+'/part',{'content-type':'application/octet-stream','content-length':String(first.bytes),'x-talaworks-part-number':'1','x-talaworks-part-offset':'1'},bytes.subarray(0,first.bytes));
   assert.equal(bad.status,400);assert.equal(parts.size,0);
   for(const i of intents){
    const headers={'content-type':'application/octet-stream','content-length':String(i.bytes),'x-talaworks-part-number':String(i.partNumber),'x-talaworks-part-offset':String(i.offset)},part=bytes.subarray(i.offset,i.offset+i.bytes);
    assert.equal((await ok(await run(scope+'/part',headers,part))).confirmedParts,i.partNumber);
    if(i.partNumber===1){const n=events.length;assert.equal((await ok(await run(scope+'/part',headers,part))).confirmedParts,1);assert.equal(events.slice(n).some(x=>x.startsWith('b2_')),false);}
   }
   let r=await run(scope+'/finish');
   if(loseFinish){assert.equal(r.status,503,await r.clone().text());assert.equal(provider,'upload');assert.equal(finished,false);assert.equal(committed,false);}
   else{const finish=await ok(r);assert.equal(finish.uploadFinished,true);assert.equal(finish.progress.state,'finalize_pending');assert.equal(committed,false);}
   if(recover){
    // Simulate the canonical removal intent in the local fixture only.
    cleanupRequested=true;
    assert.deepEqual(await ok(await cleanup.dispatchFetch('https://ci.invalid/')),{status:'recovered',capacityReleased:false});
    assert.equal(finished,true);assert.equal(released,false);assert.equal(provider,'upload');
    const result=await ok(await cleanup.dispatchFetch('https://ci.invalid/'));assert.deepEqual(result,{status:'released',capacityReleased:true,receipt:{sessionId,released:true,bytes:size,revision:4}});
    const n=events.length;assert.deepEqual(await ok(await cleanup.dispatchFetch('https://ci.invalid/')),result);assert.equal(events.slice(n).some(x=>x.startsWith('b2_')),false);
    assert.equal(events.filter(x=>x==='b2_delete_file_version').length,1);assert.equal(committed,false);
   }else{
    if(loseFinish)assert.equal((await ok(await run(scope+'/finish'))).uploadFinished,true);
    r=await run(scope+'/commit');
    if(staff){assert.equal(r.status,503,await r.clone().text());assert.equal(committed,true);const n=events.length;assert.deepEqual(await ok(await run(scope+'/commit')),receipt);assert.equal(events.slice(n).some(x=>x.startsWith('b2_')),false);}
    else assert.deepEqual(await ok(r),receipt);
    const n=events.length;assert.deepEqual(await ok(await run(scope+'/commit')),receipt);assert.equal(events.slice(n).some(x=>x.startsWith('b2_')),false);
    assert.equal(events.filter(x=>x==='b2_download_file_by_id').length,1);assert.equal(events.filter(x=>x===rpc+'commit').length,1);
   }
   assert.equal(events.filter(x=>x==='b2_start_large_file').length,1);assert.equal(events.filter(x=>x==='b2_finish_large_file').length,1);assert.equal(parts.size,g.partCount);
   assert.equal(events.filter(x=>x==='b2_get_upload_part_url').length,g.partCount);
   assert.ok(events.indexOf(rpc+'begin')<events.indexOf('b2_start_large_file'));
   console.log('INTEGRATED MULTIPART: '+scenario+' '+size+' bytes passed');
  }finally{await runtime.dispose();await cleanup.dispose();}
 }
}

await import('./integrated-output.mjs');

await import('./integrated-concurrent-uploads.mjs');

await import('./integrated-admission-do.mjs');

await import('./integrated-checkpoint-do.mjs');

await import('./integrated-prepared-do.mjs');

await import('./integrated-concurrent-multipart.mjs');

await import('./integrated-download-bridge.mjs');

await import('./integrated-storage-admission-do.mjs');

await import('./integrated-execution-ledger-do.mjs');

await import('./integrated-synthetic-broker-do.mjs');

await import('./integrated-anchored-checkpoint-do.mjs');
