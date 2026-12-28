// Exact live-reviewed public RPC surface; database authorization remains authoritative.
const anonymous = new Set(["tw_c2_version","tw_c2_annual_prices","tw_c2_issue_challenge","tw_c2_consume_challenge"]);
const authenticated = new Set(["tw_action_center_v1","tw_group_dashboard_v1","tw_c2_accept_invite","tw_c2_create_org","tw_c2_php_review","tw_c2_annual_payment_status","tw_c2_seat_priority","tw_c2_invite","tw_c2_invites","tw_c2_org_detail","tw_c2_orgs","tw_c2_revoke_member","tw_c2_session","tw_c3_group_directory_command","tw_c3_group_directory_create","tw_c3_group_directory_detail","tw_c3_group_directory_list","tw_c3_group_intake_command","tw_c3_group_intake_detail","tw_d1_create_draft","tw_d1_data_form","tw_d1_draft_command","tw_d1_intake_control","tw_d1_my_history","tw_d1_my_activity","tw_d1_my_list","tw_d1_my_page","tw_d1_my_repeat_status","tw_d1_my_submission","tw_d1_publish_rules","tw_d1_receipt_lookup","tw_d1_received","tw_d1_received_page","tw_d2_received_closure","tw_d1_set_intake","tw_d1_staff_command","tw_d1_staff_detail","tw_d2_acknowledge_output","tw_d2_attachment_plan","tw_d2_my_attachment_page","tw_d2_my_attachment_status","tw_d2_publish_attachment_rules","tw_d2_request_attachment_removal","tw_d2_save_attachment_plan","tw_d2_submitted_attachment_page","tw_d2_submitted_attachments"]);
export function allowedRpcPath(path:string, token:string|undefined):boolean {
  const prefix='/rest/v1/rpc/';
  if(!path.startsWith(prefix)) return false;
  const name=path.slice(prefix.length);
  return token ? authenticated.has(name)||name==='tw_c2_version' : anonymous.has(name);
}
