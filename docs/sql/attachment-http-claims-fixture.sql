-- Read-only synthetic decision table. No business tables or persistent DDL.
WITH base AS (
 SELECT 'authenticator'::text AS connection_login,
 'tw_attachment_http_transfer'::text AS effective_role,
 'tw_attachment_http_transfer'::text AS expected_role,
 '11111111-1111-4111-8111-111111111111'::uuid AS registered_subject,
 '22222222-2222-4222-8222-222222222222'::uuid AS active_session,
 jsonb_build_object('role','tw_attachment_http_transfer','iss','https://aqrhqluszkaljzcfogdo.supabase.co/auth/v1',
 'aud','authenticated','is_anonymous',false,'sub','11111111-1111-4111-8111-111111111111',
 'session_id','22222222-2222-4222-8222-222222222222','iat',1000,'exp',1300) AS claims
), cases AS (
 SELECT v.name,v.want,b.connection_login,v.role AS effective_role,b.expected_role,
 b.claims||v.patch AS claims,b.registered_subject,b.active_session,v.registry_enabled,
 v.account_active,v.session_active,v.now_epoch
 FROM base b CROSS JOIN (VALUES
 ('valid',true,'tw_attachment_http_transfer','{}'::jsonb,true,true,true,1001::bigint),
 ('wrong role',false,'tw_attachment_http_cleanup','{}',true,true,true,1001),
 ('wrong claim role',false,'tw_attachment_http_transfer','{"role":"authenticated"}',true,true,true,1001),
 ('wrong issuer',false,'tw_attachment_http_transfer','{"iss":"https://other.invalid"}',true,true,true,1001),
 ('wrong subject',false,'tw_attachment_http_transfer','{"sub":"other"}',true,true,true,1001),
 ('wrong session',false,'tw_attachment_http_transfer','{"session_id":"other"}',true,true,true,1001),
 ('anonymous',false,'tw_attachment_http_transfer','{"is_anonymous":true}',true,true,true,1001),
 ('missing anonymous',false,'tw_attachment_http_transfer','{"is_anonymous":null}',true,true,true,1001),
 ('wrong audience',false,'tw_attachment_http_transfer','{"aud":["authenticated"]}',true,true,true,1001),
 ('expired',false,'tw_attachment_http_transfer','{}',true,true,true,1300),
 ('future issued',false,'tw_attachment_http_transfer','{}',true,true,true,999),
 ('long token',false,'tw_attachment_http_transfer','{"exp":1301}',true,true,true,1001),
 ('malformed expiry',false,'tw_attachment_http_transfer','{"exp":"not a number"}',true,true,true,1001),
 ('disabled registry',false,'tw_attachment_http_transfer','{}',false,true,true,1001),
 ('inactive account',false,'tw_attachment_http_transfer','{}',true,false,true,1001),
 ('revoked session',false,'tw_attachment_http_transfer','{}',true,true,false,1001)
 ) v(name,want,role,patch,registry_enabled,account_active,session_active,now_epoch)
), evaluated AS (
 SELECT name,want,coalesce(
  connection_login='authenticator'
  and effective_role=expected_role
  and expected_role in ('tw_attachment_http_transfer','tw_attachment_http_cleanup')
  and claims->>'role'=expected_role
  and claims->>'iss'='https://aqrhqluszkaljzcfogdo.supabase.co/auth/v1'
  and claims->'aud'='"authenticated"'::jsonb
  and claims->'is_anonymous'='false'::jsonb
  and claims->>'sub'=registered_subject::text
  and claims->>'session_id'=active_session::text
  and registry_enabled and account_active and session_active
  and jsonb_typeof(claims->'iat')='number' and jsonb_typeof(claims->'exp')='number'
  and (claims->>'iat') ~ '^[0-9]{1,12}$' and (claims->>'exp') ~ '^[0-9]{1,12}$'
  and case when (claims->>'iat') ~ '^[0-9]{1,12}$' and (claims->>'exp') ~ '^[0-9]{1,12}$'
    then (claims->>'iat')::bigint <= now_epoch and (claims->>'exp')::bigint > now_epoch
      and (claims->>'exp')::bigint-(claims->>'iat')::bigint between 1 and 300
    else false end
,false) AS got FROM cases
)
SELECT count(*) AS cases, count(*) FILTER (WHERE got=want) AS passed,
 coalesce(jsonb_agg(name) FILTER (WHERE got IS DISTINCT FROM want),'[]'::jsonb) AS failures FROM evaluated;
