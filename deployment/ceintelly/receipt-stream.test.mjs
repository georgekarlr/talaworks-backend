import assert from 'node:assert/strict';
import test from 'node:test';
import {deviceReceipt} from './receipt-stream.mjs';
import {submissionListResponse} from './submission-list.mjs';
import {serveDevice} from '../../src/workers/device-session.mjs';

const origin='https://talaworks.ceintelly.com';
const api='https://talaworks-api.ceintelly.com/api/v1';
const env={FRONTEND_ORIGIN:origin};
const ids=[crypto.randomUUID(),crypto.randomUUID(),crypto.randomUUID()];
const accept='application/x-ndjson;tw1='+ids.join('.').replaceAll('-','');
const path='/organizations/'+ids[0]+'/data-received/'+ids[1]+'/'+ids[2];
const contract='2026-11-30.v1';
const headers={origin,accept,'x-talaworks-contract':contract,'cf-connecting-ip':'192.0.2.1',
  'x-talaworks-device':crypto.randomUUID(),'content-type':'application/json',cookie:'fixture=private'};
const approved={'cache-control':'no-store','access-control-allow-origin':origin};
const credentials={...approved,'access-control-allow-credentials':'true','set-cookie':'fixture=rotated; Secure; HttpOnly'};
const session={renewalVersion:2,accessToken:crypto.randomUUID()};
const refresh='/auth/device/refresh';
const request=(diff={},route=refresh)=>new Request(api+route,{method:'POST',headers:{...headers,...diff},body:'{}'});
const renewed=()=>Response.json(session,{headers:credentials});
const reply=(data,extra={})=>Response.json(data,{headers:{...approved,...extra}});
async function frames(response){
  assert.equal(response.headers.get('content-type'),'application/x-ndjson');
  return (await response.text()).trim().split('\n').map(s=>JSON.parse(s));
}

test('session streams first while all three normal, scoped GETs are outstanding',async()=>{
  const input=request(),calls=[];
  let finish,started;
  const gate=new Promise(r=>{finish=r;});
  const ready=new Promise(r=>{started=r;});
  const response=await deviceReceipt(input,env,async req=>{
    if(req===input)return renewed();
    calls.push(req);
    if(calls.length===3)started();
    await gate;
    return submissionListResponse(req,new URL(req.url).pathname,async()=>reply({applicant:'fixture',ok:true}));
  });
  assert.equal(response.headers.get('set-cookie'),credentials['set-cookie']);
  assert.match(response.headers.get('cache-control'),/no-store/);
  const reader=response.body.getReader(),decoder=new TextDecoder();
  assert.deepEqual(JSON.parse(decoder.decode((await reader.read()).value)),session);
  await ready;
  assert.deepEqual(calls.map(r=>r.url),['/organizations','/capabilities',path].map(s=>api+s));
  for(const req of calls){
    assert.equal(req.method,'GET');
    assert.equal(req.redirect,'manual');
    assert.equal(req.headers.get('authorization'),'Bearer '+session.accessToken);
    assert.equal(req.headers.get('cf-connecting-ip'),headers['cf-connecting-ip']);
    assert.equal(req.headers.get('origin'),origin);
    assert.equal(req.headers.get('x-talaworks-contract'),contract);
    assert.equal(req.headers.has('cookie')||req.headers.has('x-talaworks-device'),false);
  }
  finish();
  const packet=JSON.parse(decoder.decode((await reader.read()).value));
  assert.equal(packet.path,path);
  assert.equal(packet.receipt.body.applicant,'fixture');
  assert.equal((await reader.read()).done,true);
});

test('only the approved session frame exposes a bounded first-response duration',async t=>{
  let clock=100;
  t.mock.method(Date,'now',()=>clock);
  for(const elapsed of [0,372,60000,-1,60001]){
    const r=await deviceReceipt(request(),env,async req=>{
      if(req.method!=='POST'){clock+=55;return reply({});}
      clock+=elapsed;
      return Response.json(session,{headers:{...credentials,'Access-Control-Expose-Headers':'X-Existing'}});
    });
    const valid=elapsed>=0&&elapsed<=60000;
    assert.equal(r.headers.get('X-TalaWorks-Restore-Ms'),valid?String(elapsed):null);
    assert.equal(r.headers.get('Access-Control-Expose-Headers'),valid?'X-Existing, X-TalaWorks-Restore-Ms':'X-Existing');
    assert.deepEqual((await frames(r))[0],session);
  }
});

test('noncanonical, wrong host, other origin, sign-in and old clients keep one ordinary request',async()=>{
  for(const req of [request({accept:'*/*'}),request({accept:accept+'/commands'}),request({accept:accept.toUpperCase()}),
    request({accept:accept.slice(0,-1)}),request({origin:'https://other.invalid'}),request({authorization:'fixture'}),
    request({},refresh+'?q'),request({},'/auth/device/sign-in'),request({},'/auth/device/sign-out'),
    new Request('https://example.invalid/api/v1'+refresh,request()),new Request(api+refresh,{headers,method:'OPTIONS'})]){
    let calls=0;
    const result=renewed();
    assert.equal(await deviceReceipt(req,env,()=>{calls++;return result;}),result);
    assert.equal(result.headers.has('X-TalaWorks-Restore-Ms'),false);
    assert.equal(calls,1);
  }
});

test('failed or unapproved renewal never starts a read',async()=>{
  for(const response of [401,403,429,503].map(status=>Response.json({},{status,headers:credentials})).concat(
    [reply(session),Response.json(session,{headers:{...credentials,'cache-control':'public'}}),
     Response.json(session,{headers:{...credentials,'access-control-allow-origin':'*'}})])){
    let calls=0;
    assert.equal(await deviceReceipt(request(),env,()=>{calls++;return response;}),response);
    assert.equal(response.headers.has('X-TalaWorks-Restore-Ms'),false);
    assert.equal(calls,1);
  }
});

test('each read keeps a denial or failure and cannot expose an unapproved body or retry',async()=>{
  for(const [response,status] of [
    ...[401,403,404,429,503].map(code=>[Response.json({private:true},{status:code,headers:approved}),code]),
    [Response.redirect('https://example.invalid/'),502],
    [reply({private:true},{'cache-control':'public'}),502],[reply({private:true},{'set-cookie':'other=1'}),502],
    [reply({private:true},{'access-control-allow-origin':'*'}),502],[null,503]
  ]){
    let calls=0;
    const [,row]=await frames(await deviceReceipt(request(),env,req=>{
      if(req.method==='POST')return renewed();
      if(!req.url.endsWith(path))return reply({});
      calls++;
      if(!response)throw Error();
      return response;
    }));
    assert.equal(calls,1);
    assert.deepEqual(row.receipt,{status});
    assert.equal(row.organizations.status,200);
  }
});

test('oversized successes use a standalone GET without embedding a partial case',async()=>{
  const [,row]=await frames(await deviceReceipt(request(),env,req=>
    req.method==='POST'?renewed():reply(req.url.endsWith(path)?{data:'a'.repeat(524289)}:{})));
  assert.deepEqual(row.receipt,{status:200,standalone:true});
});

test('the actual device handler denies an invalid cookie before any workspace request',async()=>{
  const config={...env,TALAWORKS_DEVICE_KEY:'2'.repeat(64),TALAWORKS_WORKER_SESSION_REVIEWED:'true'};
  let calls=0;
  const res=await deviceReceipt(request(),config,req=>{
    calls++;
    return serveDevice(req,config,origin,{gateway:{},credentials:{}},'refresh',
      async()=>'allowed',async request=>({request}));
  });
  assert.equal(res.status,401);
  assert.equal(calls,1);
  assert.match(res.headers.get('set-cookie'),/Max-Age=0/);
});
