-- Keep the same actor, intake gate, order and 100-row limit. Select the
-- applicant's own rows before reading any descriptive labels.
create or replace function tw_identity.data_my_list()
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare a uuid:=tw_identity.actor();
begin
 perform tw_identity.require_data_intake();
 return (
   with mine as (
     select s as item from tw_identity.data_submissions s
     where s.applicant_id=a and s.status<>'discarded'
     order by s.created_at desc,s.id limit 100
   )
   select jsonb_build_object('items',coalesce(jsonb_agg(
     tw_identity.data_submission_projection(m.item) ||
     case when g.id is null or o.id is null then '{}'::jsonb else
       jsonb_build_object('identity',jsonb_strip_nulls(jsonb_build_object(
         'groupName',g.name,'organizationName',o.name,
         -- Use the last visited screen in the saved version, never the next
         -- stage, current published version, answers or attachment names.
         'stageTitle',(
           select nullif(btrim(f->>'title'),'')
           from jsonb_array_elements(v.interactive_definition->'forms') f
           where f->>'id'=(m.item).interactive_state->'path'->>-1
           limit 1
         )
       ))) end
     order by (m.item).created_at desc,(m.item).id
   ),'[]'::jsonb))
   from mine m
   left join tw_identity.groups g on (g.org_id,g.id)=((m.item).org_id,(m.item).group_id)
   left join tw_identity.organizations o on o.id=(m.item).org_id
   left join tw_identity.intake_rule_versions v
     on (v.org_id,v.group_id,v.version)=((m.item).org_id,(m.item).group_id,(m.item).rule_version)
 );
end $$;
