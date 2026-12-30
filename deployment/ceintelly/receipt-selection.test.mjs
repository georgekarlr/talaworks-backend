import test from 'node:test';
import assert from 'node:assert/strict';
import {submissionListResponse} from './submission-list.mjs';

const api='https://talaworks-api.ceintelly.com';
const origin='https://talaworks.ceintelly.com';
const [org,group,id]=Array.from({length:3},()=>crypto.randomUUID());
const path='/api/v1/organizations/'+org+'/data-received';
const profile='application/json;profile=talaworks-applicants-v1, application/json';
const selected='application/json;tw-receipt-v1='+group+'.'+id;
const header='X-TalaWorks-Receipt';
const make=(accept=selected,extra={},url=api+path,method='GET')=>new Request(url,{method,headers:{
  origin,accept,'x-talaworks-contract':'2026-11-30.v1',authorization:'Bearer synthetic',
  'cf-connecting-ip':'192.0.2.1',...extra
}});
const reply=(data={},headers={})=>Response.json(data,{headers:{
  'access-control-allow-origin':origin,'access-control-expose-headers':'Retry-After',
  'cache-control':'no-store',vary:'Origin',...headers
}});
const run=(req,dispatch)=>submissionListResponse(req,new URL(req.url).pathname,dispatch);

test('only a successful ordinary staff list offers selection without changing its body',async()=>{
  const list={items:[{submissionId:id,applicant:'Fixture'}]};
  const res=await run(make(profile),forward=>{
    assert.equal(forward.url,api+path);
    assert.match(forward.headers.get('accept'),/talaworks-closure-v1/);
    return reply(list);
  });
  assert.deepEqual(await res.json(),list);
  assert.equal(res.headers.get(header),'select-v1');
  assert.match(res.headers.get('access-control-expose-headers'),/Retry-After, X-TalaWorks-Receipt/i);
  for(const req of [make('*/*'),make(profile,{origin:'https://example.test'}),
    make(profile,{},api+path+'-pages'),make(profile,{authorization:''}),make(profile,{},api+path+'?a=1')]){
    assert.equal((await run(req,()=>reply(list))).headers.has(header),false);
  }
});

test('each selection is authorized again as one canonical GET, preserving scope and cancellation',async()=>{
  const row={submission:{organizationId:org,groupId:group,submissionId:id},applicant:'Fixture'};
  let calls=0;
  for(let i=0;i<2;i++){
    const controller=new AbortController();
    const req=new Request(make(),{signal:controller.signal});
    let signal;
    const res=await run(req,forward=>{
      calls++;
      assert.equal(forward.url,api+path+'/'+group+'/'+id);
      assert.equal(forward.method,'GET');
      assert.equal(forward.headers.get('accept'),profile);
      assert.equal(forward.redirect,'manual');
      for(const key of ['origin','authorization','cf-connecting-ip','x-talaworks-contract'])
        assert.equal(forward.headers.get(key),req.headers.get(key));
      signal=forward.signal;
      return reply(row);
    });
    assert.equal(calls,i+1);
    controller.abort();
    assert.ok(signal.aborted);
    assert.deepEqual(await res.json(),row);
    assert.match(res.headers.get(header),/^detail-v1;ms=\d+$/);
    assert.equal(res.headers.get('cache-control'),'no-store');
    assert.match(res.headers.get('vary'),/Origin, Accept/);
  }
});

test('malformed selection, foreign origin, device credentials and noncanonical URLs cannot dispatch a case',async()=>{
  for(const req of [make(selected+'.extra'),make(selected+', */*'),make(selected.replace(group,'bad')),
    make(selected.replace(id,'../commands')),make(selected,{cookie:'synthetic'}),
    make(selected,{'x-talaworks-device':'test'}),make(selected,{authorization:''}),
    make(selected,{origin:'https://example.test'}),make(selected,{'x-talaworks-contract':'old'}),
    make(selected,{},api+path+'?x'),make(selected,{},api+path+'-pages'),make(selected,{},'https://example.test'+path)]){
    const res=await run(req,()=>assert.fail('no dispatch'));
    assert.equal(res.status,400);
    assert.equal(res.headers.get('cache-control'),'no-store');
  }
});

test('denials and rate limits never retry or revert to the list, other methods keep the original handler',async()=>{
  for(const status of [401,403,404,429,503]){
    const failure=new Response(null,{status});
    let calls=0;
    assert.equal(await run(make(),()=>{calls++;return failure;}),failure);
    assert.equal(calls,1);
  }
  for(const method of ['OPTIONS','POST','DELETE']){
    const original=new Response(null,{status:204});
    assert.equal(await run(make(selected,{},api+path,method),forward=>{
      assert.equal(forward,undefined);return original;
    }),original);
  }
  for(const headers of [{'set-cookie':'fixture'},{'access-control-allow-origin':'*'}])
    assert.equal((await run(make(),()=>reply({},headers))).headers.has(header),false);
});
