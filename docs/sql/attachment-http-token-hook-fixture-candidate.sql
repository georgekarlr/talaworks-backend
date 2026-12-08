-- Disposable hook prototype only. Never register with hosted Auth.
-- Actual provider acceptance of custom PostgreSQL role claims and capped exp
-- must be demonstrated separately. No global JWT expiry or existing hook change.
begin;
do $$begin if current_database()<>'talaworks_attachment_http_fixture' then raise exception 'Disposable fixture only';end if;end $$;
create function tw_attachment_http_private.issue_machine_claims(event jsonb) returns jsonb
language plpgsql security definer stable set search_path='' as $f$
declare c jsonb:=event->'claims'; m record; sub text:=event->>'user_id'; issued bigint; original_exp bigint; now_epoch bigint:=floor(extract(epoch from statement_timestamp()))::bigint;
begin
 if session_user<>'supabase_auth_admin' and current_setting('role',true) is distinct from 'supabase_auth_admin' then raise exception 'Hook denied' using errcode='42501';end if;
 if jsonb_typeof(c) is distinct from 'object' or sub is null or c->>'sub' is distinct from sub then raise exception 'Invalid hook event' using errcode='22023';end if;
 select purpose,subject,enabled into m from tw_attachment_http_private.registry where subject::text=sub;
 if not found then
  -- Ordinary identities retain their original claims, including normal expiry.
  if c->>'role' in ('tw_attachment_http_transfer','tw_attachment_http_cleanup') then raise exception 'Unregistered machine' using errcode='42501';end if;
  return jsonb_build_object('claims',c);
 end if;
 if m.enabled is distinct from true or c->>'role' is distinct from 'authenticated' or
 (event->>'authentication_method' in ('password','token_refresh')) is not true or
 c->>'iss' is distinct from 'https://aqrhqluszkaljzcfogdo.supabase.co/auth/v1' or c->'aud' is distinct from '"authenticated"'::jsonb or c->'is_anonymous' is distinct from 'false'::jsonb or
 coalesce(c->>'session_id','') !~ '^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$' or
 exists(select 1 from tw_identity.principals where id=m.subject) or
 not exists(select 1 from auth.users u where u.id=m.subject and u.email is not null and u.email_confirmed_at is not null and not u.is_anonymous and u.deleted_at is null and (u.banned_until is null or u.banned_until<statement_timestamp())) then
 raise exception 'Machine issuance denied' using errcode='42501';end if;
 if jsonb_typeof(c->'iat') is distinct from 'number' or jsonb_typeof(c->'exp') is distinct from 'number' or coalesce(c->>'iat','') !~ '^[0-9]{1,12}$' or coalesce(c->>'exp','') !~ '^[0-9]{1,12}$' then raise exception 'Machine expiry denied' using errcode='42501';end if;
 issued:=(c->>'iat')::bigint;original_exp:=(c->>'exp')::bigint;
 if issued>now_epoch or issued+300<=now_epoch or original_exp<=now_epoch or original_exp<=issued then raise exception 'Machine expiry denied' using errcode='42501';end if;
 c:=jsonb_set(c,'{role}',to_jsonb('tw_attachment_http_'||m.purpose));
 c:=jsonb_set(c,'{exp}',to_jsonb(least(original_exp,issued+300)));
 return jsonb_build_object('claims',c);
end $f$;
alter function tw_attachment_http_private.issue_machine_claims(jsonb) owner to tw_attachment_http_owner;
revoke all on function tw_attachment_http_private.issue_machine_claims(jsonb) from public,anon,authenticated,service_role,tw_attachment_http_transfer,tw_attachment_http_cleanup;
grant usage on schema tw_attachment_http_private to supabase_auth_admin;
grant execute on function tw_attachment_http_private.issue_machine_claims(jsonb) to supabase_auth_admin;
commit;
