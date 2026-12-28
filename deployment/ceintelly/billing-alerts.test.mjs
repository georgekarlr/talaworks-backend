import test from 'node:test';
import assert from 'node:assert/strict';
import checkout from './tala.mjs';

const actor = crypto.randomUUID(), org = '00000000-0000-0000-0000-000000000000';
const origin = 'https://talaworks.ceintelly.com';
const session = {principal:{principalId:actor,accountState:'active'},session:{principalId:actor}};
const empty = {invitations:[],notices:[],roles:[]};
const notice = {organization:'Test organization',status:'waiting',count:1};
const invitation = {id:crypto.randomUUID(),org:crypto.randomUUID(),name:'Test',expires:'2027-01-01T00:00:00Z',version:1};

function fixture(t) {
  const calls = [];
  const f = {auth:session,authStatus:200,data:empty,status:200,calls};
  t.mock.method(globalThis,'fetch', async(url,init)=>{
    calls.push([url.split('/').at(-1),JSON.parse(init.body).p]);
    if(f.status===0)throw Error('offline');
    return Response.json(f.data,{status:f.status});
  });
  f.fetch = async(patch={})=>{
    const req = new Request(origin+'/ceintelly-qrph',{
      method:'POST',headers:{origin,authorization:'Bearer fixture','content-type':'application/json','cf-connecting-ip':'192.0.2.1'},
      body:JSON.stringify({org,expected:actor,action:'team',op:'alerts',...patch})});
    return checkout.fetch(req,{
      TW_TOKEN:'fixture',SUPABASE_PUBLISHABLE_KEY:'fixture',
      API:{async fetch(req){calls.push(new URL(req.url).pathname);return Response.json(f.auth,{status:f.authStatus})}},
      ORDERS:new Proxy({},{get(){calls.push('unexpected order operation');throw Error()}})
    });
  };
  return f;
}

test('only a verified actor can read a minimal summary, with no payment or entitlement calls',async t=>{
  const f=fixture(t);
  f.data={invitations:[invitation],notices:[{...notice,private:'secret'}],roles:[{staff:true}]};
  const r=await f.fetch({request:'approve',rights:['qr'],actor:crypto.randomUUID()});
  assert.equal(r.status,200);
  assert.equal(r.headers.get('cache-control'),'no-store');
  assert.deepEqual(await r.json(),{actor,invitationCount:1,notices:[notice]});
  assert.deepEqual(f.calls,['/api/v1/auth/session',['tw_billing_team',{data:{op:'mine'},actor,org}]]);
});
test('authoritative empty response and full team inbox are distinct',async t=>{
  const f=fixture(t);
  assert.deepEqual(await (await f.fetch()).json(),{actor,invitationCount:0,notices:[]});
  assert.deepEqual(await (await f.fetch({op:'mine'})).json(),empty);
});
test('wrong session, inactive actor, other scope or expected actor never reach the RPC',async t=>{
  const f=fixture(t);
  assert.equal((await f.fetch({expected:crypto.randomUUID()})).status,403);
  assert.equal((await f.fetch({org:crypto.randomUUID()})).status,403);
  f.auth={...session,session:{principalId:crypto.randomUUID()}};
  assert.equal((await f.fetch()).status,403);
  f.auth={...session,principal:{principalId:actor,accountState:'disabled'}};
  assert.equal((await f.fetch()).status,403);
  assert.deepEqual(f.calls,Array(4).fill('/api/v1/auth/session'));
});
test('session loss, denied grants, rate limits and transient errors stay distinct',async t=>{
  const f=fixture(t);
  for(const [code,status] of [[401,401],[403,403],[429,429],[500,503]]) {
    f.authStatus=code;
    assert.equal((await f.fetch()).status,status);
    f.authStatus=200;
    f.status=code;
    assert.equal((await f.fetch()).status,status);
    f.status=200;
  }
  for(const data of [{denied:true},{conflict:true}]) {
    f.data=data;
    assert.equal((await f.fetch()).status,403);
  }
  f.status=0;
  assert.equal((await f.fetch()).status,503);
});
test('malformed results cannot turn into a successful empty summary',async t=>{
  const f=fixture(t);
  for(const data of [null,{},{...empty,roles:null},{...empty,invitations:[{}]},...[
    [notice,notice],[{...notice,count:0}],[{...notice,count:1.5}],[{...notice,status:'paid'}],[{...notice,organization:' '}]
  ].map(notices=>({...empty,notices}))]){
    f.data=data;
    const r=await f.fetch();
    assert.equal(r.status,503);
    assert.deepEqual(await r.json(),{state:'unavailable'});
  }
});
test('ordinary delivery and ten-minute lifecycle checks retain separate cadence with empty fixtures',async t=>{
  const calls=[];
  const env={TW_TOKEN:'fixture',SUPABASE_PUBLISHABLE_KEY:'fixture',ORDERS:{
    pending:async()=>{calls.push('delivery');return []},
    operations:async()=>{calls.push('summary')}
  }};
  t.mock.method(globalThis,'fetch',async url=>{
    calls.push(url.split('/').at(-1));
    return Response.json([]);
  });
  for(let minute=1;minute<61;minute+=2)await checkout.scheduled({scheduledTime:minute*60000},env);
  assert.equal(calls.filter(x=>x==='delivery').length,30);
  for(const service of ['tw_notices_v1','tw_notice_summary_v1','summary','tw_lifecycle_v1'])
    assert.equal(calls.filter(x=>x===service).length,6);
  assert.equal(calls.length,54);
});
