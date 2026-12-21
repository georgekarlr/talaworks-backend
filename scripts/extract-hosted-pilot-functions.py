#!/usr/bin/env python3
"""Extract exact reviewed definitions, not whole hosted migrations.

--fixture emits a limited subset for the disposable SQL runner.
--catalog emits a read-only body comparison query for the authorized project.
Neither mode opens a connection nor reads database records.
"""
import argparse
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]
SOURCES = {
    "docs/sql/d2-output-release-candidate.sql": (
        "tw_identity.output_draft_context",
        "tw_identity.output_transfer_context",
        "tw_identity.lock_output_draft",
        "tw_identity.guard_released_output",
        "tw_identity.guard_output_release_immutable",
        "tw_identity.mark_output_for_cleanup",
        "tw_identity.output_ready_for_release",
        "tw_identity.guard_output_release_insert",
        "tw_identity.approve_and_release_output",
        "tw_identity.guard_approval_output_decision",
    ),
    "docs/sql/d2-output-visibility-candidate.sql": (
        "tw_identity.released_output_scope",
        "tw_identity.released_output_rows",
        "tw_identity.released_output_list",
    ),
    "docs/sql/d2-output-staging-candidate.sql": (
        "tw_identity.destination_charged_bytes",
        "tw_identity.output_case_context",
        "tw_identity.create_output_draft",
        "tw_identity.record_output_stored",
        "tw_identity.commit_verified_output",
    ),
    "docs/sql/d2-staff-output-transfer-service-candidate.sql": (
        "tw_identity.require_output_draft_scope",
        "tw_identity.service_commit_verified_output",
    ),
    "docs/sql/hosted-machine-domain-rpcs-13d10f.sql": (
        "tw_identity.require_staff_output_runtime",
    ),
    "docs/sql/hosted-canonical-lifecycle-13d10l.sql": (
        "tw_identity.require_staff_output_transfer",
    ),
    "docs/sql/hosted-canonical-retention-inspection-13d10k.sql": (
        "tw_identity.storage_inspection_immutable_v2",
        "tw_attachment_http_private.inspection_job_v2",
        "tw_attachment_http_private.recovery_open_v2",
    ),
    "docs/sql/hosted-closed-removal-authorization-13d20e.sql": (
        "tw_identity.guard_storage_removal_job_v3",
        "tw_identity.request_committed_draft_removal_v3",
        "tw_identity.approve_committed_draft_removal_v3",
        "tw_identity.spend_committed_draft_removal_v3",
    ),
    "docs/sql/hosted-canonical-publication-13d10i.sql": (
        "tw_identity.commit_verified_attachment",
        "tw_identity.storage_single_record_v2",
        "tw_identity.storage_publish_single_v2",
        "tw_identity.storage_publish_multipart_v2",
        "tw_identity.storage_multipart_live_v2",
        "tw_identity.storage_receipt_v2",
    ),
    "docs/sql/d2-attachment-transfer-candidate.sql": (
        "tw_identity.attachment_transfer_context",
        "tw_identity.record_attachment_stored",
    ),
    "docs/sql/d2-attachment-planning-candidate.sql": (
        "tw_identity.require_attachment_planning",
    ),
    "docs/sql/review-storage-identifier-compatibility-phase-49d8.sql": (
        "tw_identity.storage_observe_v2",
        "tw_attachment_http_private.recovery_observe_v2",
        "tw_identity.multipart_record_started",
        "tw_identity.multipart_record_evidence",
    ),
    "docs/sql/hosted-canonical-operations-13d10h.sql": (
        "tw_identity.storage_lock_budget_v2",
        "tw_identity.storage_spend_v2",
    ),
    "docs/sql/d2-multipart-ledger-candidate.sql": (
        "tw_identity.multipart_progress",
        "tw_identity.multipart_confirm_part",
        "tw_identity.require_multipart_ledger",
    ),
    "docs/sql/hosted-organization-database-quota-13d17.sql": (
        "tw_identity.database_quota_row_bytes_v1",
    ),
    "docs/sql/hosted-atomic-removal-finalization-13d20f.sql": (
        "tw_identity.database_quota_scope_v1",
        "tw_identity.removal_observation_digest_v3",
        "tw_identity.removal_attempt_finalization_allowed_v3",
        "tw_identity.removal_reservation_finalization_allowed_v3",
        "tw_identity.storage_guard_attempt_v2",
        "tw_identity.storage_retain_attempt_charge_v2",
        "tw_identity.removal_target_v3",
    ),
    "docs/sql/review-removal-replay-alias-phase-49d11.sql": (
        "tw_identity.record_committed_draft_removal_v3",
    ),
    "docs/sql/hosted-machine-subject-isolation-13d11a.sql": (
        "tw_identity.actor",
        "tw_identity.bootstrap",
    ),
    "docs/sql/hosted-paid-data-only-admission-13d20g.sql": (
        "tw_billing_private.paid_database_term_matches_v2",
        "tw_identity.data_only_quota_essential_v2",
        "tw_identity.enable_paid_data_only_quota_v2",
    ),
    "docs/sql/hosted-paid-file-quota-admission-13d20h.sql": (
        "tw_billing_private.paid_managed_bytes_v3",
        "tw_identity.file_quota_completion_v3",
        "tw_identity.require_paid_file_allocation_v3",
        "tw_identity.account_database_quota_v1",
        "tw_identity.guard_data_only_quota_activation_v2",
        "tw_identity.enable_paid_file_quota_v3",
    ),
}
FIXTURE = {
    "tw_identity.actor",
    "tw_identity.bootstrap",
    "tw_billing_private.paid_database_term_matches_v2",
    "tw_identity.data_only_quota_essential_v2",
    "tw_billing_private.paid_managed_bytes_v3",
}

QUOTA = {
    "tw_identity.database_quota_row_bytes_v1",
    "tw_identity.database_quota_scope_v1",
    "tw_identity.file_quota_completion_v3",
    "tw_identity.require_paid_file_allocation_v3",
    "tw_identity.account_database_quota_v1",
}

ENROLLMENT = {
    "tw_identity.enable_paid_data_only_quota_v2",
    "tw_identity.guard_data_only_quota_activation_v2",
    "tw_identity.enable_paid_file_quota_v3",
}

OBSERVATION = {
    "tw_identity.storage_observe_v2",
    "tw_identity.storage_lock_budget_v2",
}

MULTIPART = {
    "tw_identity.multipart_record_started",
    "tw_identity.multipart_record_evidence",
    "tw_identity.multipart_progress",
    "tw_identity.multipart_confirm_part",
}

SPEND = {"tw_identity.storage_spend_v2"}

PUBLICATION = {
    "tw_identity.commit_verified_attachment",
    "tw_identity.storage_publish_multipart_v2",
    "tw_identity.storage_multipart_live_v2",
    "tw_identity.storage_receipt_v2",
    "tw_identity.attachment_transfer_context",
    "tw_identity.record_attachment_stored",
    "tw_identity.require_attachment_planning",
    "tw_identity.require_multipart_ledger",
}

OUTPUT_RELEASE = {
    "tw_identity.lock_output_draft",
    "tw_identity.guard_released_output",
    "tw_identity.guard_output_release_immutable",
    "tw_identity.mark_output_for_cleanup",
    "tw_identity.output_ready_for_release",
    "tw_identity.guard_output_release_insert",
    "tw_identity.approve_and_release_output",
    "tw_identity.guard_approval_output_decision",
    "tw_identity.released_output_scope",
    "tw_identity.released_output_rows",
    "tw_identity.released_output_list",
    "tw_identity.storage_single_record_v2",
    "tw_identity.storage_publish_single_v2",
}

STAFF_OUTPUT = {
    "tw_identity.destination_charged_bytes",
    "tw_identity.output_case_context",
    "tw_identity.create_output_draft",
    "tw_identity.output_draft_context",
    "tw_identity.output_transfer_context",
    "tw_identity.record_output_stored",
    "tw_identity.commit_verified_output",
    "tw_identity.require_output_draft_scope",
    "tw_identity.service_commit_verified_output",
    "tw_identity.require_staff_output_runtime",
    "tw_identity.require_staff_output_transfer",
}

RECOVERY = {
    "tw_identity.storage_inspection_immutable_v2",
    "tw_attachment_http_private.inspection_job_v2",
    "tw_attachment_http_private.recovery_open_v2",
    "tw_attachment_http_private.recovery_observe_v2",
}

REMOVAL = {
    "tw_identity.guard_storage_removal_job_v3",
    "tw_identity.request_committed_draft_removal_v3",
    "tw_identity.approve_committed_draft_removal_v3",
    "tw_identity.spend_committed_draft_removal_v3",
    "tw_identity.removal_observation_digest_v3",
    "tw_identity.removal_attempt_finalization_allowed_v3",
    "tw_identity.removal_reservation_finalization_allowed_v3",
    "tw_identity.storage_guard_attempt_v2",
    "tw_identity.storage_retain_attempt_charge_v2",
    "tw_identity.removal_target_v3",
    "tw_identity.record_committed_draft_removal_v3",
}

def definitions():
    for path, names in SOURCES.items():
        source = (ROOT / path).read_text(encoding="utf-8")
        for name in names:
            matches = list(re.finditer(
                r"^[ \t]*CREATE (?:OR REPLACE )?FUNCTION " + re.escape(name) + r"\(",
                source, re.I | re.M,
            ))
            if len(matches) != 1:
                raise ValueError(f"Expected one definition: {name} in {path}")
            tail = source[matches[0].start():]
            opening = re.search(r"\bAS\s+(\$(?:[A-Za-z_][A-Za-z_0-9]*)?\$)", tail, re.I)
            if not opening:
                raise ValueError(f"Missing function body: {name}")
            close = tail.index(opening[1], opening.end())
            end = close + len(opening[1])
            suffix = re.match(r"\s*;", tail[end:])
            if not suffix:
                raise ValueError(f"Missing definition terminator: {name}")
            yield name, tail[:end + suffix.end()], tail[opening.end():close]

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--fixture", action="store_true")
    mode.add_argument("--catalog", action="store_true")
    mode.add_argument("--quota", action="store_true")
    mode.add_argument("--enrollment", action="store_true")
    mode.add_argument("--observation", action="store_true")
    mode.add_argument("--multipart", action="store_true")
    mode.add_argument("--spend", action="store_true")
    mode.add_argument("--publication", action="store_true")
    mode.add_argument("--removal", action="store_true")
    mode.add_argument("--recovery", action="store_true")
    mode.add_argument("--staff-output", action="store_true")
    mode.add_argument("--output-release", action="store_true")
    args = parser.parse_args()
    selected = list(definitions())
    if args.fixture or args.quota or args.enrollment or args.observation or args.multipart or args.spend or args.publication or args.removal or args.recovery or args.staff_output or args.output_release:
        wanted = FIXTURE if args.fixture else QUOTA if args.quota else ENROLLMENT if args.enrollment else OBSERVATION if args.observation else MULTIPART if args.multipart else SPEND if args.spend else PUBLICATION if args.publication else REMOVAL if args.removal else RECOVERY if args.recovery else STAFF_OUTPUT if args.staff_output else OUTPUT_RELEASE
        if not wanted <= {name for name, _, _ in selected}:
            raise ValueError("Missing selected function")
        for name, ddl, _ in selected:
            if name in wanted:
                print(ddl)
        return
    rows = []
    for name, _, body in selected:
        if name in OBSERVATION | MULTIPART | SPEND | PUBLICATION | REMOVAL | RECOVERY | STAFF_OUTPUT | OUTPUT_RELEASE:
            continue  # Prospective identifier correction, not hosted baseline.
        if "$reviewbody$" in body:
            raise ValueError("Unexpected catalog quote delimiter")
        rows.append(f"('{name}',$reviewbody${body}$reviewbody$)")
    print("WITH expected(qname,body) AS (VALUES " + ",\n".join(rows) + ")")
    print("""SELECT e.qname,count(p.oid) AS definitions,
 coalesce(bool_and(trim(p.prosrc)=trim(e.body)),false) AS body_matches
 FROM expected e LEFT JOIN pg_namespace n ON n.nspname=split_part(e.qname,'.',1)
 LEFT JOIN pg_proc p ON p.pronamespace=n.oid AND p.proname=split_part(e.qname,'.',2)
 GROUP BY e.qname ORDER BY e.qname;""")

if __name__ == "__main__":
    main()
