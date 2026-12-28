-- Preserve existing B2 rows and all function grants. Abort if another release changed the RPC.
SET LOCAL lock_timeout='3s';
DO $guard$
BEGIN
 IF (SELECT md5(prosrc) FROM pg_proc WHERE oid='tw_identity.personal_storage_v1(text,text)'::regprocedure)
    IS DISTINCT FROM '3714f4500d3a7e1177997c0b2427409a'
 THEN RAISE EXCEPTION 'Unexpected owner file contract'; END IF;
END $guard$;
ALTER TABLE tw_attachment_http_private.owner_files_v1 ADD COLUMN volume_id uuid;
CREATE OR REPLACE FUNCTION tw_identity.personal_storage_v1(p_body text,p_mac text) RETURNS jsonb LANGUAGE plpgsql
 SECURITY DEFINER SET search_path='' AS $command$
DECLARE
 actor uuid:=tw_identity.actor(); req jsonb; org uuid; op text; total bigint; assigned bigint; used bigint;
 volume uuid; item tw_attachment_http_private.owner_files_v1%ROWTYPE; bucket jsonb; answer jsonb;
 ts bigint:=floor(extract(epoch from clock_timestamp())); k bytea; mac bytea; supplied bytea; diff integer:=0;
BEGIN
 IF p_body IS NULL OR octet_length(p_body)>4096 OR p_mac IS NULL OR p_mac!~'^[0-9a-f]{64}$' OR actor IS NULL
 THEN RAISE EXCEPTION 'Access denied' USING errcode='42501'; END IF;
 SELECT material INTO STRICT k FROM tw_attachment_http_private.owner_file_key_v1 WHERE singleton;
 mac:=extensions.hmac(convert_to('owner-files-v1'||chr(10)||p_body,'UTF8'),k,'sha256');
 supplied:=decode(p_mac,'hex');
 FOR i IN 0..31 LOOP diff:=diff | (get_byte(mac,i) # get_byte(supplied,i)); END LOOP;
 IF diff<>0 THEN RAISE EXCEPTION 'Access denied' USING errcode='42501'; END IF;
 req:=p_body::jsonb; org:=(req->>'organizationId')::uuid; op:=req->>'op';
 IF req->>'session' IS NULL OR req->>'session' IS DISTINCT FROM auth.jwt()->>'session_id'
 OR (req->>'actor')::uuid IS DISTINCT FROM actor OR (req->>'expires')::bigint NOT BETWEEN ts AND ts+60
 OR op IS NULL OR op NOT IN ('list','reserve','store','download','delete','finish','recover','vacant')
 THEN RAISE EXCEPTION 'Access denied' USING errcode='42501'; END IF;
 PERFORM 1 FROM tw_identity.organizations o JOIN tw_identity.memberships m ON m.org_id=o.id AND m.principal_id=actor
 WHERE o.id=org AND o.status='active' AND o.owner_id=actor AND m.status='active' FOR SHARE OF o,m;
 IF NOT FOUND THEN RAISE EXCEPTION 'Owner required' USING errcode='42501'; END IF;
 DELETE FROM tw_attachment_http_private.owner_file_nonce_v1 WHERE expires<ts;
 INSERT INTO tw_attachment_http_private.owner_file_nonce_v1 VALUES ((req->>'nonce')::uuid,(req->>'expires')::bigint);
 SELECT tw_billing_private.paid_managed_bytes_v3(org,q.additional_gb) INTO total
 FROM tw_identity.organization_database_quota_v1 q WHERE q.org_id=org FOR UPDATE;
 SELECT coalesce(sum(quota_bytes),0) INTO assigned FROM tw_identity.attachment_destinations
 WHERE org_id=org AND mode='talaworks_managed';
 SELECT coalesce(sum(bytes),0) INTO used FROM tw_attachment_http_private.owner_files_v1 WHERE org_id=org AND state<>'removed';
 IF op='list' THEN
  SELECT coalesce(jsonb_agg(jsonb_build_object('id',f.id,'bytes',f.bytes,'kind',f.kind,'state',f.state,
    'createdAt',f.created_at,'digest',f.digest,'canRecover',f.state='pending' AND f.created_at<clock_timestamp()-interval '15 minutes')
    ORDER BY f.id DESC),'[]'::jsonb)
   INTO answer FROM (SELECT * FROM tw_attachment_http_private.owner_files_v1
    WHERE org_id=org AND uploader=actor AND state<>'removed' AND (req->>'before' IS NULL OR id<(req->>'before')::uuid)
    ORDER BY id DESC LIMIT 51) f;
  RETURN jsonb_build_object('organizationId',org,'files',answer,'limitBytes',total::text,'groupBytes',assigned::text,'usedBytes',used::text);
 END IF;
 IF op IN ('reserve','download') AND total IS NULL THEN RAISE EXCEPTION 'Inactive' USING errcode='42501'; END IF;
 -- The signed backend request alone selects storage. Existing Worker requests omit volume.
 volume:=(req->>'volume')::uuid;
 IF volume IS NULL THEN
  SELECT jsonb_build_object('accountId',account_id,'bucketId',bucket_id) INTO STRICT bucket
  FROM tw_attachment_http_private.managed_bucket_v1 WHERE singleton AND bucket_name='talaworks-production';
 ELSE
  bucket:=jsonb_build_object('volume',volume);
 END IF;
 IF op='reserve' THEN
  -- The quota row above serializes reservations even across separate browser sessions.
  IF EXISTS (SELECT FROM tw_attachment_http_private.owner_files_v1
   WHERE org_id=org AND state<>'removed' AND (volume_id IS DISTINCT FROM volume OR
    (state='pending' AND uploader=actor AND digest=req->>'digest' AND kind=req->>'kind'
     AND bytes=(req->>'bytes')::integer)))
  THEN RAISE EXCEPTION 'Check current uploads' USING errcode='40001'; END IF;
  IF (req->>'bytes')::integer+used+assigned>total THEN RAISE EXCEPTION 'Capacity exceeded' USING errcode='23514'; END IF;
  INSERT INTO tw_attachment_http_private.owner_files_v1(org_id,uploader,bytes,digest,kind,volume_id)
   VALUES(org,actor,(req->>'bytes')::integer,req->>'digest',req->>'kind',volume) RETURNING * INTO item;
 ELSE
  SELECT * INTO item FROM tw_attachment_http_private.owner_files_v1 WHERE id=(req->>'id')::uuid
   AND org_id=org AND uploader=actor AND state<>'removed' AND volume_id IS NOT DISTINCT FROM volume FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Access denied' USING errcode='42501'; END IF;
  IF op='store' AND item.state='pending' AND req->>'generation' IS NOT NULL THEN
   UPDATE tw_attachment_http_private.owner_files_v1 SET generation=req->>'generation',state='stored' WHERE id=item.id;
   RETURN '{"status":"stored"}';
  ELSIF op='delete' AND item.state IN ('stored','deleting') AND req->'confirm'='true'::jsonb THEN
   UPDATE tw_attachment_http_private.owner_files_v1 SET state='deleting' WHERE id=item.id;
  ELSIF op='finish' AND item.state='deleting' AND req->>'generation'=item.generation THEN
   UPDATE tw_attachment_http_private.owner_files_v1 SET state='removed',removed_at=clock_timestamp() WHERE id=item.id;
   RETURN '{"status":"removed"}';
  ELSIF op IN ('recover','vacant') AND item.state='pending' AND item.created_at<clock_timestamp()-interval '15 minutes' THEN
   IF op='vacant' THEN
    UPDATE tw_attachment_http_private.owner_files_v1 SET state='removed',removed_at=clock_timestamp() WHERE id=item.id;
    RETURN '{"status":"removed"}';
   END IF;
  ELSIF op='download' AND item.state='stored' THEN NULL;
  ELSE RAISE EXCEPTION 'State changed' USING errcode='40001'; END IF;
 END IF;
 RETURN bucket||jsonb_build_object('organizationId',org,'id',item.id,'bytes',item.bytes,'digest',item.digest,
  'kind',item.kind,'generation',item.generation);
END $command$;
