import {test} from 'node:test';
import assert from 'node:assert/strict';
import {manageWorkflowStatusShare,publicWorkflowStatus} from '../src/workflow/workflow-status-sharing.ts';
const id=(n:number)=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
const scope={organizationId:id(1),groupId:id(2),applicationId:id(3),visitId:id(4),noticeId:id(5)};
const receipt={noticeId:id(5),visitId:id(4),allowed:true,linkId:id(6),expiresAt:'2030-01-01T00:00:00Z'};
const url='https://workspace.invalid/api/v1/public/workflow-status';
const post=(secret:unknown,headers={},path=url)=>new Request(path,{method:'POST',headers:{'Content-Type':'application/json',...headers},body:JSON.stringify({secret})});
test('only the create response carries a fresh secret and the repository receives its digest',async()=>{
 let stored:string|null=null;
 const created=await manageWorkflowStatusShare({async manage(q,hash){stored=hash;assert.equal('secret'in q,false);return receipt;}},{...scope,action:'create',confirm:true});
 assert.match(created.secret!,/^tw1\.[a-zA-Z0-9_-]{43}$/);
 assert.match(String(stored),/^[0-9a-f]{64}$/);
 const info=await manageWorkflowStatusShare({async manage(_,hash){assert.equal(hash,null);return receipt;}},{...scope,action:'inspect'});
 assert.equal(info.secret,null);
 const response=await publicWorkflowStatus({async status(hash){return hash===stored?{status:'approved'}:null;}},post(created.secret));
 assert.equal(response.status,200);
 assert.deepEqual(await response.json(),{status:'approved'});
 assert.match(response.headers.get('cache-control')!,/no-store/);
});
test('malformed or unconfirmed grants are refused before storage',async()=>{
 let calls=0;
 for(const q of [{...scope,action:'create'},{...scope,action:'create',confirm:true,secret:'chosen'},{...scope,action:'revoke',confirm:false,linkId:id(6)}]){
  await assert.rejects(manageWorkflowStatusShare({async manage(){calls++;}},q),/STATUS_LINK_UNAVAILABLE/);
 }
 assert.equal(calls,0);
});
test('public failures are indistinguishable, private fields never cross the boundary',async()=>{
 const secret='tw1.'+'A'.repeat(43);
 const repo={async status(){return {status:'approved',applicantId:id(5)};}};
 const denied=await Promise.all([post(secret),post('unknown'),post('x'.repeat(300)),new Request(url),post(secret,{cookie:'test'}),
  post(secret,{origin:'https://elsewhere.invalid'}),post(secret,{},url+'?ref=private')].map(r=>publicWorkflowStatus(repo,r)));
 denied.push(await publicWorkflowStatus({async status(){return null;}},post(secret)));
 denied.push(await publicWorkflowStatus({async status(){throw Error('private');}},post(secret)));
 for(const response of denied){
  assert.equal(response.status,404);
  assert.match(response.headers.get('cache-control')!,/no-store/);
  assert.equal(await response.text(),'{"error":"UNAVAILABLE"}');
 }
});
