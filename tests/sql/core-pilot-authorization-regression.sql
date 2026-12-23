\set ON_ERROR_STOP on
-- Disposable fixture only, after C2/C3/D1 candidates. Never use on hosted DB.
BEGIN;
\if :{?staff_race}
SET LOCAL pilot.staff_race = 'on';
\else
SET LOCAL pilot.staff_race = 'off';
\endif
DO $guard$
BEGIN
 IF current_setting('listen_addresses')<>'' OR current_user<>'fixture'
    OR current_database()<>(CASE WHEN current_setting('pilot.staff_race',true)='on'
      THEN 'pilot_staff_races' ELSE 'postgres' END)
    OR EXISTS(SELECT 1 FROM auth.users)
    OR EXISTS(SELECT 1 FROM tw_identity.organizations) THEN
  RAISE EXCEPTION 'Fresh private core pilot fixture required';
 END IF;
END $guard$;
INSERT INTO auth.users(id,email,email_confirmed_at)
SELECT ('49000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid,
       'pilot'||i||'@example.invalid',now() FROM generate_series(1,4) i;
INSERT INTO auth.sessions(id,user_id)
SELECT ('49100000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid,
       ('49000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid FROM generate_series(1,4) i;

-- Anonymous and authenticated direct access fail by actual execution.
SET LOCAL ROLE anon;
DO $anon$
BEGIN
 BEGIN PERFORM public.tw_c2_session(); RAISE EXCEPTION 'anonymous session RPC accepted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM 1 FROM tw_identity.data_submissions; RAISE EXCEPTION 'anonymous private read accepted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $anon$;
RESET ROLE;
UPDATE tw_identity.data_intake_gate SET enabled=true,processing_enabled=true WHERE singleton;
SET LOCAL ROLE authenticated;
DO $journey$
DECLARE
 owner_id uuid:='49000000-0000-4000-8000-000000000001';
 applicant uuid:='49000000-0000-4000-8000-000000000002';
 outsider uuid:='49000000-0000-4000-8000-000000000003';
 staff uuid:='49000000-0000-4000-8000-000000000004';
 staff_claim text:=jsonb_build_object('sub',staff,'session_id','49100000-0000-4000-8000-000000000004')::text;
 owner_claim text:=jsonb_build_object('sub',owner_id,'session_id','49100000-0000-4000-8000-000000000001')::text;
 applicant_claim text:=jsonb_build_object('sub',applicant,'session_id','49100000-0000-4000-8000-000000000002')::text;
 outsider_claim text:=jsonb_build_object('sub',outsider,'session_id','49100000-0000-4000-8000-000000000003')::text;
 org uuid; other_org uuid; grp uuid; other_grp uuid; invite_id uuid; draft uuid; receipt text;
 group_rev integer; draft_rev integer; r jsonb;
 field_id uuid:='49200000-0000-4000-8000-000000000001';
 draft_key uuid:='49300000-0000-4000-8000-000000000001';
BEGIN
 PERFORM set_config('request.jwt.claims',owner_claim,true);
 r:=public.tw_c2_session();
 IF r->'principal'->>'principalId' IS DISTINCT FROM owner_id::text THEN RAISE EXCEPTION 'session mismatch'; END IF;
 BEGIN PERFORM 1 FROM tw_identity.data_submissions; RAISE EXCEPTION 'authenticated private read accepted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM tw_identity.data_case_state('49300000-0000-4000-8000-000000000099'); RAISE EXCEPTION 'internal helper exposed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 org:=(public.tw_c2_create_org('Pilot tenant A')->>'organizationId')::uuid;
 invite_id:=(public.tw_c2_invite(org,'pilot2@example.invalid',false)->>'invitationId')::uuid;
 PERFORM set_config('request.jwt.claims',outsider_claim,true);
 other_org:=(public.tw_c2_create_org('Pilot tenant B')->>'organizationId')::uuid;
 other_grp:=(public.tw_c3_group_directory_create(other_org,'Other group',gen_random_uuid())->>'groupId')::uuid;
 BEGIN PERFORM public.tw_c2_accept_invite(invite_id); RAISE EXCEPTION 'wrong recipient accepted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM public.tw_c2_org_detail(org); RAISE EXCEPTION 'foreign organization read accepted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 PERFORM set_config('request.jwt.claims',applicant_claim,true);
 IF jsonb_array_length(public.tw_c2_invites()) IS DISTINCT FROM 1 THEN RAISE EXCEPTION 'invitation unavailable'; END IF;
 PERFORM public.tw_c2_accept_invite(invite_id);
 BEGIN PERFORM public.tw_c2_accept_invite(invite_id); RAISE EXCEPTION 'invitation replay accepted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 PERFORM set_config('request.jwt.claims',owner_claim,true);
 r:=public.tw_c3_group_directory_create(org,'Pilot group',gen_random_uuid());
 grp:=(r->>'groupId')::uuid; group_rev:=(r->>'revision')::int;
 IF r->>'status' IS DISTINCT FROM 'paused' THEN RAISE EXCEPTION 'unsafe group default'; END IF;
 r:=public.tw_c3_group_intake_command(org,grp,group_rev,'update_intake',jsonb_build_object('instructions','Pilot data','metadataFields',jsonb_build_array(jsonb_build_object('id',field_id,'label','Reference','type','short_text','required',true))));
 group_rev:=(r->>'revision')::int;
 r:=public.tw_c3_group_intake_command(org,grp,group_rev,'update_eligibility',jsonb_build_object('mode','allowlist','applicantPrincipalIds',jsonb_build_array(applicant),'confirmScopeChange',true));
 group_rev:=(r->>'revision')::int;
 r:=public.tw_d1_publish_rules(org,grp,group_rev,'after_closure');
 IF (r->>'intakeOpened')::boolean IS DISTINCT FROM false THEN RAISE EXCEPTION 'publication opened intake'; END IF;
 group_rev:=(r->>'revision')::int;
 PERFORM public.tw_d1_set_intake(org,grp,group_rev,'open',true);
 PERFORM set_config('request.jwt.claims',applicant_claim,true);
 IF jsonb_array_length(public.tw_c3_group_directory_list(org)->'groups') IS DISTINCT FROM 0 THEN RAISE EXCEPTION 'membership implied group role'; END IF;
 draft:=(public.tw_d1_create_draft(org,grp,1,draft_key)->>'submissionId')::uuid;
 IF (public.tw_d1_create_draft(org,grp,1,draft_key)->>'submissionId') IS DISTINCT FROM draft::text THEN RAISE EXCEPTION 'duplicate draft'; END IF;
 r:=public.tw_d1_draft_command(draft,1,'save',jsonb_build_object(field_id::text,'Pilot reference'));
 BEGIN PERFORM public.tw_d1_draft_command(draft,1,'save',jsonb_build_object(field_id::text,'Changed')); RAISE EXCEPTION 'stale write accepted'; EXCEPTION WHEN serialization_failure THEN NULL; END;
 r:=public.tw_d1_draft_command(draft,(r->>'revision')::int,'submit',NULL);
 receipt:=r->>'receiptId'; draft_rev:=(r->>'revision')::int;
 IF receipt IS NULL THEN RAISE EXCEPTION 'missing receipt'; END IF;
 BEGIN PERFORM public.tw_d1_staff_detail(org,grp,draft); RAISE EXCEPTION 'applicant gained staff access'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 PERFORM set_config('request.jwt.claims',outsider_claim,true);
 BEGIN PERFORM public.tw_d1_my_submission(draft); RAISE EXCEPTION 'foreign receipt read accepted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM public.tw_d1_staff_detail(other_org,other_grp,draft); RAISE EXCEPTION 'foreign case through own group accepted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM public.tw_d1_draft_command(draft,draft_rev,'discard',NULL); RAISE EXCEPTION 'foreign discard accepted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 PERFORM set_config('request.jwt.claims',owner_claim,true);
 BEGIN PERFORM public.tw_d1_my_history(draft); RAISE EXCEPTION 'owner gained personal history access'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 -- Prepare an in-review case only in the isolated database used by the two sessions.
 IF current_setting('pilot.staff_race',true)='on' THEN
  invite_id:=(public.tw_c2_invite(org,'pilot4@example.invalid',false)->>'invitationId')::uuid;
  PERFORM set_config('request.jwt.claims',staff_claim,true);
  PERFORM public.tw_c2_accept_invite(invite_id);
  IF public.tw_d1_received(org)->'items' IS DISTINCT FROM '[]'::jsonb THEN RAISE EXCEPTION 'unassigned staff saw a case'; END IF;
  PERFORM set_config('request.jwt.claims',owner_claim,true);
  group_rev:=(public.tw_c3_group_directory_detail(org,grp)->'group'->>'revision')::int;
  PERFORM public.tw_c3_group_directory_command(org,grp,group_rev,'assign_role',staff,'Processor');
  PERFORM set_config('request.jwt.claims',staff_claim,true);
  r:=public.tw_d1_staff_command(org,grp,draft,draft_rev,'start_review','');
  draft_rev:=(r->'submission'->>'revision')::int;
  IF r->'workflow'->>'state' IS DISTINCT FROM 'in_review' OR r->'allowedCommands' IS DISTINCT FROM '[]'::jsonb THEN
   RAISE EXCEPTION 'processor permission mismatch';
  END IF;
  BEGIN PERFORM public.tw_d1_staff_command(org,grp,draft,draft_rev,'approve','Denied'); RAISE EXCEPTION 'processor approved'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  PERFORM set_config('request.jwt.claims',owner_claim,true);
  group_rev:=(public.tw_c3_group_directory_detail(org,grp)->'group'->>'revision')::int;
  PERFORM public.tw_c3_group_directory_command(org,grp,group_rev,'assign_role',applicant,'Approver');
  PERFORM set_config('request.jwt.claims',applicant_claim,true);
  IF public.tw_d1_staff_detail(org,grp,draft)->'allowedCommands' IS DISTINCT FROM '[]'::jsonb THEN RAISE EXCEPTION 'self approval offered'; END IF;
  BEGIN PERFORM public.tw_d1_staff_command(org,grp,draft,draft_rev,'approve','Denied'); RAISE EXCEPTION 'applicant self-approved'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  PERFORM set_config('request.jwt.claims',owner_claim,true);
  -- Restore the applicant to personal access only before testing the staff decision.
  group_rev:=(public.tw_c3_group_directory_detail(org,grp)->'group'->>'revision')::int;
  PERFORM public.tw_c3_group_directory_command(org,grp,group_rev,'revoke_role',applicant,NULL);
  group_rev:=(public.tw_c3_group_directory_detail(org,grp)->'group'->>'revision')::int;
  PERFORM public.tw_c3_group_directory_command(org,grp,group_rev,'assign_role',staff,'Approver');
  PERFORM set_config('request.jwt.claims',staff_claim,true);
  IF (public.tw_d1_staff_detail(org,grp,draft)->'allowedCommands' ? 'approve') IS NOT TRUE THEN RAISE EXCEPTION 'approval unavailable before revocation'; END IF;
  RETURN;
 END IF;
 r:=public.tw_d1_staff_command(org,grp,draft,draft_rev,'start_review','');
 r:=public.tw_d1_staff_command(org,grp,draft,(r->'submission'->>'revision')::int,'approve','Pilot approved');
 r:=public.tw_d1_staff_command(org,grp,draft,(r->'submission'->>'revision')::int,'close','Pilot closed');
 IF r->'workflow'->>'state' IS DISTINCT FROM 'closed' OR r->'submission'->>'receiptId' IS DISTINCT FROM receipt THEN RAISE EXCEPTION 'closure or receipt mismatch'; END IF;
 group_rev:=(public.tw_c3_group_directory_detail(org,grp)->'group'->>'revision')::int;
 PERFORM public.tw_c3_group_directory_command(org,grp,group_rev,'assign_role',applicant,'Viewer');
 PERFORM set_config('request.jwt.claims',applicant_claim,true);
 r:=public.tw_d1_staff_detail(org,grp,draft);
 IF jsonb_array_length(r->'allowedCommands') IS DISTINCT FROM 0 THEN RAISE EXCEPTION 'Viewer gained processing authority'; END IF;
 PERFORM set_config('request.jwt.claims',owner_claim,true);
 PERFORM public.tw_c2_revoke_member(org,applicant);
 PERFORM set_config('request.jwt.claims',applicant_claim,true);
 BEGIN PERFORM public.tw_c3_group_directory_detail(org,grp); RAISE EXCEPTION 'revoked group access retained'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM public.tw_d1_staff_detail(org,grp,draft); RAISE EXCEPTION 'revoked staff access retained'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 IF public.tw_d1_my_submission(draft)->>'receiptId' IS DISTINCT FROM receipt OR public.tw_d1_my_history(draft)->'workflow'->>'decision' IS DISTINCT FROM 'approved' THEN RAISE EXCEPTION 'membership revocation destroyed personal receipt'; END IF;
 PERFORM set_config('request.jwt.claims',owner_claim,true);
 invite_id:=(public.tw_c2_invite(org,'pilot2@example.invalid',false)->>'invitationId')::uuid;
 PERFORM set_config('request.jwt.claims',applicant_claim,true);
 PERFORM public.tw_c2_accept_invite(invite_id);
 IF jsonb_array_length(public.tw_c3_group_directory_list(org)->'groups') IS DISTINCT FROM 0 THEN RAISE EXCEPTION 'rejoining revived revoked group role'; END IF;
 -- A different account's session cannot be substituted.
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',applicant,'session_id','49100000-0000-4000-8000-000000000001')::text,true);
 BEGIN PERFORM public.tw_d1_my_history(draft); RAISE EXCEPTION 'foreign session accepted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RAISE NOTICE 'PASS core pilot invitation, cross-tenant access, receipt, staff closure, revocation and rejoin';
END $journey$;
RESET ROLE;
\if :{?staff_race}
COMMIT;
\else
DELETE FROM auth.sessions WHERE user_id='49000000-0000-4000-8000-000000000002';
SET LOCAL ROLE authenticated;
DO $revoked$
BEGIN
 PERFORM set_config('request.jwt.claims','{"sub":"49000000-0000-4000-8000-000000000002","session_id":"49100000-0000-4000-8000-000000000002"}',true);
 BEGIN PERFORM public.tw_c2_session(); RAISE EXCEPTION 'removed session accepted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM public.tw_d1_my_list(); RAISE EXCEPTION 'removed session could read list'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RAISE NOTICE 'PASS removed session denied by actual SQL';
END $revoked$;
RESET ROLE;
ROLLBACK;
\endif
