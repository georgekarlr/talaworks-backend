-- Only synthetic provider identities, sessions and extra columns required
-- by the account, group and data-only procedures. No external credentials.
create table auth.users(id uuid primary key,email text,email_confirmed_at timestamptz,
 is_anonymous boolean default false,banned_until timestamptz,deleted_at timestamptz);
create table auth.sessions(id uuid primary key,user_id uuid references auth.users,
 created_at timestamptz default now(),not_after timestamptz);
create function auth.uid() returns uuid language sql stable as $$
 select (auth.jwt()->>'sub')::uuid
$$;
alter table tw_attachment_http_private.registry add enabled boolean default false,add purpose text;
alter table tw_identity.principals add created_at timestamptz default now();
alter table tw_identity.memberships add id uuid default gen_random_uuid(),add joined_at timestamptz default now();
alter table tw_identity.groups add owner_id uuid,add revision integer default 1;
alter table tw_identity.group_grants add group_id uuid,add principal_id uuid,add preset text,
 add primary key(group_id,principal_id);
alter table tw_identity.group_applicants add group_id uuid,add principal_id uuid;
alter table tw_identity.group_intake_settings add group_id uuid,add eligibility_mode text not null
 check(eligibility_mode in ('allowlist','open_authenticated'));
alter table tw_identity.group_attachment_plans add group_id uuid;
alter table tw_identity.attachment_rule_versions add group_id uuid,add rule_version integer;
alter table tw_identity.intake_rule_versions add instructions text,add repeat_policy text;
alter table tw_identity.audit add subject_principal_id uuid,add previous_group_role text,
 add new_group_role text,add group_revision integer;
alter table tw_identity.data_submissions
 alter id set default gen_random_uuid(),alter revision set default 1,
 alter status set default 'draft',alter updated_at set default now(),
 add created_at timestamptz default now(),add submitted_at timestamptz,
 add creation_key uuid,add receipt_id uuid unique,add metadata_values jsonb default '{}',
 add unique(org_id,group_id,applicant_id,creation_key);
create unique index only_current_draft on tw_identity.data_submissions(org_id,group_id,applicant_id) where status='draft';

-- Replace the small projection from the storage fixture with the real one.
drop function tw_identity.data_submission_projection(tw_identity.data_submissions);
