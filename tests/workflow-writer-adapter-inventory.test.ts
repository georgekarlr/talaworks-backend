import test from 'node:test';
import assert from 'node:assert/strict';
import {WRITER_ADAPTER_OPERATIONS,describeWriterAdapterReview as review} from '../src/storage/workflow-writer-adapter-inventory.ts';
test('exact finite inventory and unknown input denial',()=>{
 assert.equal(WRITER_ADAPTER_OPERATIONS.length,15);assert.equal(new Set(WRITER_ADAPTER_OPERATIONS).size,15);
 for(const value of [null,{},'constructor','__proto__','b2_hide_file','b2_upload_file/','B2_UPLOAD_FILE'])assert.equal(review('d3-workflow','transfer',value),undefined);
 assert.equal(review('constructor','transfer','b2_upload_file'),undefined);assert.equal(review('d3-workflow','constructor','b2_upload_file'),undefined);
});
test('authorization and bucket upload tokens are namespace obligations',()=>{
 for(const s of ['d2-applicant','d2-output','d3-workflow','diagnostic']){
  const a=review(s,'transfer','b2_authorize_account');assert.equal(a?.scope,'credential-namespace');assert.equal(a?.requirement,'credential-issuance-review');assert.equal(a?.writerClass,null);
 }
 const u=review('d3-workflow','transfer','b2_get_upload_url');assert.equal(u?.scope,'credential-namespace');assert.equal(u?.writerClass,'upload-token');assert.equal(u?.requirement,'token-issuance-review');
 assert.equal(review('d3-workflow','multipart-transfer','b2_get_upload_part_url')?.scope,'multipart-session');
});
test('all transfer families classify real mutations separately from token issue',()=>{
 for(const s of ['d2-applicant','d2-output','d3-workflow']){
  assert.equal(review(s,'transfer','b2_upload_file')?.writerClass,'single-upload');
  for(const [o,c] of [['b2_start_large_file','multipart-start'],['b2_upload_part','multipart-part'],['b2_finish_large_file','multipart-finish']]){
   assert.equal(review(s,'multipart-transfer',o)?.writerClass,c);assert.equal(review(s,'multipart-transfer',o)?.requirement,'writer-dispatch-review');
  }
  assert.equal(review(s,'transfer','b2_delete_file_version'),undefined);
 }
});
test('inspection and diagnostic do not classify mutations or upload-token issuance',()=>{
 for(const o of WRITER_ADAPTER_OPERATIONS){
  const i=review('d3-inspection','inspection',o),d=review('diagnostic','multipart-transfer',o);
  if(i)assert.equal(i.writerClass,null);if(d)assert.ok(o==='b2_authorize_account'||o==='b2_list_buckets');
 }
 assert.equal(review('d3-inspection','transfer','b2_authorize_account'),undefined);
});
test('legacy maintenance and exact D3 cleanup use different review obligations',()=>{
 assert.equal(review('maintenance','multipart-cleanup','b2_cancel_large_file')?.requirement,'writer-dispatch-review');
 assert.equal(review('maintenance','multipart-cleanup','b2_delete_file_version')?.writerClass,'delete-version');
 assert.equal(review('d3-cleanup','multipart-cleanup','b2_cancel_large_file')?.requirement,'exact-cleanup-spend-review');
 assert.equal(review('d3-cleanup','cleanup','b2_delete_file_version')?.requirement,'exact-cleanup-spend-review');
 assert.equal(review('d3-cleanup','multipart-cleanup','b2_delete_file_version'),undefined);
 assert.equal(review('d3-cleanup','cleanup','b2_cancel_large_file'),undefined);
 assert.equal(review('maintenance','multipart-cleanup','b2_get_upload_part_url'),undefined);
});
test('every recognized combination remains disabled and immutable',()=>{
 let recognized=0;
 for(const s of ['d2-applicant','d2-output','d3-workflow','maintenance','d3-inspection','d3-cleanup','diagnostic'])for(const r of ['transfer','multipart-transfer','inspection','cleanup','multipart-cleanup'])for(const o of WRITER_ADAPTER_OPERATIONS){
  const v=review(s,r,o);if(v){recognized++;assert.equal(v.execution,'disabled');assert.ok(Object.isFrozen(v));}
 }
 assert.ok(recognized>0);
});
