import {readFileSync} from 'node:fs';
import assert from 'node:assert/strict';
const read = path => readFileSync(new URL('../../'+path, import.meta.url), 'utf8');
function section(file, start, end) {
  const sql = read('docs/sql/'+file+'.sql');
  const from = sql.indexOf(start), to = sql.indexOf(end,from);
  assert.ok(from>=0 && to>from);
  return sql.slice(from,to);
}

export function baseline(key) {
  return (read('tests/fixtures/retention-capacity.sql')+
    section('private-owner-files','CREATE FUNCTION tw_attachment_http_private.check_owner_space_v1','CREATE FUNCTION tw_identity.personal_storage_v1')+
    section('document-edits','CREATE OR REPLACE FUNCTION tw_identity.document_target_v1','-- The Worker signs')+
    section('rejected-file-reuse','-- A live reference','drop function pg_temp.tw_patch')+`
    insert into tw_attachment_http_private.owner_file_key_v1 values(true,decode('${key.toString('hex')}','hex'));
    insert into tw_attachment_http_private.managed_bucket_v1 values(true,'talaworks-production','test','bucket');
    insert into organizations values(gen_random_uuid(),'active');
    insert into groups select id,gen_random_uuid() from organizations;
    insert into organization_database_quota_v1 select id,500,true,'files' from organizations;
    insert into attachment_destinations select gen_random_uuid(),org_id,id,'talaworks_managed',150 from groups;
    insert into group_pool_v1 select id,org_id,group_id from attachment_destinations;
    insert into storage_attempt_budget_v2 values(true,500);
    insert into storage_destination_budget_v2 select id,quota_bytes from attachment_destinations;
    insert into managed_destination_bindings select id,'b2_native_v4','bound' from attachment_destinations;
    insert into tw_attachment_http_private.owner_files_v1 select id,'deleting',200 from organizations;
    insert into data_submissions select gen_random_uuid(),org_id,id,gen_random_uuid(),'submitted',now(),1 from groups;
    insert into data_case_workflow select id,'rejected',now()-interval '3 days' from data_submissions;
    insert into approval_output_reservations select id,50,null from attachment_destinations;
    insert into attachment_reservations select gen_random_uuid(),s.org_id,s.group_id,s.id,s.applicant_id,d.id,
      gen_random_uuid(),100,'application/pdf','test' from data_submissions s cross join attachment_destinations d;
    insert into committed_attachments select gen_random_uuid(),id from attachment_reservations;
    insert into storage_attempts_v2 select gen_random_uuid(),r.id,r.applicant_id,r.submission_id,r.destination_id,r.object_id,
     r.expected_bytes,r.expected_mime,r.expected_sha256,'talaworks_managed','bound','single','stored','version',now(),
     jsonb_build_object('attachmentId',c.id) from attachment_reservations r join committed_attachments c on c.reservation_id=r.id;
    insert into storage_dispatch_v2 select attempt_id,'acknowledged','ok' from storage_attempts_v2;
    insert into attachment_transfer_attempts select applicant_reservation_id,attempt_id,'committed',generation from storage_attempts_v2;
    insert into multipart_upload_sessions select object_id,id from attachment_reservations;
    insert into rejected_retention_v1 select org_id,id,1,now()-interval '2 days',gen_random_uuid() from groups;
    update organization_database_quota_v1 set additional_gb=100;
  `);
}

export const migration=read('docs/sql/retention-capacity.sql')+read('docs/sql/retention-claim-race.sql');
export const snapshot=read('docs/sql/retention-capacity-health.sql');
