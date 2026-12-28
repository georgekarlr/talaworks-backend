import test from 'node:test';
import assert from 'node:assert/strict';
import {allowedRpcPath} from '../src/http/rpc-policy.ts';
const path=(name:string)=>'/rest/v1/rpc/'+name;
test('public challenge and version calls require the intended identity class',()=>{
 for(const n of ['tw_c2_issue_challenge','tw_c2_consume_challenge']){
  assert.equal(allowedRpcPath(path(n),undefined),true);
  assert.equal(allowedRpcPath(path(n),'caller'),false);
 }
 assert.equal(allowedRpcPath(path('tw_c2_version'),undefined),true);
 assert.equal(allowedRpcPath(path('tw_c2_version'),'caller'),true);
});
test('authenticated RPCs require caller identity and exact reviewed names',()=>{
 for(const n of ['tw_action_center_v1','tw_group_dashboard_v1','tw_c2_session','tw_c3_group_directory_list','tw_d1_create_draft','tw_d2_received_closure','tw_d2_my_attachment_status','tw_d2_request_attachment_removal','tw_d2_acknowledge_output']){
  assert.equal(allowedRpcPath(path(n),'caller'),true);
  assert.equal(allowedRpcPath(path(n),undefined),false);
 }
});
test('private evidence and unknown operations cannot pass the HTTP policy',()=>{
 for(const n of ['tw_unreviewed','service_reserve_attachment','record_attachment_stored','tw_identity.service_reserve_attachment','tw_d2_my_attachment_status?x=1','tw_d2_my_attachment_status/','%74w_c2_version','worker_multipart_begin_cleanup']){
  assert.equal(allowedRpcPath(path(n),'caller'),false);
  assert.equal(allowedRpcPath(path(n),undefined),false);
 }
});
