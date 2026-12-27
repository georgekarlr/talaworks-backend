-- Private optional profile. No join from group settings, reporting or submissions.
set local lock_timeout='4s';
create table tw_identity.citizen_profiles_v1(
 principal_id uuid primary key references tw_identity.principals(id) on delete cascade,
 revision integer not null default 0 check(revision>=0),
 personal jsonb not null default '{"fullName":"","birthDate":"","email":"","mobile":"","address":""}',
 businesses jsonb not null default '[]',
 updated_at timestamptz default now() not null,
 check(jsonb_typeof(personal)='object' and jsonb_typeof(businesses)='array' and jsonb_array_length(businesses)<=10)
);
alter table tw_identity.citizen_profiles_v1 enable row level security;
revoke all on tw_identity.citizen_profiles_v1 from public,anon,authenticated;

create function tw_identity.valid_profile_v1(v jsonb,business boolean)
 returns boolean language plpgsql stable set search_path='' as $$
declare keys text[];k text;val text;
begin
 keys:=case when business then array['businessName','registration','businessAddress','businessMobile','businessEmail']
   else array['fullName','birthDate','address','mobile','email'] end;
 if jsonb_typeof(v) is distinct from 'object' or v-keys<>'{}' or not (v ?& keys) then return false;end if;
 foreach k in array keys loop
  val:=v->>k;
  if jsonb_typeof(v->k)<>'string' or val ~ '[[:cntrl:]]' or length(val)>
   (case when k in ('mobile','businessMobile') then 32 when k='registration' then 80
    when k in ('fullName','businessName') then 120 else 200 end) then return false;end if;
  if val='' then continue;end if;
  if k in ('email','businessEmail') and val !~ '^[^@[:space:]]+@[^@[:space:]]+[.][^@[:space:]]+$' then return false;end if;
  if k in ('mobile','businessMobile') and (val !~ '^[+()0-9 .-]+$' or length(regexp_replace(val,'[^0-9]','','g'))<7) then return false;end if;
  if k='birthDate' and (val !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' or val::date>(now() at time zone 'Asia/Manila')::date) then return false;end if;
 end loop;
 return not business or btrim(v->>'businessName')<>'';
exception when invalid_datetime_format or datetime_field_overflow then return false;
end$$;
revoke all on function tw_identity.valid_profile_v1(jsonb,boolean) from public,anon,authenticated;

create function public.tw_citizen_profile_v1(p_input jsonb) returns jsonb
 language plpgsql security definer set search_path='' as $$
declare
 a uuid:=tw_identity.actor();cmd text:=p_input->>'action';
 row_data tw_identity.citizen_profiles_v1%rowtype;
 personal_data jsonb:=p_input->'personal';business_data jsonb:=p_input->'businesses';
begin
 if a is null or not exists(select from tw_identity.principals where id=a and state='active') then
  raise exception 'Sign in required' using errcode='42501';end if;
 if p_input='{"action":"read"}'::jsonb then
  select * into row_data from tw_identity.citizen_profiles_v1 where principal_id=a;
  if not found then return jsonb_build_object('owner',a,'revision',0,'personal',null,'businesses','[]'::jsonb);end if;
 elsif cmd='save' and jsonb_typeof(p_input)='object' and octet_length(p_input::text)<=49152
  and p_input-array['action','revision','personal','businesses']='{}'::jsonb
  and jsonb_typeof(p_input->'revision')='number' and p_input->>'revision' ~ '^[0-9]{1,10}$'
  and jsonb_typeof(business_data)='array' and jsonb_array_length(business_data)<=10 then
  if not tw_identity.valid_profile_v1(personal_data,false) or exists(
    select from jsonb_array_elements(business_data) b where not tw_identity.valid_profile_v1(b,true)
  ) then raise exception 'Invalid profile' using errcode='22023';end if;
  insert into tw_identity.citizen_profiles_v1(principal_id) values(a) on conflict do nothing;
  update tw_identity.citizen_profiles_v1 set personal=personal_data,businesses=business_data,
    revision=revision+1,updated_at=now() where principal_id=a and revision=(p_input->>'revision')::int
   returning * into row_data;
  if not found then raise exception 'Refresh profile' using errcode='40001';end if;
 else raise exception 'Invalid profile command' using errcode='22023';end if;
 return jsonb_build_object('owner',a,'revision',row_data.revision,'personal',row_data.personal,'businesses',row_data.businesses);
end$$;
revoke all on function public.tw_citizen_profile_v1(jsonb) from public,anon,authenticated;
grant execute on function public.tw_citizen_profile_v1(jsonb) to authenticated;

-- Extend only the existing publication validator. No migration of published definitions.
do $migration$
declare
 src text:=pg_get_functiondef('tw_identity.flow_publish_v1()'::regprocedure);
 before_clause text:=$original$q-array['id','kind','label','help','required','choices','slot','show']<>'{}'::jsonb$original$;
 after_clause text:=$updated$q-array['id','kind','label','help','required','choices','slot','show','autofill']<>'{}'::jsonb
    or (q ? 'autofill' and (jsonb_typeof(q->'autofill') is distinct from 'string' or not (
     (k='date' and q->>'autofill' in ('birthDate','off')) or
     (k in ('short_text','long_text') and q->>'autofill' in ('off','fullName','address','email','mobile','businessName','registration','businessAddress','businessEmail','businessMobile'))
    )))$updated$;
begin
 if strpos(src,before_clause)=0 then raise exception 'Unexpected form validator';end if;
 execute replace(src,before_clause,after_clause);
end$migration$;
notify pgrst,'reload schema';
