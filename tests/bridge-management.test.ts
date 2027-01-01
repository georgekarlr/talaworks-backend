import test from 'node:test';
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {readFile} from 'node:fs/promises';
import {partnerFixture,base} from './partner-fixture.ts';
import {providerFixture} from './bridge-provider-fixture.mjs';
import {approvedPartner,nativeOwner,nativeVersion} from '../src/bridge/management.ts';
import {createBridgeHost,createLoginRoutes} from '../src/bridge/host.ts';
import {withPartnerManagement} from '../src/bridge/gateway.ts';

const origin=new URL(base).origin,site='https://app.invalid';
const organizationId=randomUUID(),groupId=randomUUID(),actor=randomUUID();
const url=origin+'/api/v1/organizations/'+organizationId+'/talabridge';
const headers={origin:site,'x-talaworks-contract':nativeVersion,authorization:'Bearer test','content-type':'application/json'};
const post=(input:object,extra:Record<string,string>={})=>new Request(url,{method:'POST',headers:{...headers,...extra},
  body:JSON.stringify({expectedActor:actor,...input})});
const cap=new Request(origin+'/api/v1/capabilities');

test('the optional gateway checks the exact origin, preflight, contract and credential boundary',async()=>{
  const native=async()=>Response.json({contractVersion:nativeVersion,capabilities:{dataProcessing:true}});
  assert.equal(withPartnerManagement(native),native);
  let calls=0;
  const gateway=withPartnerManagement(native,{origin,site,service:async req=>{
    calls++;
    assert.equal(req.redirect,'manual');
    assert.equal(req.headers.get('authorization'),'Bearer test');
    assert.equal(req.headers.get('unexpected'),null);
    assert.deepEqual(await req.json(),{expectedActor:actor,action:'list'});
    return Response.json({clients:[]});
  }});
  const flags=await (await gateway(cap)).json();
  assert.deepEqual(flags.capabilities,{dataProcessing:true,talaBridgeManagement:true});
  for(const extra of [{origin:site+'.invalid'},{cookie:'session=wrong'},{'x-talaworks-contract':'old'}] as Record<string,string>[])
    assert.equal((await gateway(post({action:'list'},extra))).status,403);
  const options=(list:string)=>gateway(new Request(url,{method:'OPTIONS',headers:{origin:site,
    'access-control-request-method':'POST','access-control-request-headers':list}}));
  assert.equal((await options('authorization,content-type,x-talaworks-contract')).status,204);
  assert.equal((await options('x-forwarded-for')).status,403);
  assert.equal(calls,0);
  const response=await gateway(post({action:'list'},{unexpected:'ignored'}));
  assert.equal(calls,1);
  assert.equal(response.headers.get('access-control-allow-origin'),site);
  assert.match(response.headers.get('cache-control')!,/no-store/);
  const redirect=withPartnerManagement(native,{origin,site,service:async()=>Response.redirect(site)});
  assert.equal((await redirect(post({action:'list'}))).status,503);
});

test('a native session must resolve the current owner of this exact active organization',async()=>{
  let active=true,org=organizationId;
  const owner=nativeOwner(origin,async req=>{
    assert.equal(req.url,origin+'/api/v1/organizations/'+organizationId);
    assert.equal(req.headers.get('authorization'),'Bearer test');
    assert.equal(req.redirect,'manual');
    return Response.json({organization:{organizationId:org,status:'active',ownerPrincipalId:actor},
      permissions:{isActiveOwner:active}});
  });
  const check=()=>owner('Bearer test',organizationId,new AbortController().signal);
  assert.equal(await check(),actor);
  active=false;await assert.rejects(check());
  active=true;org=randomUUID();await assert.rejects(check());
});

test('a failed audit rolls registration back, revocation works offline and existing installations upgrade',async t=>{
  const r=await partnerFixture(async()=>assert.fail());
  t.after(()=>r.db.close());
  await r.db.exec('DROP TABLE talabridge.enrollments,talabridge.management_log');
  await r.db.exec(await readFile(new URL('../src/bridge/upgrade-management.sql',import.meta.url),'utf8'));
  const f=await providerFixture(r,{organizationId,groupId},'applicant',['read'],'test-user',r.api,true);
  t.after(()=>f.close());
  const p=await approvedPartner('Records','Requests',f.config);
  const options={db:r.db,access:r.access,resolve:async()=>assert.fail(),admit:async()=>true};
  const service=createBridgeHost({...options,management:{partners:[p],owner:async()=>actor,
    person:async()=>({name:'Member',eligible:true})}});
  const list=post({action:'list'});
  assert.equal((await createBridgeHost(options)(list.clone())).status,404);
  const {clients:[item]}=await (await service(list)).json();
  const command=(action:string)=>service(post({action,client:item.id,revision:item.revision,confirm:true}));
  await r.db.exec('ALTER TABLE talabridge.management_log ADD CONSTRAINT stop_audit CHECK(false)');
  assert.equal((await command('register')).status,503);
  assert.equal((await r.db.query('SELECT id FROM talabridge.clients')).rows.length,0);
  await r.db.exec('ALTER TABLE talabridge.management_log DROP CONSTRAINT stop_audit');
  assert.equal((await command('register')).status,200);
  const binding=randomUUID();
  const routes=createLoginRoutes({partner:p,returnUrl:'https://portal.invalid/home',
    session:async()=>({binding,principalId:actor}),signedIn:async()=>assert.fail()});
  const start='https://portal.invalid/bridge/v1/onboarding/'+item.id+'/link';
  assert.equal((await routes(new Request(start,{method:'POST',headers:{origin:site}}))).status,403);
  const callback=await f.callback(binding,actor);
  r.state.consent=false;
  assert.equal((await routes(new Request(callback))).status,403);
  assert.equal((await r.db.query('SELECT id FROM talabridge.enrollments')).rows.length,0);
  r.state.consent=true;
  assert.equal((await routes(new Request(callback))).status,401);
  const pending=await f.callback(binding,actor);
  f.authority.metadata.issuer='https://elsewhere.invalid';
  assert.equal((await command('revoke_client')).status,200);
  f.authority.metadata={};
  assert.equal((await routes(new Request(pending))).status,401);
  assert.equal((await r.db.query('SELECT id FROM talabridge.enrollments')).rows.length,0);
});
