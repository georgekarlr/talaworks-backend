-- Editable design only. Never consumed by publications, intake or submission RPCs.
set local lock_timeout='5s';
create table tw_identity.form_design_v1 (
 org_id uuid not null, group_id uuid not null, revision int not null check (revision>0),
 definition jsonb not null, updated_by uuid not null references tw_identity.principals(id),
 updated_at timestamptz not null default now(),
 primary key (org_id,group_id),
 foreign key(org_id,group_id) references tw_identity.groups(org_id,id) on delete cascade,
 check (jsonb_typeof(definition)='object' and octet_length(definition::text)<=20000
  and definition ?& array['format','forms'] and definition-array['format','forms']='{}'::jsonb
  and definition->>'format'='ordered-v1' and jsonb_typeof(definition->'forms')='array'
  and jsonb_array_length(definition->'forms') between 1 and 12)
);
alter table tw_identity.form_design_v1 enable row level security;
revoke all on tw_identity.form_design_v1 from public,anon,authenticated,service_role;

create function tw_identity.form_design_command_v1(p_input jsonb) returns jsonb
 language plpgsql security definer set search_path='' as $$
declare
 a uuid:=tw_identity.actor();
 o uuid:=(p_input->>'organizationId')::uuid;
 g uuid:=(p_input->>'groupId')::uuid;
 summary jsonb;
 draft tw_identity.form_design_v1%rowtype;
 writing boolean:=p_input->>'action'='save';
begin
 if o is null or g is null or jsonb_typeof(p_input) is distinct from 'object'
  or coalesce(p_input->>'action','') not in ('read','save') or octet_length(p_input::text)>21000
  or p_input-array['action','organizationId','groupId','expectedRevision','groupRevision','definition']<>'{}'::jsonb
 then raise exception 'Invalid request' using errcode='22023'; end if;
 if writing then
  perform tw_identity.group_directory_lock(o,a);
  perform 1 from tw_identity.groups where org_id=o and id=g for update;
 end if;
 summary:=tw_identity.group_directory_summary(o,g,a);
 if coalesce(summary->>'myRole','') not in ('Owner','Manager') or summary->>'status' is distinct from 'paused'
  then raise exception 'Access denied' using errcode='42501'; end if;
 if (summary->>'revision')::int is distinct from (p_input->>'groupRevision')::int
  then raise exception 'Refresh group' using errcode='40001'; end if;
 select * into draft from tw_identity.form_design_v1 where org_id=o and group_id=g;
 if writing then
  if (p_input->>'expectedRevision')::int is distinct from coalesce(draft.revision,0)
   then raise exception 'Refresh design' using errcode='40001'; end if;
  if jsonb_typeof(p_input->'definition') is distinct from 'object'
   or p_input->'definition'->>'format' is distinct from 'ordered-v1'
   or jsonb_typeof(p_input->'definition'->'forms') is distinct from 'array'
   then raise exception 'Invalid design' using errcode='22023'; end if;
  insert into tw_identity.form_design_v1 as design(org_id,group_id,revision,definition,updated_by)
   values(o,g,1,p_input->'definition',a)
   on conflict (org_id,group_id) do update set revision=design.revision+1,definition=excluded.definition,
    updated_by=a,updated_at=now() where design.revision=(p_input->>'expectedRevision')::int
   returning * into draft;
  if not found then raise exception 'Refresh design' using errcode='40001'; end if;
  insert into tw_identity.audit(actor_id,org_id,event,target_id,group_revision)
   values(a,o,'group_form_design_saved',g,(summary->>'revision')::int);
 end if;
 return jsonb_build_object('organizationId',o,'groupId',g,'groupRevision',(summary->>'revision')::int,
   'revision',coalesce(draft.revision,0),'definition',draft.definition);
end $$;
create function public.tw_form_design_v1(p_input jsonb) returns jsonb
 language sql set search_path='' as $$select tw_identity.form_design_command_v1(p_input)$$;
revoke all on function tw_identity.form_design_command_v1(jsonb),public.tw_form_design_v1(jsonb)
 from public,anon,authenticated,service_role;
grant execute on function tw_identity.form_design_command_v1(jsonb),public.tw_form_design_v1(jsonb) to authenticated;
notify pgrst,'reload schema';
