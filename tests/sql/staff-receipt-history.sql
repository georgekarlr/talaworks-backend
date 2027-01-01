-- Isolated regression for the staff history release. No persistent writes,
-- login changes or production rows. Run on the test database after migration.
begin;
set local lock_timeout='2s';
set local statement_timeout='12s';
do $guard$
begin
 if exists (
  select from (values
   ('tw_identity.staff_receipt_projection_v1(uuid,uuid,uuid,boolean)','c839e7175fc52359bda93c17381e486e'),
   ('tw_identity.data_case_public_history(uuid)','50edcfdee383880a44c34fba0cd602eb'),
   ('tw_identity.data_case_state(uuid)','fc72ee6e9d051167ecbdd0cfd92e6d8a'),
   ('tw_identity.authored_workflow_v1(uuid,jsonb)','fd0ccf95681823c023b0452b1eb62cfd'),
   ('tw_identity.receipt_author_v1(tw_identity.data_submissions,uuid,text,text)','618d5dfefa93bb6b8833899056cfab3b')
  ) expected(sig,fingerprint)
  left join pg_catalog.pg_proc p on p.oid=to_regprocedure(expected.sig)
  where pg_catalog.md5(pg_catalog.pg_get_functiondef(p.oid)) is distinct from expected.fingerprint
     or pg_get_userbyid(p.proowner)<>'postgres'
 ) then raise exception 'Receipt history definitions changed. Review the staff projection.';end if;
end $guard$;
do $access$
declare
 helper constant regprocedure:='tw_identity.staff_receipt_projection_v1(uuid,uuid,uuid,boolean)'::regprocedure;
 denied integer:=0;
begin
 if exists(select from pg_catalog.pg_proc where oid=helper and (prosecdef or provolatile<>'s'))
  or exists(select from unnest(array['anon','authenticated','service_role']) role_name
     where has_function_privilege(role_name,helper,'execute')) then
  raise exception 'Unexpected staff projection permissions';
 end if;
 begin
  perform tw_identity.data_staff_detail(gen_random_uuid(),gen_random_uuid(),gen_random_uuid());
 exception when insufficient_privilege then denied:=denied+1;end;
 begin
  perform tw_identity.staff_receipt_projection_v1(gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),false);
 exception when insufficient_privilege then denied:=denied+1;end;
 if denied<>2 then raise exception 'Missing staff session accepted';end if;
end $access$;

-- Compare the exact old helpers with the new statement using disposable
-- records and a deterministic author stand-in. No session data is copied.
create temporary table qa_submissions(id uuid primary key);
create temporary table qa_events(submission_id uuid, revision int, state text, reason text, created_at timestamptz, actor_id uuid);
create temporary table qa_states(submission_id uuid,state text,decision text,closed_at timestamptz);
create temporary table qa_outputs(submission_id uuid,release_id uuid,document_count int,acknowledged_at timestamptz);
create function pg_temp.qa_author(s pg_temp.qa_submissions, who uuid, kind text, reason text)
 returns jsonb language sql stable as $author$
 select case when who is not null then jsonb_build_object('id',who,'state',kind,'optional',null) end
$author$;
do $copy$
declare
 sig regprocedure;
 body text;
begin
 foreach sig in array array['tw_identity.data_case_public_history(uuid)'::regprocedure,
  'tw_identity.data_case_state(uuid)'::regprocedure,
  'tw_identity.authored_workflow_v1(uuid,jsonb)'::regprocedure,
  'tw_identity.staff_receipt_projection_v1(uuid,uuid,uuid,boolean)'::regprocedure]
 loop
  body:=pg_get_functiondef(sig);
  if sig='tw_identity.staff_receipt_projection_v1(uuid,uuid,uuid,boolean)'::regprocedure then
    body:=split_part(split_part(body,' -- The submission has already passed',2),' if stage_level=2',1);
    if body not like '%into strict st,ambiguous%' then raise exception 'No staff history statement';end if;
    body:='create function pg_temp.qa_view(r pg_temp.qa_submissions) returns jsonb language plpgsql stable set search_path to '''' as $body$
      declare st jsonb;ambiguous boolean;
      begin
       -- The submission has already passed'||body||' return st; end $body$';
  end if;
  body:=replace(body,'tw_identity.data_case_events','pg_temp.qa_events');
  body:=replace(body,'tw_identity.data_case_workflow','pg_temp.qa_states');
  body:=replace(body,'tw_identity.output_receipts','pg_temp.qa_outputs');
  body:=replace(body,'tw_identity.data_submissions','pg_temp.qa_submissions');
  body:=replace(body,'tw_identity.receipt_author_v1','pg_temp.qa_author');
  body:=replace(body,'tw_identity.data_case_public_history','pg_temp.qa_history');
  body:=replace(body,'tw_identity.data_case_state','pg_temp.qa_case');
  body:=replace(body,'tw_identity.authored_workflow_v1','pg_temp.qa_authored');
  if position('tw_identity.' in body)>0 or position('SECURITY DEFINER' in body)>0 then
    raise exception 'Unexpected fixture dependency';
  end if;
  execute body;
 end loop;
end $copy$;
do $compare$
declare
 s pg_temp.qa_submissions;
 other uuid:=gen_random_uuid();
 staff uuid:=gen_random_uuid();
 at_time timestamptz:=now();
 step int;
 collisions int:=0;
begin
 insert into qa_submissions values(gen_random_uuid()) returning * into s;
 insert into qa_events values(other,1,'in_review','Other receipt',at_time,staff);
 for step in 0..5 loop
  if step=1 then
    insert into qa_states values(s.id,'in_review',null,null);
    insert into qa_events values(s.id,1,'in_review',null,at_time,staff);
  elsif step=2 then
    insert into qa_events values(s.id,2,'approved','Ready',at_time+interval '1s',null);
    update qa_states set state='approved',decision='approved';
  elsif step=3 then
    insert into qa_outputs values(s.id,gen_random_uuid(),3,null);
  elsif step=4 then
    update qa_outputs set acknowledged_at=at_time;
  elsif step=5 then
    update qa_states set state='closed',closed_at=at_time+interval '3s';
    insert into qa_events values(s.id,3,'closed','Closed',at_time+interval '2s',staff);
  end if;
  if pg_temp.qa_view(s) is distinct from pg_temp.qa_authored(s.id,pg_temp.qa_case(s.id)) then
    raise exception 'History comparison failed at step %',step;
  end if;
 end loop;
 insert into qa_events values(s.id,4,'in_review',null,at_time,gen_random_uuid());
 begin perform pg_temp.qa_authored(s.id,pg_temp.qa_case(s.id));
 exception when cardinality_violation then collisions:=collisions+1;end;
 begin perform pg_temp.qa_view(s);
 exception when cardinality_violation then collisions:=collisions+1;end;
 if collisions<>2 then raise exception 'Ambiguous authors must fail closed';end if;
end $compare$;
rollback;
