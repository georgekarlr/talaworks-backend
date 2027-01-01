-- Run once on the existing native database. Only fictional portal records
-- belong here. The separate partner registry and native case tables are not used.
CREATE SCHEMA talabridge_demo;
REVOKE ALL ON SCHEMA talabridge_demo FROM PUBLIC, anon, authenticated, service_role;
CREATE TABLE talabridge_demo.gateway (
  singleton boolean PRIMARY KEY DEFAULT true CHECK (singleton),
  digest bytea NOT NULL CHECK (octet_length(digest)=32)
);
CREATE TABLE talabridge_demo.apps (
  owner uuid NOT NULL,
  id uuid NOT NULL,
  name text NOT NULL CHECK (length(name) BETWEEN 1 AND 60 AND name=btrim(name)),
  revision integer NOT NULL DEFAULT 1,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  data jsonb NOT NULL CHECK (jsonb_typeof(data)='object' AND octet_length(data::text)<=49152),
  PRIMARY KEY(owner,id)
);
CREATE UNIQUE INDEX demo_names ON talabridge_demo.apps(owner,lower(name));
ALTER TABLE talabridge_demo.apps ENABLE ROW LEVEL SECURITY;
ALTER TABLE talabridge_demo.gateway ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ALL TABLES IN SCHEMA talabridge_demo FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION talabridge_demo.store(p_input jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $body$
DECLARE
  actor uuid;
  target uuid;
  action text:=p_input->>'action';
  payload jsonb:=p_input->'data';
  row_data jsonb;
  proof text:=current_setting('request.headers',true)::jsonb->>'x-talabridge-demo';
BEGIN
  IF proof IS NULL OR length(proof)<>64 OR NOT EXISTS (
    SELECT 1 FROM talabridge_demo.gateway WHERE digest=sha256(convert_to(proof,'UTF8'))
  ) THEN RAISE EXCEPTION 'Denied' USING errcode='42501'; END IF;
  actor:=tw_identity.actor();
  IF actor IS NULL OR actor IS DISTINCT FROM (p_input->>'actor')::uuid THEN
    RAISE EXCEPTION 'Denied' USING errcode='42501';
  END IF;
  IF action='list' THEN
    RETURN (SELECT coalesce(jsonb_agg(jsonb_build_object(
      'id',id,'version',revision,'name',name,'created',data->'created','revoked',data->'revoked',
      'permissions',data->'permissions','phase',data->'phase') ORDER BY created_at DESC,id),'[]'::jsonb)
      FROM talabridge_demo.apps WHERE owner=actor);
  END IF;
  target:=(p_input->>'id')::uuid;
  IF action='read' THEN
    SELECT jsonb_build_object('version',revision,'data',data) INTO row_data
      FROM talabridge_demo.apps WHERE owner=actor AND id=target;
    RETURN row_data;
  ELSIF action='register' THEN
    PERFORM pg_advisory_xact_lock(hashtextextended('talabridge-demo/'||actor::text,0));
    IF (SELECT count(*) FROM talabridge_demo.apps WHERE owner=actor)>=12 THEN RETURN 'false'::jsonb; END IF;
    INSERT INTO talabridge_demo.apps(owner,id,name,data) VALUES (actor,target,payload->>'name',payload)
      ON CONFLICT DO NOTHING;
  ELSIF action='save' THEN
    UPDATE talabridge_demo.apps SET data=payload,revision=revision+1
      WHERE owner=actor AND id=target AND revision=(p_input->>'version')::int
        AND name=payload->>'name' AND data->>'revoked'='false';
  ELSIF action='remove' THEN
    DELETE FROM talabridge_demo.apps WHERE owner=actor AND id=target
      AND revision=(p_input->>'version')::int AND data->>'revoked'='true';
  ELSE
    RAISE EXCEPTION 'Unknown action' USING errcode='22023';
  END IF;
  RETURN to_jsonb(FOUND);
END
$body$;
REVOKE ALL ON FUNCTION talabridge_demo.store(jsonb) FROM PUBLIC, anon, authenticated, service_role;
GRANT USAGE ON SCHEMA talabridge_demo TO authenticated;
GRANT EXECUTE ON FUNCTION talabridge_demo.store(jsonb) TO authenticated;

CREATE FUNCTION public.tw_talabridge_demo_v1(p_input jsonb) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path='' AS $body$
  SELECT talabridge_demo.store(p_input);
$body$;
REVOKE ALL ON FUNCTION public.tw_talabridge_demo_v1(jsonb) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.tw_talabridge_demo_v1(jsonb) TO authenticated;
NOTIFY pgrst, 'reload schema';
