\set ON_ERROR_STOP on
BEGIN;

-- Configure a deterministic Student proof request and test private asset before
-- switching to the authenticated role.
INSERT INTO public.student_verifications(user_id,status,document_type,file_path)
VALUES ('00000000-0000-0000-0000-000000000006','pending','bonafide',
        '00000000-0000-0000-0000-000000000006/bonafide.pdf');
INSERT INTO public.age_verifications(user_id,date_of_birth,status)
VALUES ('00000000-0000-0000-0000-000000000006',(current_date - interval '20 years')::date,'approved');
INSERT INTO storage.objects(bucket_id,name)
VALUES ('verification-proofs','00000000-0000-0000-0000-000000000006/bonafide.pdf');

-- An Athlete cannot self-assign the verified badge through the generic profile API.
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000006',true);
SET LOCAL ROLE authenticated;
UPDATE public.profiles SET verified_athlete=true
WHERE user_id='00000000-0000-0000-0000-000000000006';
DO $test$
DECLARE v_verified boolean;
BEGIN
  SELECT verified_athlete INTO v_verified FROM public.profiles
  WHERE user_id='00000000-0000-0000-0000-000000000006';
  IF v_verified IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'Athlete self-service profile update bypassed the verified badge guard';
  END IF;
END;
$test$;
RESET ROLE;

-- Super Admin role changes pass through the protected entitlement projection.
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
SET LOCAL ROLE authenticated;
DO $test$
BEGIN
  BEGIN
    PERFORM public.admin_set_user_role(
      '00000000-0000-0000-0000-000000000006'::uuid,'admin'::text,'  '::text
    );
    RAISE EXCEPTION 'Blank role-change reason was accepted';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM='Blank role-change reason was accepted' THEN RAISE; END IF;
  END;
END;
$test$;
SELECT public.admin_set_user_role('00000000-0000-0000-0000-000000000006'::uuid,'admin'::text,'Promote athlete to Admin for controlled role workflow regression test.'::text);
DO $test$
DECLARE v_role text;
BEGIN
  SELECT role INTO v_role FROM public.profiles
  WHERE user_id='00000000-0000-0000-0000-000000000006';
  IF v_role <> 'admin' THEN
    RAISE EXCEPTION 'Super Admin role promotion failed: got %',v_role;
  END IF;
END;
$test$;
SELECT public.admin_set_user_role('00000000-0000-0000-0000-000000000006'::uuid,'athlete'::text,'Restore test athlete role after controlled role workflow regression test.'::text);
DO $test$
DECLARE v_role text;
BEGIN
  SELECT role INTO v_role FROM public.profiles
  WHERE user_id='00000000-0000-0000-0000-000000000006';
  IF v_role <> 'athlete' THEN
    RAISE EXCEPTION 'Super Admin role demotion failed: got %',v_role;
  END IF;
END;
$test$;
RESET ROLE;

-- Even Super Admin cannot bypass provider settlement, Student review RPC,
-- server-metered usage or append-only audit mutation boundaries.
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
SET LOCAL ROLE authenticated;
DO $test$
DECLARE v_rows integer;
BEGIN
  UPDATE public.subscriptions SET status='canceled'
  WHERE user_id='00000000-0000-0000-0000-000000000006';
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  IF v_rows <> 0 THEN RAISE EXCEPTION 'Super Admin must not manually mutate subscription settlement'; END IF;

  UPDATE public.student_verifications SET status='approved'
  WHERE user_id='00000000-0000-0000-0000-000000000006';
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  IF v_rows <> 0 THEN RAISE EXCEPTION 'Super Admin must use the audited Student verification RPC'; END IF;

  UPDATE public.ai_usage_events SET payload='{"tokens":999}'::jsonb
  WHERE user_id='00000000-0000-0000-0000-000000000006';
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  IF v_rows <> 0 THEN RAISE EXCEPTION 'Super Admin must not mutate server-metered AI usage'; END IF;

  UPDATE public.audit_logs SET action='tampered'
  WHERE action='user.role_change';
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  IF v_rows <> 0 THEN RAISE EXCEPTION 'Platform audit history must be append-only'; END IF;
END;
$test$;
RESET ROLE;

-- Super Admin assigns scoped roles to existing administrator accounts.
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
SET LOCAL ROLE authenticated;
DO $test$
BEGIN
  BEGIN
    PERFORM public.admin_assign_platform_role('00000000-0000-0000-0000-000000000002','verification','  ');
    RAISE EXCEPTION 'Blank permission-scope reason was accepted';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM='Blank permission-scope reason was accepted' THEN RAISE; END IF;
  END;
END;
$test$;
SELECT public.admin_assign_platform_role('00000000-0000-0000-0000-000000000002','verification','Assign Verification scope for proof and Athlete badge review duties.');
SELECT public.admin_assign_platform_role('00000000-0000-0000-0000-000000000003','finance','Assign Finance scope for read-only provider settlement oversight.');
SELECT public.admin_assign_platform_role('00000000-0000-0000-0000-000000000004','operations','Assign Operations scope for account safety and platform configuration.');

DO $test$
DECLARE
  v_overview jsonb;
  v_audit_count integer;
BEGIN
  IF NOT private.platform_admin_has_permission('platform.roles.manage') THEN
    RAISE EXCEPTION 'Super Admin should have all platform permissions';
  END IF;
  v_overview := public.get_platform_admin_overview();
  IF (v_overview->>'users')::integer <> 6 THEN
    RAISE EXCEPTION 'Platform overview must count seeded users';
  END IF;
  SELECT count(*) INTO v_audit_count
  FROM public.get_platform_admin_audit(100);
  IF v_audit_count < 3 THEN RAISE EXCEPTION 'Permission-scope actions must be audited'; END IF;
END;
$test$;
RESET ROLE;

-- Verification Admin sees only the Student proof queue, can read its short-lived
-- proof object, but cannot browse unrelated profile rows or alter platform roles.
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
SET LOCAL ROLE authenticated;
DO $test$
DECLARE
  v_permissions jsonb;
  v_profiles integer;
  v_queue integer;
  v_direct_proofs integer;
  v_assets integer;
  v_overview jsonb;
BEGIN
  v_permissions := public.get_my_platform_admin_permissions();
  IF NOT (v_permissions->'permissions' ? 'verification.review') THEN
    RAISE EXCEPTION 'Verification Admin is missing verification.review permission';
  END IF;

  SELECT count(*) INTO v_profiles FROM public.profiles;
  IF v_profiles <> 1 THEN RAISE EXCEPTION 'Scoped Verification Admin must not browse the full profile directory'; END IF;
  v_overview := public.get_platform_admin_overview();
  IF v_overview->'active_subscriptions' <> 'null'::jsonb
     OR v_overview->'users' <> 'null'::jsonb
     OR v_overview->'pending_student_verifications' = 'null'::jsonb THEN
    RAISE EXCEPTION 'Verification Admin overview leaked metrics outside its permission scope';
  END IF;

  SELECT count(*) INTO v_queue FROM public.search_athlete_verification_reviews('Test Athlete',20);
  IF v_queue <> 1 THEN RAISE EXCEPTION 'Verification Admin should find one matching Athlete account'; END IF;
  IF NOT public.is_age_approved('00000000-0000-0000-0000-000000000006') THEN
    RAISE EXCEPTION 'Verification Admin with verification.read must inspect the Athlete age-approval state';
  END IF;
  IF NOT public.can_view_athlete('00000000-0000-0000-0000-000000000006') THEN
    RAISE EXCEPTION 'Verification Admin with verification.read must use the athlete access helper';
  END IF;

  IF NOT private.platform_admin_has_permission('verification.athlete.manage') THEN
    RAISE EXCEPTION 'Verification Admin is missing Athlete verification management permission';
  END IF;

  SELECT count(*) INTO v_direct_proofs FROM public.student_verifications;
  IF v_direct_proofs <> 0 THEN RAISE EXCEPTION 'Scoped Verification Admin must use the pending-proof RPC, not direct proof-table access'; END IF;

  SELECT count(*) INTO v_queue FROM public.get_student_verification_queue();
  IF v_queue <> 2 THEN RAISE EXCEPTION 'Verification Admin should see the two pending Student proofs'; END IF;

  SELECT count(*) INTO v_assets FROM storage.objects
  WHERE bucket_id='verification-proofs';
  IF v_assets <> 2 THEN RAISE EXCEPTION 'Verification Admin should read only proof bucket assets allowed by the review policy'; END IF;

  BEGIN
    PERFORM public.admin_set_user_role('00000000-0000-0000-0000-000000000006','super_admin','Scoped reviewer must not change platform roles.');
    RAISE EXCEPTION 'Scoped Verification Admin unexpectedly changed a platform role';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM = 'Scoped Verification Admin unexpectedly changed a platform role' THEN RAISE; END IF;
  END;
END;
$test$;

SELECT public.admin_set_athlete_verified(
  '00000000-0000-0000-0000-000000000006',
  true,
  'Reviewed federation competition certificate and matching AthleteN profile details.'
);
DO $test$
DECLARE v_verified boolean; v_audit integer;
BEGIN
  SELECT verified_athlete INTO v_verified
  FROM public.search_athlete_verification_reviews('Test Athlete',20)
  WHERE user_id='00000000-0000-0000-0000-000000000006';
  IF v_verified IS DISTINCT FROM true THEN RAISE EXCEPTION 'Athlete verification was not granted'; END IF;
  SELECT count(*) INTO v_audit FROM public.get_platform_admin_audit(100)
  WHERE action='verification.athlete.verified';
  IF v_audit < 1 THEN RAISE EXCEPTION 'Athlete verification must be audited'; END IF;
END;
$test$;
SELECT public.admin_set_athlete_verified(
  '00000000-0000-0000-0000-000000000006',
  false,
  'Re-review found that the submitted federation document could not be independently confirmed.'
);

DO $test$
DECLARE
  v_request_id uuid;
  v_result jsonb;
  v_pending integer;
  v_audit integer;
BEGIN
  -- Scoped Verification Admins intentionally cannot query the raw proof table.
  -- Obtain the request ID through the permission-checked queue RPC.
  SELECT request.id INTO v_request_id
  FROM public.get_student_verification_queue() AS request
  WHERE request.document_type='bonafide'
  LIMIT 1;
  IF v_request_id IS NULL THEN
    RAISE EXCEPTION 'Bonafide proof is missing from the authorised review queue';
  END IF;

  v_result := public.admin_review_student_verification(
    v_request_id,
    'approved',
    'Bonafide school document reviewed; athlete name and current academic year are legible.'
  );
  IF v_result->>'status' <> 'approved' THEN
    RAISE EXCEPTION 'Verification review RPC did not confirm approval';
  END IF;

  SELECT count(*) INTO v_pending
  FROM public.get_student_verification_queue() AS request
  WHERE request.document_type='bonafide';
  IF v_pending <> 0 THEN
    RAISE EXCEPTION 'Approved proof must leave the pending Student review queue';
  END IF;

  SELECT count(*) INTO v_audit FROM public.get_platform_admin_audit(100)
  WHERE action='verification.student.approved'
    AND reason='Bonafide school document reviewed; athlete name and current academic year are legible.';
  IF v_audit < 1 THEN RAISE EXCEPTION 'Student verification decision and reason must be audited'; END IF;
END;
$test$;
RESET ROLE;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000006',true);
SET LOCAL ROLE authenticated;
DO $test$
DECLARE v_notifications integer;
BEGIN
  SELECT count(*) INTO v_notifications FROM public.notifications
  WHERE user_id=(SELECT auth.uid()) AND notification_type='verification';
  IF v_notifications < 1 THEN RAISE EXCEPTION 'Athlete was not notified of Student verification result'; END IF;
END;
$test$;
RESET ROLE;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
SET LOCAL ROLE authenticated;
DO $test$
DECLARE v_request_id uuid;
BEGIN
  SELECT request.id INTO v_request_id
  FROM public.get_student_verification_queue() AS request
  WHERE request.status='pending'
  LIMIT 1;
  BEGIN
    PERFORM public.admin_review_student_verification(
      v_request_id,
      'rejected',
      '  '
    );
    RAISE EXCEPTION 'Blank verification decision reason was accepted';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM = 'Blank verification decision reason was accepted' THEN RAISE; END IF;
  END;
END;
$test$;
RESET ROLE;

-- Finance Admin can view provider-controlled subscription state but cannot edit it.
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',true);
SET LOCAL ROLE authenticated;
DO $test$
DECLARE v_rows integer; v_subscriptions integer; v_payments integer; v_overview jsonb;
BEGIN
  v_overview := public.get_platform_admin_overview();
  IF v_overview->'active_subscriptions' = 'null'::jsonb
     OR v_overview->'pending_student_verifications' <> 'null'::jsonb
     OR v_overview->'users' <> 'null'::jsonb THEN
    RAISE EXCEPTION 'Finance Admin overview leaked metrics outside its permission scope';
  END IF;
  SELECT count(*) INTO v_subscriptions FROM public.subscriptions;
  SELECT count(*) INTO v_payments FROM public.payment_events;
  IF v_subscriptions <> 1 OR v_payments <> 1 THEN
    RAISE EXCEPTION 'Finance Admin should read subscription and payment event ledgers';
  END IF;
  UPDATE public.subscriptions SET status='canceled'
  WHERE user_id='00000000-0000-0000-0000-000000000006';
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  IF v_rows <> 0 THEN RAISE EXCEPTION 'Finance Admin must not mutate provider-settled subscription state'; END IF;
  UPDATE public.payment_events SET status='refunded'
  WHERE user_id='00000000-0000-0000-0000-000000000006';
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  IF v_rows <> 0 THEN RAISE EXCEPTION 'Finance Admin must not mutate provider payment event history'; END IF;
  BEGIN
    PERFORM public.search_platform_accounts('test',20);
    RAISE EXCEPTION 'Finance Admin unexpectedly gained account-management search';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM = 'Finance Admin unexpectedly gained account-management search' THEN RAISE; END IF;
  END;
END;
$test$;
RESET ROLE;

-- Suspending a scoped administrator must remove its scope privileges as well
-- as gate core records; restoring it reactivates the assigned scope.
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
SET LOCAL ROLE authenticated;
SELECT public.admin_set_platform_account_access(
  '00000000-0000-0000-0000-000000000003',
  'suspended',
  'Temporary Finance Admin suspension during security review.',
  NULL
);
RESET ROLE;

SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',true);
SET LOCAL ROLE authenticated;
DO $test$
DECLARE v_permissions jsonb; v_subscriptions integer; v_status jsonb;
BEGIN
  v_permissions:=public.get_my_platform_admin_permissions();
  v_status:=public.get_my_platform_account_access();
  SELECT count(*) INTO v_subscriptions FROM public.subscriptions;
  IF jsonb_array_length(v_permissions->'permissions')<>0 THEN
    RAISE EXCEPTION 'Restricted administrator must lose scoped admin permissions';
  END IF;
  IF v_status->>'status'<>'suspended' THEN RAISE EXCEPTION 'Suspended administrator must see its own access status'; END IF;
  IF v_subscriptions<>0 THEN RAISE EXCEPTION 'Suspended administrator must lose billing data access'; END IF;
END;
$test$;
RESET ROLE;

SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
SET LOCAL ROLE authenticated;
SELECT public.admin_set_platform_account_access(
  '00000000-0000-0000-0000-000000000003',
  'active',
  'Finance Admin security review completed; restore assigned role permissions.',
  NULL
);
RESET ROLE;

-- Operations Admin gets account controls, search and platform configuration,
-- but not unrestricted verification review or role assignment.
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000004',true);
SET LOCAL ROLE authenticated;
DO $test$
DECLARE v_found integer; v_support integer;
BEGIN
  SELECT count(*) INTO v_found FROM public.search_platform_accounts('Test Athlete',20);
  IF v_found <> 1 THEN RAISE EXCEPTION 'Operations Admin account search should return the matched account only'; END IF;
  SELECT count(*) INTO v_support FROM public.support_tickets;
  IF v_support <> 0 THEN RAISE EXCEPTION 'Operations Admin unexpectedly received Support ticket access'; END IF;
  IF private.platform_admin_has_permission('verification.review') THEN
    RAISE EXCEPTION 'Operations Admin unexpectedly received verification permissions';
  END IF;
END;
$test$;
DO $test$
DECLARE v_rows integer; v_flag_events integer; v_announcement_events integer;
BEGIN
  UPDATE public.feature_flags SET enabled=true,updated_at=now()
  WHERE flag_key='coach_tools';
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  IF v_rows <> 1 THEN RAISE EXCEPTION 'Operations Admin should toggle existing feature flags'; END IF;

  INSERT INTO public.announcements(title,body,audience,published_at,created_by)
  VALUES ('Platform test notice','Test announcement for the athlete audience.','athletes',now(),
          '00000000-0000-0000-0000-000000000004');

  SELECT count(*) INTO v_flag_events FROM public.get_platform_admin_audit(100)
  WHERE action='platform.feature_flag.updated';
  SELECT count(*) INTO v_announcement_events FROM public.get_platform_admin_audit(100)
  WHERE action='platform.announcement.published';
  IF v_flag_events < 1 THEN RAISE EXCEPTION 'Feature flag mutation must be audited'; END IF;
  IF v_announcement_events < 1 THEN RAISE EXCEPTION 'Announcement publication must be audited'; END IF;

  DELETE FROM public.announcements
  WHERE title='Platform test notice';
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  IF v_rows <> 0 THEN RAISE EXCEPTION 'Operations Admin must not delete announcements'; END IF;
END;
$test$;
DO $test$
BEGIN
  BEGIN
    PERFORM public.admin_set_platform_account_access(
      '00000000-0000-0000-0000-000000000006',
      'suspended',
      'Invalid past-expiry test must be rejected.',
      now() - interval '1 day'
    );
    RAISE EXCEPTION 'Past account restriction expiry was accepted';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM = 'Past account restriction expiry was accepted' THEN RAISE; END IF;
  END;
END;
$test$;
SELECT public.admin_set_platform_account_access(
  '00000000-0000-0000-0000-000000000006',
  'restricted',
  'Temporary access restriction while the reported account activity is reviewed.',
  now() + interval '1 day'
);
DO $test$
DECLARE v_audit integer;
BEGIN
  SELECT count(*) INTO v_audit FROM public.get_platform_admin_audit(100)
  WHERE action='account.access.restricted';
  IF v_audit < 1 THEN RAISE EXCEPTION 'Account restriction must be audited'; END IF;
END;
$test$;
RESET ROLE;

-- Restricted Athlete retains profile and support access but loses core training
-- data. Restoring the account re-opens the normal owner RLS path.
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000006',true);
SET LOCAL ROLE authenticated;
DO $test$
DECLARE v_profiles integer; v_training integer; v_support integer; v_storage integer; v_access jsonb;
BEGIN
  v_access := public.get_my_platform_account_access();
  IF v_access->>'status' <> 'restricted' THEN RAISE EXCEPTION 'Athlete restriction status is not visible to the account owner'; END IF;
  SELECT count(*) INTO v_profiles FROM public.profiles;
  SELECT count(*) INTO v_training FROM public.training_sessions;
  SELECT count(*) INTO v_support FROM public.support_tickets;
  SELECT count(*) INTO v_storage FROM storage.objects;
  IF v_profiles <> 1 THEN RAISE EXCEPTION 'Restricted Athlete must retain access to own profile'; END IF;
  IF v_training <> 0 THEN RAISE EXCEPTION 'Restricted Athlete must not access core training data'; END IF;
  IF v_support <> 1 THEN RAISE EXCEPTION 'Restricted Athlete must retain own support-ticket access'; END IF;
  IF v_storage <> 0 THEN RAISE EXCEPTION 'Restricted Athlete must not access private stored documents'; END IF;
END;
$test$;
RESET ROLE;

SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000004',true);
SET LOCAL ROLE authenticated;
SELECT public.admin_set_platform_account_access(
  '00000000-0000-0000-0000-000000000006',
  'active',
  'Account review completed; restore normal application access.',
  NULL
);
RESET ROLE;

SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000006',true);
SET LOCAL ROLE authenticated;
DO $test$
DECLARE v_training integer; v_storage integer;
BEGIN
  SELECT count(*) INTO v_training FROM public.training_sessions;
  SELECT count(*) INTO v_storage FROM storage.objects;
  IF v_training <> 1 THEN RAISE EXCEPTION 'Restored Athlete should regain own training data'; END IF;
  IF v_storage <> 2 THEN RAISE EXCEPTION 'Restored Athlete should regain access to both owned private proof files'; END IF;
END;
$test$;
RESET ROLE;

-- Existing Support Admin is seeded into the Support scope by the migration.
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000005',true);
SET LOCAL ROLE authenticated;
DO $test$
DECLARE v_tickets integer; v_subscriptions integer; v_permissions jsonb; v_overview jsonb; v_rows integer;
BEGIN
  v_permissions := public.get_my_platform_admin_permissions();
  v_overview := public.get_platform_admin_overview();
  IF v_overview->'open_support_tickets' = 'null'::jsonb
     OR v_overview->'active_subscriptions' <> 'null'::jsonb THEN
    RAISE EXCEPTION 'Support Admin overview leaked metrics outside its permission scope';
  END IF;
  IF NOT (v_permissions->'permissions' ? 'support.manage') THEN
    RAISE EXCEPTION 'Existing Support Admin was not seeded into Support scope';
  END IF;
  SELECT count(*) INTO v_tickets FROM public.support_tickets;
  SELECT count(*) INTO v_subscriptions FROM public.subscriptions;
  IF v_tickets < 1 THEN RAISE EXCEPTION 'Support Admin should see support tickets'; END IF;
  IF v_subscriptions <> 0 THEN RAISE EXCEPTION 'Support Admin must not see billing data'; END IF;
  BEGIN
    INSERT INTO public.support_tickets(user_id,subject)
    VALUES ('00000000-0000-0000-0000-000000000006','Admin-created ticket must be blocked');
    RAISE EXCEPTION 'Support Admin unexpectedly inserted a customer ticket';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
  BEGIN
    INSERT INTO public.feedback_items(user_id,title)
    VALUES ('00000000-0000-0000-0000-000000000006','Admin-created feedback must be blocked');
    RAISE EXCEPTION 'Support Admin unexpectedly inserted feedback';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
  UPDATE public.support_tickets SET status='pending',priority='high',assigned_to=(SELECT auth.uid())
  WHERE user_id='00000000-0000-0000-0000-000000000006';
  UPDATE public.feedback_items SET status='reviewing',priority='high'
  WHERE user_id='00000000-0000-0000-0000-000000000006';
  IF NOT EXISTS (SELECT 1 FROM public.get_platform_admin_audit(100) WHERE action='support.ticket.updated') THEN
    RAISE EXCEPTION 'Support ticket changes must be audited';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.get_platform_admin_audit(100) WHERE action='support.feedback.updated') THEN
    RAISE EXCEPTION 'Feedback moderation must be audited';
  END IF;
  BEGIN
    UPDATE public.support_tickets SET body='support agent cannot rewrite customer content'
    WHERE user_id='00000000-0000-0000-0000-000000000006';
    RAISE EXCEPTION 'Support Admin unexpectedly edited ticket content';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
  BEGIN
    UPDATE public.support_tickets
    SET assigned_to='00000000-0000-0000-0000-000000000006'
    WHERE user_id='00000000-0000-0000-0000-000000000006';
    RAISE EXCEPTION 'Support Admin unexpectedly assigned a ticket to another account';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM='Support Admin unexpectedly assigned a ticket to another account' THEN RAISE; END IF;
  END;
END;
$test$;

-- Scoped table policies also cover legacy admin paths outside the first table map.
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',true);
SET LOCAL ROLE authenticated;
DO $test$
DECLARE v_finance integer; v_updated integer; v_transactions integer; v_deleted integer;
BEGIN
  IF NOT private.platform_admin_resource_allowed('finance_accounts','select')
     OR private.platform_admin_resource_allowed('finance_accounts','update') THEN
    RAISE EXCEPTION 'Finance scope must read, but not mutate, finance accounts';
  END IF;
  SELECT count(*) INTO v_finance FROM public.finance_accounts;
  IF v_finance <> 1 THEN RAISE EXCEPTION 'Finance scope should read finance accounts'; END IF;
  UPDATE public.finance_accounts SET name='unauthorized finance mutation';
  GET DIAGNOSTICS v_updated = ROW_COUNT;
  IF v_updated <> 0 THEN RAISE EXCEPTION 'Finance scope unexpectedly changed a finance account'; END IF;
  IF public.can_manage_finance_account((SELECT id FROM public.finance_accounts LIMIT 1)) THEN
    RAISE EXCEPTION 'Finance scope unexpectedly received write-capable account management';
  END IF;
  IF public.is_age_approved('00000000-0000-0000-0000-000000000006') THEN
    RAISE EXCEPTION 'Finance scope unexpectedly read another user age-approval state';
  END IF;
  IF public.can_view_athlete('00000000-0000-0000-0000-000000000006') THEN
    RAISE EXCEPTION 'Finance scope unexpectedly used the athlete access helper';
  END IF;
  SELECT count(*) INTO v_transactions FROM public.finance_transactions;
  IF v_transactions <> 1 THEN RAISE EXCEPTION 'Finance scope should read finance transactions'; END IF;
  UPDATE public.finance_transactions SET amount=999;
  GET DIAGNOSTICS v_updated = ROW_COUNT;
  IF v_updated <> 0 THEN RAISE EXCEPTION 'Finance scope unexpectedly mutated finance transactions'; END IF;
  DELETE FROM public.finance_transactions;
  GET DIAGNOSTICS v_deleted = ROW_COUNT;
  IF v_deleted <> 0 THEN RAISE EXCEPTION 'Finance scope unexpectedly deleted finance transactions'; END IF;
  BEGIN
    INSERT INTO public.finance_transactions(account_id,user_id,type,amount,category,transaction_date)
    SELECT id,'00000000-0000-0000-0000-000000000006','expense',200,'unauthorized',current_date
    FROM public.finance_accounts LIMIT 1;
    RAISE EXCEPTION 'Finance scope unexpectedly inserted a finance transaction';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
END;
$test$;
RESET ROLE;

-- Verification scope can inspect record-verification rows only through its review path.
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
SET LOCAL ROLE authenticated;
DO $test$
BEGIN
  IF NOT private.platform_admin_resource_allowed('athlete_record_verifications','select')
     OR private.platform_admin_resource_allowed('athlete_record_verifications','update') THEN
    RAISE EXCEPTION 'Verification scope must read records but use RPC-only review mutations';
  END IF;
  PERFORM public.admin_award_badge('00000000-0000-0000-0000-000000000006','verified', '{}'::jsonb);
  PERFORM public.admin_revoke_badge('00000000-0000-0000-0000-000000000006');
  PERFORM public.admin_upsert_badge_definition('verified','Verified','Verification badge');
  PERFORM public.evaluate_athlete_badges('00000000-0000-0000-0000-000000000006');
  PERFORM public.review_record_verification('00000000-0000-0000-0000-000000000006','approved',NULL);
  PERFORM public.review_weight_verification('00000000-0000-0000-0000-000000000006','approved');
END;
$test$;
RESET ROLE;

-- Operations scope keeps its own athlete challenge but cannot use uncovered
-- finance, support, verification, or full-admin paths.
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000004',true);
SET LOCAL ROLE authenticated;
DO $test$
DECLARE v_challenges integer; v_finance integer; v_finance_transactions integer; v_messages integer; v_deleted integer;
BEGIN
  SELECT count(*) INTO v_challenges FROM public.athlete_challenges;
  SELECT count(*) INTO v_finance FROM public.finance_accounts;
  SELECT count(*) INTO v_finance_transactions FROM public.finance_transactions;
  SELECT count(*) INTO v_messages FROM public.support_ticket_messages;
  IF v_challenges <> 1 THEN RAISE EXCEPTION 'Scoped Operations Admin should retain only its own challenge row'; END IF;
  IF v_finance <> 0 OR v_finance_transactions <> 0 OR v_messages <> 0 THEN RAISE EXCEPTION 'Operations scope crossed a finance or support row boundary'; END IF;
  DELETE FROM public.athlete_challenges WHERE user_id='00000000-0000-0000-0000-000000000006';
  GET DIAGNOSTICS v_deleted = ROW_COUNT;
  IF v_deleted <> 0 THEN RAISE EXCEPTION 'Operations Admin deleted another athlete challenge'; END IF;
  DELETE FROM public.athlete_challenges WHERE user_id=(SELECT auth.uid());
  GET DIAGNOSTICS v_deleted = ROW_COUNT;
  IF v_deleted <> 1 THEN RAISE EXCEPTION 'Operations Admin could not delete its own challenge'; END IF;
  IF private.platform_admin_resource_allowed('support_ticket_messages','select')
     OR private.platform_admin_resource_allowed('finance_accounts','select')
     OR private.platform_admin_resource_allowed('athlete_record_verifications','select') THEN
    RAISE EXCEPTION 'Operations scope unexpectedly received another role permission';
  END IF;

  BEGIN
    PERFORM public.admin_award_badge('00000000-0000-0000-0000-000000000006','verified', '{}'::jsonb);
    RAISE EXCEPTION 'Operations Admin unexpectedly used the Athlete verification RPC';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM='Operations Admin unexpectedly used the Athlete verification RPC' THEN RAISE; END IF;
  END;
  BEGIN
    PERFORM public.admin_set_user_plan('00000000-0000-0000-0000-000000000006','pro');
    RAISE EXCEPTION 'Operations Admin unexpectedly changed a user plan';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM='Operations Admin unexpectedly changed a user plan' THEN RAISE; END IF;
  END;
  BEGIN
    PERFORM public.get_reward_admin_overview();
    RAISE EXCEPTION 'Operations Admin unexpectedly read the reward ledger';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM='Operations Admin unexpectedly read the reward ledger' THEN RAISE; END IF;
  END;
  BEGIN
    PERFORM public.pause_rewarded_ads('Operations scope must not control rewarded ads.');
    RAISE EXCEPTION 'Operations Admin unexpectedly changed rewarded-ad controls';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM='Operations Admin unexpectedly changed rewarded-ad controls' THEN RAISE; END IF;
  END;
  BEGIN
    PERFORM public.close_support_ticket('00000000-0000-0000-0000-000000000000',NULL);
    RAISE EXCEPTION 'Operations Admin unexpectedly closed a support ticket';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM='Operations Admin unexpectedly closed a support ticket' THEN RAISE; END IF;
  END;
  BEGIN
    PERFORM public.review_record_verification('00000000-0000-0000-0000-000000000006','approved',NULL);
    RAISE EXCEPTION 'Operations Admin unexpectedly reviewed an Athlete record';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM='Operations Admin unexpectedly reviewed an Athlete record' THEN RAISE; END IF;
  END;
  PERFORM public.publish_announcement('Operations scope test','A scoped announcement is permitted.');
  PERFORM public.find_user_by_account_code('not-a-real-code');
END;
$test$;
RESET ROLE;

-- Support scope can read and reply to support messages, but cannot control ads.
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000005',true);
SET LOCAL ROLE authenticated;
DO $test$
DECLARE v_messages integer;
BEGIN
  IF NOT private.platform_admin_resource_allowed('support_ticket_messages','select')
     OR NOT private.platform_admin_resource_allowed('support_ticket_messages','insert') THEN
    RAISE EXCEPTION 'Support scope is missing support-message read/reply permissions';
  END IF;
  SELECT count(*) INTO v_messages FROM public.support_ticket_messages;
  IF v_messages <> 1 THEN RAISE EXCEPTION 'Support scope should see the linked ticket conversation'; END IF;
  PERFORM public.close_support_ticket('00000000-0000-0000-0000-000000000000','Reviewed by support.');
  BEGIN
    PERFORM public.pause_rewarded_ads('Support scope must not control rewarded ads.');
    RAISE EXCEPTION 'Support Admin unexpectedly changed rewarded-ad controls';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM='Support Admin unexpectedly changed rewarded-ad controls' THEN RAISE; END IF;
  END;
END;
$test$;
RESET ROLE;

-- Full platform administrators retain these legacy capabilities.
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
SET LOCAL ROLE authenticated;
DO $test$
BEGIN
  PERFORM public.admin_set_user_plan('00000000-0000-0000-0000-000000000006','pro');
  PERFORM public.get_reward_admin_overview();
  PERFORM public.pause_rewarded_ads('Full administrator test control.');
END;
$test$;
RESET ROLE;

ROLLBACK;
