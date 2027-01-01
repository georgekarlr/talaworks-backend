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

const receiptId=crypto.randomUUID();
const streamed='application/x-ndjson;tw2='+[group,id,receiptId].map(s=>s.replaceAll('-','')).join('.');
const ids={organizationId:org,groupId:group,submissionId:id};
const submission={...ids,receiptId,revision:8,ruleVersion:2,status:'submitted',submittedAt:'2026-12-27T04:00:00Z',
  values:{'68a36f58-301a-4aed-a709-1b85ab82dd30':'Route'}};
const runtime={...ids,revision:8,ruleVersion:2,progress:{path:[]}};
const detailUrl=api+path+'/'+group+'/'+id;
const readLines=async res=>(await res.text()).trim().split('\n').map(s=>JSON.parse(s));

test('a negotiated first selection sends the detail before its signed staff form is available',async()=>{
  assert.ok(streamed.length<=128);
  assert.equal((await run(make(profile),()=>reply({items:[]}))).headers.get('x-talaworks-form'),'select-v1');
  for(const intakeMode of ['files','data_only']){
    const detail={submission:{...submission,intakeMode}};
    const gate=Promise.withResolvers();
    const calls=[];
    const response=await run(make(streamed),forward=>{
      calls.push(forward);
      if(forward.url===detailUrl)return reply(detail);
      return gate.promise;
    });
    assert.equal(response.headers.get('content-type'),'application/x-ndjson');
    assert.match(response.headers.get('cache-control'),/no-store/);
    assert.match(response.headers.get(header),/^detail-v1;ms=\d+$/);
    const reader=response.body.getReader();
    assert.deepEqual(JSON.parse(new TextDecoder().decode((await reader.read()).value)),detail);
    assert.deepEqual(calls.map(r=>[r.method,r.url]),[['GET',detailUrl],['POST',api+'/api/v1/form-runtime']]);
    const req=calls[1];
    for(const key of ['authorization','origin','cf-connecting-ip','x-talaworks-contract'])
      assert.equal(req.headers.get(key),calls[0].headers.get(key));
    assert.equal(req.headers.get('content-type'),'application/json');
    assert.deepEqual(await req.json(),{...ids,action:'read',staffWorkspace:true,expectedRevision:8,
      formUpdates:true,retries:true,followUps:true,...(intakeMode==='files'?{documents:true}:{})});
    gate.resolve(reply(runtime));
    assert.deepEqual(JSON.parse(new TextDecoder().decode((await reader.read()).value)),{status:200,body:runtime});
    assert.ok((await reader.read()).done);
  }
});

test('standard, stale, wrong-scope and unverified receipts cannot dispatch a form',async()=>{
  for(const change of [{values:{}},{groupId:id},{organizationId:id},{submissionId:org},{receiptId:id},
      {submittedAt:null},{status:'draft'},{revision:0},{ruleVersion:null},{intakeMode:'other'}]){
    let reads=0;
    const detail={submission:{...submission,...change}};
    const res=await run(make(streamed),()=>{reads++;return reply(detail);});
    assert.deepEqual(await res.json(),detail);
    assert.equal(reads,1);
  }
  for(const [accept,extra] of [[streamed+'x',{}],[streamed,{origin:'https://example.invalid'}],
      [streamed,{cookie:'fixture'}],[streamed,{'x-talaworks-device':'test'}]]){
    const res=await run(make(accept,extra),()=>assert.fail('unapproved dispatch'));
    assert.equal(res.status,400);
  }
  for(const status of [401,403,409,429,500]){
    let reads=0;
    const res=await run(make(streamed),()=>{reads++;return new Response(null,{status});});
    assert.equal(res.status,status);assert.equal(reads,1);
  }
});

test('form denials, stale results and unsafe responses end the stream without returning a body or retrying',async()=>{
  for(const [status,respond] of [[403,()=>Response.json({private:true},{status:403})],[429,()=>new Response(null,{status:429})],
    [502,()=>reply({...runtime,groupId:id})],[502,()=>reply({...runtime,ruleVersion:7})],[502,()=>reply({...runtime,revision:1})],
    [502,()=>reply(runtime,{'set-cookie':'test'})],[502,()=>reply(runtime,{'cache-control':'public'})],
    [502,()=>reply(runtime,{'access-control-allow-origin':'*'})],[503,()=>{throw Error('unavailable');}]]){
    let requests=0;
    const res=await run(make(streamed),forward=>{
      requests++;
      return forward.url===detailUrl?reply({submission}):respond();
    });
    assert.deepEqual(await readLines(res),[{submission},{status}]);
    assert.equal(requests,2);
  }
});

test('leaving a receipt aborts the pending signed form',async()=>{
  let signal;
  const res=await run(make(streamed),forward=>{
    if(forward.url===detailUrl)return reply({submission});
    signal=forward.signal;
    return new Promise((resolve,reject)=>signal.addEventListener('abort',()=>reject(signal.reason),{once:true}));
  });
  assert.equal(signal.aborted,false);
  await res.body.cancel();
  assert.equal(signal.aborted,true);
});
