import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
const read=(name:string)=>readFileSync(new URL('../docs/sql/'+name,import.meta.url),'utf8');
const draft=read('disposable-d3-writer-fencing-foundation-rehearsal.sql');
const prior=read('hosted-d3-workflow-unspent-retirement-candidate.sql');
const tables=["workflow_writer_fence_scopes_v1","workflow_writer_fences_v1","workflow_writer_fence_operations_v1","workflow_writer_fence_events_v1"];
const list=tables.map(t=>"'"+t+"'").join(',');
function definition(source:string,marker:string,tag:string){
 const start=source.indexOf(marker),a=source.indexOf(tag,start),end=source.indexOf(tag,a+tag.length);
 assert.ok(start>=0&&a>start&&end>a);
 return source.slice(start,end+tag.length)+';';
}
test('catalog rehearsal is local-only, rollback-only and not a deployment script',()=>{
 assert.match(draft,/current_database\(\)<>'tw_d3_recovery_review'/);
 assert.match(draft,/inet_server_addr\(\) IS NOT NULL/);
 assert.match(draft,/server_version_num/);assert.match(draft,/<>81/);assert.match(draft,/<>85/);
 assert.equal((draft.match(/^CREATE TABLE /gm)??[]).length,4);
 assert.match(draft,/ROLLBACK;\s*$/);assert.doesNotMatch(draft,/^\s*(COMMIT|GRANT)\b/im);
});
test('all four proposed relations have private ACLs, RLS and five closed/quota triggers',()=>{
 for(const t of tables){
  assert.ok(draft.includes('ALTER TABLE tw_identity.'+t+' ENABLE ROW LEVEL SECURITY;'));
  assert.ok(draft.includes('REVOKE ALL ON TABLE tw_identity.'+t+' FROM PUBLIC,'));
  for(const [name,fn] of [['fencing_immutable_v1','storage_deny_history_change_v2'],['fencing_no_truncate_v1','storage_deny_history_change_v2'],['fencing_review_only_v1','deny_workflow_dispatch_record_v1'],['zz_database_quota_v1','account_database_quota_v1'],['zz_database_quota_no_truncate_v1','deny_unmetered_database_truncate_v1']]){
   assert.ok(draft.split('\n').some(l=>l.startsWith('CREATE TRIGGER '+name+' ')&&l.includes(' ON tw_identity.'+t+' ')&&l.endsWith('tw_identity.'+fn+'();')));
  }
 }
});
test('global object/operation identity and composite scope references are retained',()=>{
 for(const fragment of ['object_id uuid PRIMARY KEY','physical_key_digest text NOT NULL UNIQUE','operation_id uuid PRIMARY KEY','PRIMARY KEY(object_id,sequence)','UNIQUE(operation_id,kind),UNIQUE(fence_id,kind)','REFERENCES tw_identity.storage_object_identity_v2(object_id,reservation_kind,reservation_id,destination_id,slot_id)','REFERENCES tw_identity.attachment_destinations(org_id,group_id,id)','REFERENCES tw_identity.workflow_removal_approvals_v1(job_id,attempt_id,org_id,reservation_id,destination_id,provider_id)','REFERENCES tw_identity.workflow_writer_fence_operations_v1(operation_id,object_id,org_id,fence_id,operation_digest)'])assert.ok(draft.includes(fragment),fragment);
});
test('quota bodies preserve existing logic; additions only extend tenant mapping and allowlist',()=>{
 const marker='CREATE OR REPLACE FUNCTION tw_identity.database_quota_scope_v1',tag='$scope$';
 assert.equal(definition(draft,marker,tag).replace("WHEN p_table IN ("+list+") THEN o:=(p_row->>'org_id')::uuid;\n ",'') ,definition(prior,marker,tag));
 const m='CREATE OR REPLACE FUNCTION tw_identity.account_database_quota_v1',mt='$function$';
 assert.equal(definition(draft,m,mt).replace(list+',',''),definition(prior,m,mt));
 const allowed=definition(draft,m,mt).match(/TG_TABLE_NAME NOT IN \(([^)]+)\)/)?.[1].split(',')??[];
 assert.equal(allowed.length,72);assert.equal(new Set(allowed).size,72);
});
