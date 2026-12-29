-- Apply after retention_cleanup_capacity_reconciliation. No data or privilege changes.
-- Keep the same lock order as document_target_v1. The no-work fast path stays lock-free.
SET LOCAL lock_timeout='3s';
SET LOCAL statement_timeout='20s';
DO $migration$
DECLARE
 target regprocedure:='public.tw_rejected_cleanup_v1(text,text)'::regprocedure;
 previous text;
 definition text;
 anchor constant text:=$old$ a:=tw_identity.document_target_v1(res,pending);$old$;
 replacement constant text:=$new$ -- Selection precedes the shared budget lock. A competing claim or verified
 -- release can commit while we wait. Never hand out the obsolete target.
 if cmd='claim' then
  perform tw_identity.storage_lock_budget_v2();
  if exists(select from tw_identity.attachment_reservations r where r.id=res
   and (r.released_at is not null or (not pending and r.cleanup_requested_at is not null)))
  then return jsonb_build_object('status','idle');end if;
 end if;
 a:=tw_identity.document_target_v1(res,pending);$new$;
BEGIN
 SELECT p.prosrc,pg_get_functiondef(p.oid) INTO STRICT previous,definition FROM pg_proc p WHERE p.oid=target;
 IF md5(previous) IS DISTINCT FROM 'e8e9af2b679dc02d8c14459eb1a2ae48'
  OR cardinality(string_to_array(definition,anchor))<>2
 THEN RAISE EXCEPTION 'Review the installed cleanup function before changing claim handling'; END IF;
 EXECUTE replace(definition,anchor,replacement);
 IF (SELECT prosrc FROM pg_proc WHERE oid=target) IS DISTINCT FROM replace(previous,anchor,replacement)
 THEN RAISE EXCEPTION 'Cleanup function verification failed'; END IF;
END $migration$;
