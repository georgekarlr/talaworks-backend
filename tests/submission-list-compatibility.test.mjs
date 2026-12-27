import test from 'node:test';
import assert from 'node:assert/strict';
import {submissionListResponse} from '../deployment/ceintelly/submission-list.mjs';

const list='/api/v1/data-submissions', pages='/api/v1/data-submission-pages';
const id='00000000-0000-4000-8000-000000000001';
const identity={groupName:'Business Permit',organizationName:'City',stageTitle:'Renew permit'};
const row={submissionId:id,receiptId:id,status:'submitted'};
const profile='application/json;profile=talaworks-submission-titles-v1, application/json';
const request=(path,accept='*/*',method='GET')=>new Request('https://fixture.test'+path,{method,headers:{accept}});

test('strict clients and title-aware clients can read the same receipts',async()=>{
  for(const path of [list,pages,pages+'/'+id]){
    for(const accept of ['*/*','application/json',profile]){
      const page=path===list?{}:{nextAfter:id};
      let calls=0;
      const res=await submissionListResponse(request(path,accept),path,()=>{
        calls++;
        return Response.json({...page,items:[{...row,identity},{status:'draft'}]},{
          headers:{'Vary':'Origin','access-control-allow-origin':'https://fixture.test','etag':'original'}
        });
      });
      assert.equal(calls,1);
      assert.match(res.headers.get('vary'),/Origin/);
      assert.match(res.headers.get('vary'),/Accept/);
      assert.equal(res.headers.get('cache-control'),'no-store');
      assert.equal(res.headers.get('access-control-allow-origin'),'https://fixture.test');
      if(accept!==profile)assert.equal(res.headers.get('etag'),null);
      assert.deepEqual(await res.json(),{...page,items:[accept===profile?{...row,identity}:row,{status:'draft'}]});
    }
  }
});

test('preserves failures, preflight, commands, detail and staff responses',async()=>{
  for(const [path,method,status] of [[list,'GET',403],[list,'GET',429],[list,'OPTIONS',204],
      [list,'POST',200],[list+'/'+id,'GET',200],['/api/v1/organizations/'+id+'/data-received','GET',200]]){
    const original=new Response(null,{status});
    assert.equal(await submissionListResponse(request(path,'*/*',method),path,()=>original),original);
  }
});
