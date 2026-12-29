-- Check the current seat once per candidate organization in this statement.
-- Keep the actor, grant, ownership, archive, stage and applicant predicates intact.
SET LOCAL lock_timeout='1s';
SET LOCAL statement_timeout='12s';
DO $migration$
DECLARE
 target regprocedure:='tw_identity.scoped_notice_feed_v1(uuid,text,uuid)'::regprocedure;
 previous text;
 definition text;
 anchor constant text:=$old$ with staff_groups as materialized (
  select k.org_id,k.group_id,k.preset from tw_identity.group_grants k
  join tw_identity.groups g on g.org_id=k.org_id and g.id=k.group_id and g.status<>'archived'
  where (p_scope is null or (p_scope='staff' and k.org_id=p_org))
   and k.principal_id=a and (k.preset='Owner')=(g.owner_id=a)
   and k.preset in ('Owner','Manager','Approver','Processor','Viewer') and tw_identity.member_of(k.org_id,a)
$old$;
 replacement constant text:=$new$ with candidate_grants as materialized (
  select k.org_id,k.group_id,k.preset from tw_identity.group_grants k
  join tw_identity.groups g on g.org_id=k.org_id and g.id=k.group_id and g.status<>'archived'
  where (p_scope is null or (p_scope='staff' and k.org_id=p_org))
   and k.principal_id=a and (k.preset='Owner')=(g.owner_id=a)
   and k.preset in ('Owner','Manager','Approver','Processor','Viewer')

 ), candidate_orgs as materialized (
  select distinct org_id from candidate_grants
 ), permitted_orgs as materialized (
  select d.org_id from candidate_orgs d where tw_identity.member_of(d.org_id,a)
 ), staff_groups as materialized (
  select k.org_id,k.group_id,k.preset from candidate_grants k
  join permitted_orgs p on p.org_id=k.org_id
$new$;
BEGIN
 SELECT prosrc,pg_get_functiondef(oid) INTO STRICT previous,definition FROM pg_proc WHERE oid=target;
 IF md5(previous) IS DISTINCT FROM '354ea66d19d152ad66b3ed82ec760618'
 OR cardinality(string_to_array(definition,anchor))<>2
 OR NOT EXISTS(SELECT FROM pg_proc WHERE oid='tw_identity.member_of(uuid,uuid)'::regprocedure
   AND provolatile='s' AND md5(prosrc)='6cc35de64bf68c3940d6a786be150e23')
 THEN RAISE EXCEPTION 'Review Action Center and membership functions before upgrading'; END IF;
 EXECUTE replace(definition,anchor,replacement);
 IF (SELECT prosrc FROM pg_proc WHERE oid=target) IS DISTINCT FROM replace(previous,anchor,replacement)
 THEN RAISE EXCEPTION 'Unexpected Action Center definition'; END IF;
END $migration$;
