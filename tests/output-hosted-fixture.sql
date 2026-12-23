-- Complete the minimal fixture with the inputs used by annual coverage.
alter table tw_billing_private.organization_invoices
 add column billable_members integer default 2, add column interval_months integer default 12,
 add column approved_quote_reference text default 'annual-fixture',add unique(invoice_id,org_id);
alter table tw_billing_private.organization_payment_receipts add column paid_at timestamptz default now();
alter table tw_identity.managed_destination_bindings add column provider text default 'b2_native_v4';
alter table tw_identity.data_intake_gate
 add enabled boolean default false,add processing_enabled boolean default false,
 add attachment_planning_enabled boolean default false,add byos_enabled boolean default false,
 add file_lifecycle_enabled boolean default false,add attachment_pages_enabled boolean default false,
 add byos_cleanup_worker_enabled boolean default false,add released_output_pages_enabled boolean default false,
 add draft_attachment_pages_enabled boolean default false,add managed_cleanup_worker_enabled boolean default false,
 add multipart_committed_cleanup_enabled boolean default false;
