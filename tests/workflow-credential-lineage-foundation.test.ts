import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
const read=(name:string)=>readFileSync(new URL('../docs/sql/'+name,import.meta.url),'utf8');
const foundation=read('disposable-d3-writer-fencing-foundation-rehearsal.sql');
const combined=read('disposable-d3-credential-lineage-rehearsal.sql');
const marker='-- Mandatory: rehearsal creates no persistent objects or function changes.\nROLLBACK;\n';
assert.ok(foundation.endsWith(marker));
const prefix=foundation.slice(0,-marker.length),lineage=combined.slice(prefix.length);
const tables=['namespaces','destinations','objects','sessions','nodes','events'];
test('exact Phase 3 foundation retained inside one rollback-only transaction',()=>{
 assert.ok(combined.startsWith(prefix));assert.equal((combined.match(/^BEGIN;$/gm)??[]).length,1);
 assert.equal((combined.match(/^ROLLBACK;$/gm)??[]).length,1);assert.match(combined,/ROLLBACK;\s*$/);
 assert.doesNotMatch(combined,/^\s*(COMMIT|GRANT)\b/im);assert.match(combined,/current_database\(\)<>'tw_d3_recovery_review'/);
});
test('six private review relations are unconditionally closed',()=>{
 assert.equal((lineage.match(/^CREATE TABLE tw_fencing_lineage_review\./gm)??[]).length,6);
 for(const t of tables){
  assert.ok(lineage.includes('ALTER TABLE tw_fencing_lineage_review.'+t+' ENABLE ROW LEVEL SECURITY;'));
  assert.ok(lineage.includes('REVOKE ALL ON TABLE tw_fencing_lineage_review.'+t+' FROM PUBLIC,'));
  for(const [trigger,fn] of [['lineage_review_only','deny_workflow_dispatch_record_v1'],['lineage_immutable','storage_deny_history_change_v2'],['lineage_no_truncate','storage_deny_history_change_v2']])
   assert.ok(lineage.split('\n').some(l=>l.startsWith('CREATE TRIGGER '+trigger+' ')&&l.includes(' ON tw_fencing_lineage_review.'+t+' ')&&l.endsWith('tw_identity.'+fn+'();')));
 }
 assert.doesNotMatch(lineage,/CREATE POLICY|CREATE (OR REPLACE )?FUNCTION/i);
});
test('global namespace, destination, physical object and session identity constraints',()=>{
 for(const fragment of ['namespace_digest text PRIMARY KEY','destination_id uuid PRIMARY KEY','object_id uuid PRIMARY KEY','physical_key_digest text NOT NULL UNIQUE','session_digest text PRIMARY KEY','REFERENCES tw_identity.attachment_destinations(org_id,group_id,id)','REFERENCES tw_identity.workflow_writer_fence_scopes_v1(object_id,org_id,group_id,destination_id,physical_key_digest)','REFERENCES tw_fencing_lineage_review.sessions(session_digest,namespace_digest,object_id,org_id)'])assert.ok(lineage.includes(fragment),fragment);
});
test('exact root, parent, multipart and object operation joins',()=>{
 for(const fragment of ['record_id uuid PRIMARY KEY','FOREIGN KEY(root_id,namespace_digest,credential_role,root_kind)','FOREIGN KEY(parent_id,namespace_digest,root_id,credential_role,parent_kind)','FOREIGN KEY(parent_id,namespace_digest,object_id,org_id,parent_session_digest)','FOREIGN KEY(record_id,object_id,org_id,object_operation_kind,request_digest,object_operation_class)','REFERENCES tw_identity.workflow_writer_fence_operations_v1(operation_id,object_id,org_id,operation_kind,operation_digest,operation_class)','PRIMARY KEY(namespace_digest,sequence),UNIQUE(record_id,kind),UNIQUE(barrier_id)','WHERE kind=\'begin-barrier\''])assert.ok(lineage.includes(fragment),fragment);
});
test('shared namespace cost remains unresolved; no extra tenant quota or activation',()=>{
 assert.doesNotMatch(lineage,/account_database_quota_v1\(|database_quota_scope_v1\(|enforcement_enabled|workflow_attachment_recovery_enabled/);
 assert.match(lineage,/nspname='tw_identity' AND c.relkind IN \('r','p'\)\)<>85/);
 assert.match(lineage,/nspname='tw_fencing_lineage_review' AND c.relkind IN \('r','p'\)\)<>6/);
});
