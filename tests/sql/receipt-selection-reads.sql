-- This regression is entirely read-only and needs no account or session.
-- Run after the receipt change. Fail on changes to either authority boundary.
begin;
set transaction read only;
set local lock_timeout='2s';
set local statement_timeout='12s';
do $guard$
begin
 if exists (
   select from (values
     ('tw_identity.case_activity_v1(jsonb)','35f7a60b39ecfdafc2742e77ad63178d'),
     ('tw_identity.data_staff_detail(uuid,uuid,uuid)','828c8eae0c1dbdb70f863a598ce7bf98'),
     ('tw_identity.flow_command_v1(jsonb)','08d45e131d26496b042324b067e9e92e'),
     ('tw_identity.staff_receipt_projection_v1(uuid,uuid,uuid,boolean)','c5aa785541ec3c42830768e52708026c')
   ) expected(sig,fingerprint)
   left join pg_catalog.pg_proc p on p.oid=to_regprocedure(expected.sig)
   where md5(pg_catalog.pg_get_functiondef(p.oid)) is distinct from expected.fingerprint
      or pg_get_userbyid(p.proowner)<>'postgres'
 ) then raise exception 'Receipt definitions changed. Review before applying.';end if;
end $guard$;
do $verify$
declare
 helper regprocedure:='tw_identity.staff_receipt_projection_v1(uuid,uuid,uuid,boolean)'::regprocedure;
 original text;
 reader regprocedure;
 previous text;
 expected text;
 req jsonb:=jsonb_build_object('organizationId',gen_random_uuid(),'groupId',gen_random_uuid(),
  'submissionId',gen_random_uuid(),'action','read','expectedRevision',1);
 denied integer:=0;
begin
 if exists(select 1 from pg_proc where oid=helper and (prosecdef or provolatile<>'s'))
   or exists(select from unnest(array['anon','authenticated','service_role']) r where has_function_privilege(r,helper,'execute'))
 then raise exception 'Unexpected projection privileges';end if;
 -- Removing the one early return must recover the exact original body.
 select prosrc into strict original from pg_proc where oid=helper;
 original:=replace(original,$boundary$ -- All session, processing, grant, scope, stage and record checks are
 -- above this boundary. Only the detail response needs the presentation.
 if p_full is false then return null;end if;
$boundary$,'');
 if md5(original) is distinct from '80e50300d7adee9a58105fa955e148f5' then raise exception 'Receipt body changed';end if;
 foreach reader in array array['tw_identity.flow_command_v1(jsonb)'::regprocedure,
                                'tw_identity.case_activity_v1(jsonb)'::regprocedure] loop
    previous:=replace(pg_get_functiondef(reader),$branch$if cmd='read' then
   perform tw_identity.staff_receipt_projection_v1(o,g,sid,false);
  else
   perform tw_identity.data_staff_detail(o,g,sid);
  end if;$branch$,
                      $old$perform tw_identity.data_staff_detail(o,g,sid);$old$);
    expected:=case when reader='tw_identity.flow_command_v1(jsonb)'::regprocedure
        then '82b905f170c77b3d5408fdd260475424' else '8dd0ec64a111524d4d07a8f69c5f66e1' end;
    if md5(previous) is distinct from expected then raise exception 'Unrelated reader change';end if;
 end loop;
 begin
   perform tw_identity.data_staff_detail(gen_random_uuid(),gen_random_uuid(),gen_random_uuid());
 exception when insufficient_privilege then denied:=denied+1;end;
 begin
   perform tw_identity.staff_receipt_projection_v1(gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),false);
 exception when insufficient_privilege then denied:=denied+1;end;
 begin
   perform tw_identity.flow_command_v1(req);
 exception when insufficient_privilege then denied:=denied+1;end;
 begin
   perform tw_identity.case_activity_v1(req);
 exception when insufficient_privilege then denied:=denied+1;end;
 if denied<>4 then raise exception 'Missing session must reject all four reads';end if;
end $verify$;
rollback;
