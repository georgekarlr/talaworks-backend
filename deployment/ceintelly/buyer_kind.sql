alter table tw_collection.billing_profiles add column buyer_kind text
 check (buyer_kind in ('individual','business','government','institution') and (buyer_kind='individual' or
   (nullif(trim(address),'') is not null and length(regexp_replace(tin,'[^0-9]','','g'))>=9)));
CREATE OR REPLACE FUNCTION tw_collection.billing_profile(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  token text:=current_setting('request.headers',true)::jsonb->>'x-tw-collection';
  target uuid; actor uuid; prior integer; data jsonb; result tw_collection.billing_profiles%rowtype;
BEGIN
  IF token IS NULL OR length(token)<>64 OR NOT EXISTS(SELECT FROM tw_collection.verifier
    WHERE fingerprint=sha256(convert_to(token,'UTF8')))
  THEN RAISE EXCEPTION 'Collection authentication required' USING errcode='42501'; END IF;
  target:=(p->>'organization_id')::uuid;
  actor:=(p->>'account_id')::uuid;
  PERFORM 1 FROM tw_identity.organizations o JOIN tw_identity.memberships m
    ON m.org_id=o.id AND m.principal_id=o.owner_id AND m.status='active'
    WHERE o.id=target AND o.status='active' AND o.owner_id=actor FOR SHARE OF o,m;
  IF NOT FOUND THEN RAISE EXCEPTION 'Owner required' USING errcode='42501'; END IF;

  IF p->>'action'='read' THEN
    SELECT * INTO result FROM tw_collection.billing_profiles WHERE org_id=target;
    IF NOT FOUND THEN RETURN jsonb_build_object('profile',null); END IF;
  ELSIF p->>'action'='save' THEN
    data:=p->'profile';
    prior:=(data->>'revision')::integer;
    IF prior=0 THEN
      INSERT INTO tw_collection.billing_profiles(org_id,revision,buyer,email,address,tin,branch,buyer_kind,updated_by)
        VALUES(target,1,data->>'buyer',data->>'email',data->>'address',data->>'tin',data->>'branch',data->>'kind',actor)
        ON CONFLICT(org_id) DO NOTHING RETURNING * INTO result;
    ELSE
      UPDATE tw_collection.billing_profiles SET buyer=data->>'buyer',email=data->>'email',
        address=data->>'address',tin=data->>'tin',branch=data->>'branch',buyer_kind=data->>'kind',updated_by=actor,
        revision=revision+1,updated_at=clock_timestamp()
        WHERE org_id=target AND revision=prior AND (buyer_kind IS NULL OR data->>'kind' IS NOT NULL) RETURNING * INTO result;
    END IF;
    IF result.org_id IS NULL THEN RETURN jsonb_build_object('conflict',true); END IF;
  ELSE
    RAISE EXCEPTION 'Invalid operation';
  END IF;
  RETURN jsonb_build_object('profile',jsonb_build_object('revision',result.revision,'buyer',result.buyer,
    'email',result.email,'address',result.address,'tin',result.tin,'branch',result.branch) || case when result.buyer_kind is null then '{}'::jsonb else jsonb_build_object('kind',result.buyer_kind) end);
END $function$;
