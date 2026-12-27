set local lock_timeout='4s';
alter table tw_identity.notice_email_start_v1 add column last_failure text;
update tw_identity.notice_email_start_v1 set check_after=now() where verified_at is null;
CREATE OR REPLACE FUNCTION public.tw_notice_mail_v1(p_body text, p_mac text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 req jsonb; cmd text; j tw_identity.notice_email_jobs_v1%rowtype; n record; who uuid;
 ts bigint:=floor(extract(epoch from clock_timestamp())); k bytea; mac bytea; supplied bytea; diff integer:=0;
 disposition text;
begin
 if p_body is null or octet_length(p_body)>4096 or p_mac is null or p_mac!~'^[0-9a-f]{64}$'
 then raise exception 'Access denied' using errcode='42501';end if;
 select material into strict k from tw_attachment_http_private.owner_file_key_v1 where singleton;
 mac:=extensions.hmac(convert_to('talaworks-mail-v1'||chr(10)||p_body,'UTF8'),k,'sha256');
 supplied:=decode(p_mac,'hex');
 for i in 0..31 loop diff:=diff | (get_byte(mac,i) # get_byte(supplied,i));end loop;
 if diff<>0 then raise exception 'Access denied' using errcode='42501';end if;
 req:=p_body::jsonb; cmd:=req->>'action';
 if cmd is null or cmd not in ('scan','verified','verify_failed','claim','finish') or (req->>'expires')::bigint is null
 or (req->>'expires')::bigint not between ts and ts+60
 then raise exception 'Access denied' using errcode='42501';end if;
 delete from tw_attachment_http_private.owner_file_nonce_v1 where expires<ts;
 insert into tw_attachment_http_private.owner_file_nonce_v1 values ((req->>'nonce')::uuid,(req->>'expires')::bigint);

 if cmd='verify_failed' then
  if (req->>'outcome') ~ '^(connect|greeting|ehlo|starttls|tls|secure_hello|auth)_(timeout|error|unavailable|[2-5][0-9]{2})$' then
   update tw_identity.notice_email_start_v1 set last_failure=req->>'outcome',verified_at=null;
  end if;
  return jsonb_build_object('status','paused');
 end if;
 if cmd='verified' then
  update tw_identity.notice_email_start_v1 set last_failure=null,since=coalesce(since,now()),verified_at=now(),check_after=now()+interval '24 hours';
  return jsonb_build_object('status','ready');
 end if;
 if cmd='scan' then
  insert into tw_identity.notice_email_start_v1(singleton) values(true) on conflict do nothing;
  update tw_identity.notice_email_start_v1 set check_after=now()+interval '5 minutes' where check_after<=now();
  if found then return jsonb_build_object('status','verify');end if;
  if not exists(select from tw_identity.notice_email_start_v1 where verified_at>now()-interval '25 hours')
   then return jsonb_build_object('status','paused');end if;
  delete from tw_identity.notice_email_jobs_v1 where created_at<now()-interval '30 days';
  update tw_identity.notice_email_jobs_v1 set state='uncertain',token=null
   where state='sending' and next_at<now()-interval '10 minutes';
  for who in select s.viewer from tw_identity.notice_settings_v1 s
   where exists(select from tw_identity.notice_email_choices_v1 c where c.viewer=s.viewer)
   order by s.mail_checked_at nulls first,s.viewer limit 25 for update of s skip locked
  loop
   insert into tw_identity.notice_email_jobs_v1(viewer,notice_id)
    select who,f.notice_id from tw_identity.notice_emailable_v1(who) f
    on conflict do nothing;
   update tw_identity.notice_settings_v1 set mail_checked_at=clock_timestamp() where viewer=who;
  end loop;
  return jsonb_build_object('status','scanned');
 elsif cmd='claim' then
  for j in select * from tw_identity.notice_email_jobs_v1 where state='pending' and next_at<=now()
   order by next_at,id limit 20 for update skip locked
  loop
   select * into n from tw_identity.notice_emailable_v1(j.viewer) f where f.notice_id=j.notice_id;
   if not found then
    update tw_identity.notice_email_jobs_v1 set state='skipped' where id=j.id;
    continue;
   end if;
   update tw_identity.notice_email_jobs_v1 set state='sending',token=gen_random_uuid(),next_at=now(),attempts=attempts+1
    where id=j.id returning * into j;
   return jsonb_build_object('status','sending','job',j.id,'token',j.token,'to',n.recipient,
    'kind',n.kind,'audience',n.audience,'organizationId',n.org,'groupId',n.grp,'submissionId',n.sid,'deadline',n.deadline);
  end loop;
  return jsonb_build_object('status','idle');
 end if;
 disposition:=req->>'result';
 if disposition is null or disposition not in ('accepted','retry','failed','uncertain') then
  raise exception 'Invalid result' using errcode='22023';end if;
 update tw_identity.notice_email_jobs_v1 set token=null,
  state=case when disposition<>'retry' then disposition when attempts>=5 then 'failed' else 'pending' end,
  next_at=now()+interval '2 minutes'*power(3,attempts-1)
 where id=(req->>'job')::uuid and state='sending' and token=(req->>'token')::uuid;
 if not found then raise exception 'Invalid claim' using errcode='42501';end if;
 return jsonb_build_object('status','recorded');
end $function$;
