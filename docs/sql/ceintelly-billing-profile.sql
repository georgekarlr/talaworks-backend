-- Apply after the annual collection and identity migrations.
BEGIN;
SET LOCAL lock_timeout='4s';
CREATE TABLE tw_collection.billing_profiles (
  org_id uuid PRIMARY KEY REFERENCES tw_identity.organizations(id),
  revision integer NOT NULL CHECK(revision>0),
  buyer text NOT NULL CHECK(length(trim(buyer)) BETWEEN 1 AND 150),
  email text NOT NULL CHECK(length(email) BETWEEN 5 AND 254),
  address text NOT NULL CHECK(length(address)<=240),
  tin text NOT NULL CHECK(length(tin)<=18),
  branch text NOT NULL CHECK(branch='' OR (tin<>'' AND branch ~ '^[0-9]{3,5}$')),
  updated_by uuid NOT NULL,
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
ALTER TABLE tw_collection.billing_profiles ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON tw_collection.billing_profiles FROM PUBLIC,anon,authenticated;

CREATE FUNCTION tw_collection.billing_profile(p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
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
      INSERT INTO tw_collection.billing_profiles(org_id,revision,buyer,email,address,tin,branch,updated_by)
        VALUES(target,1,data->>'buyer',data->>'email',data->>'address',data->>'tin',data->>'branch',actor)
        ON CONFLICT(org_id) DO NOTHING RETURNING * INTO result;
    ELSE
      UPDATE tw_collection.billing_profiles SET buyer=data->>'buyer',email=data->>'email',
        address=data->>'address',tin=data->>'tin',branch=data->>'branch',updated_by=actor,
        revision=revision+1,updated_at=clock_timestamp()
        WHERE org_id=target AND revision=prior RETURNING * INTO result;
    END IF;
    IF result.org_id IS NULL THEN RETURN jsonb_build_object('conflict',true); END IF;
  ELSE
    RAISE EXCEPTION 'Invalid operation';
  END IF;
  RETURN jsonb_build_object('profile',jsonb_build_object('revision',result.revision,'buyer',result.buyer,
    'email',result.email,'address',result.address,'tin',result.tin,'branch',result.branch));
END $$;
REVOKE ALL ON FUNCTION tw_collection.billing_profile(jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION tw_collection.billing_profile(jsonb) TO anon;
CREATE FUNCTION public.tw_ceintelly_billing_v1(p jsonb) RETURNS jsonb LANGUAGE sql SECURITY INVOKER
 SET search_path='' AS $$ SELECT tw_collection.billing_profile(p) $$;
REVOKE ALL ON FUNCTION public.tw_ceintelly_billing_v1(jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.tw_ceintelly_billing_v1(jsonb) TO anon;
NOTIFY pgrst,'reload schema';
COMMIT;
