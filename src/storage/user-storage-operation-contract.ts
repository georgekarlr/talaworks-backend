// Exact private signed payload inventory, not a public route.
export const USER_STORAGE_OPERATION_CONTRACT = {
  "tw_attachment_http_reserve": {
    "privateFunction": "user_reserve",
    "fields": [
      "p_bytes",
      "p_key",
      "p_manifest",
      "p_mime",
      "p_revision",
      "p_sha256",
      "p_slot",
      "p_submission"
    ],
    "returns": "jsonb"
  },
  "tw_attachment_http_read_target": {
    "privateFunction": "user_read_target",
    "fields": [
      "p_attachment",
      "p_manifest",
      "p_submission"
    ],
    "returns": "jsonb"
  },
  "tw_attachment_http_file_control": {
    "privateFunction": "user_file_control",
    "fields": [
      "p_group",
      "p_manifest",
      "p_org"
    ],
    "returns": "jsonb"
  },
  "tw_attachment_http_file_open": {
    "privateFunction": "user_file_open",
    "fields": [
      "p_group",
      "p_manifest",
      "p_org",
      "p_revision"
    ],
    "returns": "jsonb"
  },
  "tw_attachment_http_file_form": {
    "privateFunction": "user_file_form",
    "fields": [
      "p_group",
      "p_manifest",
      "p_org"
    ],
    "returns": "jsonb"
  },
  "tw_attachment_http_file_create": {
    "privateFunction": "user_file_create",
    "fields": [
      "p_group",
      "p_key",
      "p_manifest",
      "p_org",
      "p_version"
    ],
    "returns": "jsonb"
  },
  "tw_attachment_http_file_command": {
    "privateFunction": "user_file_command",
    "fields": [
      "p_command",
      "p_manifest",
      "p_revision",
      "p_submission",
      "p_values"
    ],
    "returns": "jsonb"
  },
  "tw_attachment_http_output_reserve": {
    "privateFunction": "user_output_reserve",
    "fields": [
      "p_bytes",
      "p_draft",
      "p_key",
      "p_manifest",
      "p_mime",
      "p_revision",
      "p_sha256",
      "p_slot",
      "p_submission"
    ],
    "returns": "jsonb"
  },
  "tw_attachment_http_released_output_page": {
    "privateFunction": "user_released_output_page",
    "fields": [
      "p_after",
      "p_limit",
      "p_manifest",
      "p_submission"
    ],
    "returns": "jsonb"
  },
  "tw_attachment_http_released_output_target": {
    "privateFunction": "user_released_output_target",
    "fields": [
      "p_attachment",
      "p_manifest",
      "p_submission"
    ],
    "returns": "jsonb"
  },
  "tw_attachment_http_staff_output_page": {
    "privateFunction": "user_staff_output_page",
    "fields": [
      "p_after",
      "p_case_revision",
      "p_discover",
      "p_limit",
      "p_manifest",
      "p_revision",
      "p_submission"
    ],
    "returns": "jsonb"
  },
  "tw_attachment_http_staff_output_command": {
    "privateFunction": "user_staff_output_command",
    "fields": [
      "p_case_revision",
      "p_command",
      "p_manifest",
      "p_submission"
    ],
    "returns": "jsonb"
  },
  "tw_attachment_http_v2_claim": {
    "privateFunction": "user_claim_v2",
    "fields": [
      "p_case_revision",
      "p_draft",
      "p_kind",
      "p_manifest",
      "p_res",
      "p_revision",
      "p_submission"
    ],
    "returns": "jsonb"
  },
  "tw_attachment_http_v2_spend": {
    "privateFunction": "user_spend_v2",
    "fields": [
      "p_action",
      "p_attempt",
      "p_intent",
      "p_length",
      "p_manifest",
      "p_operation",
      "p_part",
      "p_sequence",
      "p_sha1",
      "p_sha256"
    ],
    "returns": "boolean"
  },
  "tw_attachment_http_v2_observe_single": {
    "privateFunction": "user_observe_single_v2",
    "fields": [
      "p_attempt",
      "p_generation",
      "p_intent",
      "p_manifest",
      "p_operation",
      "p_result"
    ],
    "returns": "boolean"
  },
  "tw_attachment_http_v2_unknown_single": {
    "privateFunction": "user_unknown_single_v2",
    "fields": [
      "p_attempt",
      "p_intent",
      "p_manifest",
      "p_operation"
    ],
    "returns": "boolean"
  },
  "tw_attachment_http_v2_publish_single": {
    "privateFunction": "user_publish_single_v2",
    "fields": [
      "p_attempt",
      "p_bytes",
      "p_generation",
      "p_manifest",
      "p_mime",
      "p_sha256"
    ],
    "returns": "jsonb"
  },
  "tw_attachment_http_v2_receipt": {
    "privateFunction": "user_receipt_v2",
    "fields": [
      "p_attempt",
      "p_bytes",
      "p_case_revision",
      "p_draft",
      "p_kind",
      "p_manifest",
      "p_res",
      "p_revision",
      "p_sha256",
      "p_submission"
    ],
    "returns": "jsonb"
  },
  "tw_attachment_http_v2_multipart_discover": {
    "privateFunction": "user_multipart_discover_v2",
    "fields": [
      "p_case_revision",
      "p_draft",
      "p_manifest",
      "p_res",
      "p_revision",
      "p_submission"
    ],
    "returns": "jsonb"
  },
  "tw_attachment_http_v2_multipart_work": {
    "privateFunction": "user_multipart_work_v2",
    "fields": [
      "p_attempt",
      "p_case_revision",
      "p_draft",
      "p_manifest",
      "p_res",
      "p_revision",
      "p_submission"
    ],
    "returns": "jsonb"
  },
  "tw_attachment_http_v2_multipart_spend": {
    "privateFunction": "user_multipart_spend_v2",
    "fields": [
      "p_action",
      "p_attempt",
      "p_intent",
      "p_length",
      "p_manifest",
      "p_operation",
      "p_part",
      "p_parts",
      "p_provider",
      "p_sequence",
      "p_sha1",
      "p_sha256"
    ],
    "returns": "boolean"
  },
  "tw_attachment_http_v2_multipart_observe": {
    "privateFunction": "user_observe_multipart_v2",
    "fields": [
      "p_attempt",
      "p_generation",
      "p_intent",
      "p_manifest",
      "p_operation",
      "p_result"
    ],
    "returns": "boolean"
  },
  "tw_attachment_http_v2_multipart_unknown": {
    "privateFunction": "user_unknown_multipart_v2",
    "fields": [
      "p_attempt",
      "p_intent",
      "p_manifest",
      "p_operation"
    ],
    "returns": "boolean"
  },
  "tw_attachment_http_v2_multipart_publish": {
    "privateFunction": "user_publish_multipart_v2",
    "fields": [
      "p_attempt",
      "p_bytes",
      "p_generation",
      "p_manifest",
      "p_mime",
      "p_sha256"
    ],
    "returns": "jsonb"
  }
} as const;
