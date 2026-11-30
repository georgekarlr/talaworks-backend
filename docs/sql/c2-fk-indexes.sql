begin;
-- All application tables are empty at initial development setup.
create index audit_actor_idx on tw_identity.audit(actor_id);
create index audit_org_idx on tw_identity.audit(org_id);
create index group_grants_org_group_idx on tw_identity.group_grants(org_id,group_id);
create index group_grants_org_principal_idx on tw_identity.group_grants(org_id,principal_id);
create index groups_org_owner_idx on tw_identity.groups(org_id,owner_id);
create index identities_principal_idx on tw_identity.identities(principal_id);
create index invitations_accepted_by_idx on tw_identity.invitations(accepted_by);
create index invitations_invited_by_idx on tw_identity.invitations(invited_by);
create index organizations_owner_idx on tw_identity.organizations(owner_id);
commit;
