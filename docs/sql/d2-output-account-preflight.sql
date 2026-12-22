-- Read-only comparison of selected deployed account and workflow definitions
-- and effective caller permissions against the disposable acceptance test.
select count(*)::int as routines,
 md5(string_agg(jsonb_build_array(n.nspname,p.proname,oidvectortypes(p.proargtypes),p.prorettype::regtype::text,
  p.proowner::regrole::text,p.prosecdef,p.provolatile,p.proconfig,p.prosrc,
  has_function_privilege('authenticated',p.oid,'execute'),has_function_privilege('anon',p.oid,'execute'),
  has_function_privilege('service_role',p.oid,'execute'))::text,',' order by n.nspname collate "C",p.proname collate "C")) as signature
from pg_proc p join pg_namespace n on p.pronamespace=n.oid
where (n.nspname='tw_identity' and p.proname in (
  'actor','bootstrap','member_of','group_directory_command',
  'group_directory_detail','group_directory_lock','group_directory_summary','data_staff_role',
  'native_applicant_eligible','data_rule_for_applicant','data_form','data_create_draft',
  'data_submission_projection','data_repeat_check','data_my_submission','data_my_list',
  'data_draft_command','validate_data_values','data_staff_list','data_staff_detail',
  'data_staff_command','data_my_history','require_data_intake','require_data_processing',
  'data_case_state','data_case_public_history'))
 or (n.nspname='public' and p.proname in (
  'tw_c3_group_directory_detail','tw_c3_group_directory_command','tw_c2_session','tw_d1_data_form',
  'tw_d1_create_draft','tw_d1_draft_command','tw_d1_my_submission','tw_d1_my_list',
  'tw_d1_received','tw_d1_staff_command','tw_d1_my_history','tw_d1_staff_detail'))
 or (n.nspname='tw_billing_private' and p.proname in ('annual_term_v1','roster_v1','access_v1'));
