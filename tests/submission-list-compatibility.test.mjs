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

test('receipt author fields require a matching client on both history paths and staff commands',async()=>{
 const accept='application/json;profile=talaworks-receipt-authors-v1, application/json';
 const staff='/api/v1/organizations/'+id+'/data-received/'+id+'/'+id;
 const event={state:'approved',createdAt:'2026-12-27T15:02:00Z',reason:'OK'};
 const author={kind:'staff',name:'License desk'};
 for(const [path,method] of [[list+'/'+id+'/history','GET'],[staff,'GET'],[staff+'/commands','POST']]){
  for(const header of [profile,'*/*',accept]){
   const response=await submissionListResponse(request(path,header,method),path,()=>
    Response.json({workflow:{history:[{...event,author}]}}));
   assert.equal(response.headers.get('cache-control'),'no-store');
   assert.match(response.headers.get('vary'),/Accept/);
   assert.deepEqual((await response.json()).workflow.history,[header===accept?{...event,author}:event]);
  }
 }
});

test('applicant labels require an updated staff client, preserving closure and history support',async()=>{
 const accept='application/json;profile=talaworks-applicants-v1, application/json';
 const legacy='application/json;profile=talaworks-receipt-authors-v1, application/json';
 const list='/api/v1/organizations/'+id+'/data-received',detail=list+'/'+id+'/'+id;
 const applicant='Kai Santos · 1234567890';
 for(const header of [legacy,accept,'*/*']){
  for(const path of [list,list+'-pages',list+'-pages/'+id]){
   const res=await submissionListResponse(request(path,header),path,forward=>{
    if(header===accept)assert.match(forward.headers.get('Accept'),/talaworks-closure-v1/);
    return Response.json({items:[{applicant,submissionId:id}]});
   });
   assert.equal((await res.json()).items[0].applicant,header===accept?applicant:undefined);
  }
  for(const path of [detail,detail+'/commands']){
   const res=await submissionListResponse(request(path,header,path===detail?'GET':'POST'),path,()=>
    Response.json({applicant,workflow:{history:[{author:{name:'Desk'}}]}}));
   const data=await res.json();
   assert.equal(data.applicant,header===accept?applicant:undefined);
   assert.equal(data.workflow.history[0].author?.name,header==='*/*'?undefined:'Desk');
  }
 }
});
