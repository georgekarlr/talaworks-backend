-- These minimal rows model the inputs to the real term and allocation predicates.
-- They do not provision an account, initiate a transaction or use a payment service.
create schema tw_billing_private;
create table tw_billing_private.organization_entitlement(org_id uuid primary key,invoice_id uuid);
create table tw_billing_private.organization_invoices(invoice_id uuid primary key,org_id uuid,
 managed_storage_tb int,additional_database_gb int,period_start timestamptz,period_end timestamptz,
 payable_currency text,payable_minor bigint,merchant_reference text);
create table tw_billing_private.organization_payment_receipts(invoice_id uuid primary key,
 provider_checkout_id text,merchant_reference text,currency text,paid_minor bigint);
create table tw_billing_private.organization_checkout_binding(invoice_id uuid primary key,
 checkout_id text,merchant_reference text);
alter table tw_identity.attachment_destinations add column mode text default 'talaworks_managed';
create table tw_identity.managed_destination_bindings(destination_id uuid primary key);
create table tw_identity.byos_destination_bindings(destination_id uuid primary key);
alter table tw_identity.multipart_upload_sessions add column submission_id uuid;

-- Empty relations included so missing meters also fail the populated rehearsal.
alter table tw_identity.multipart_upload_sessions add column id uuid;
create table tw_identity.multipart_upload_parts(session_id uuid);
create table tw_identity.attachment_rule_versions(org_id uuid);
create table tw_identity.group_applicants(org_id uuid);
create table tw_identity.group_attachment_plans(org_id uuid,mode text);
create table tw_identity.group_grants(org_id uuid);
create table tw_identity.group_intake_settings(org_id uuid);
create table tw_identity.invitations(org_id uuid);
