// Separate private operator inventory; never admitted by ordinary storage routes.
export const USER_RECOVERY_OPERATION_CONTRACT = {
 tw_attachment_http_recovery_open_user:{
  fields:['p_assertion','p_job'],publicRpc:'tw_user_recovery_open_v4',returns:'jsonb'
 },
 tw_attachment_http_recovery_observe_user:{
  fields:['p_assertion','p_digest','p_intent','p_job','p_operation','p_provider'],publicRpc:'tw_user_recovery_observe_v4',returns:'boolean'
 }
} as const;
