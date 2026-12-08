-- ============================================================================
-- T-Connect Equipment Management System (TCEMS)
-- Phase 5 Security, Settings, Notification Ledger & Regression SQL Verification
-- ============================================================================
-- Non-destructive verification suite wrapped in BEGIN; ... ROLLBACK;
-- PREREQUISITE: Execute migrations 001 through 011 in Supabase SQL Editor.
--
-- Verifies:
--   1. Singleton system_settings initialization, default Africa/Maseru timezone,
--      anon branding access, and missing-sub / deactivated employee auth guards
--   2. Non-Administrator blocked by authorization (NOT missing auth) from
--      reading/updating admin settings or running cleanup
--   3. Direct INSERT/UPDATE/DELETE on system_settings and notification_deliveries
--      blocked under authenticated (RLS / GRANT / trigger) AND trigger enforced
--      under privileged role; protected rows verified unchanged
--   4. Unsafe logo (SVG / javascript:) and website URL rejection
--   5. Settings validation (timezone, date_format, bounds, notification prefs)
--   6. Valid Admin settings update + audit_logs creation & immutability (no swallowed errors)
--   7. Employee creation (with auth.users FK) & self-escalation guards under authenticated
--   8. Notification delivery ledger schema/constraints, notifications guard & RLS isolation
--   9. Guarded test-data cleanup verified against individual fixture IDs
--  10. Private helper isolation, Phase 1–4 regression (including valid discrepancy
--      write-off policy guard), and NULL-safe Phase 4 dashboard & audit search assertions
-- ============================================================================

BEGIN;

DO $$
DECLARE
  v_dept_id uuid;
  v_inactive_dept_id uuid;
  v_new_dept_id uuid;

  v_admin_id uuid := gen_random_uuid();
  v_req_id uuid := gen_random_uuid();
  v_stock_id uuid := gen_random_uuid();
  v_fin_id uuid := gen_random_uuid();
  v_md_id uuid := gen_random_uuid();
  v_sec_id uuid := gen_random_uuid();
  v_real_staff_id uuid := gen_random_uuid();
  v_deact_id uuid := gen_random_uuid();
  v_bad_emp_id uuid := gen_random_uuid();
  v_rogue_emp_id uuid := gen_random_uuid();

  v_guard_del_id uuid;
  v_del_live_id uuid;
  v_del_test_id uuid;
  v_del_notif_test_id uuid;

  v_notif_read_test_id uuid;
  v_notif_unread_test_id uuid;
  v_notif_live_read_id uuid;

  v_settings_audit_id uuid;
  v_settings_audit_summary text;
  v_settings_company_before text;
  v_delivery_status_before text;
  v_delivery_summary_before text;

  v_cat_id uuid;
  v_type_id uuid;
  v_item public.equipment_items;
  v_testimony_req public.equipment_requests;
  v_req_line_id uuid;
  v_alloc_id uuid;
  v_md_res jsonb;
  v_gp_id uuid;
  v_ret public.equipment_returns;
  v_ret_item_id uuid;
  v_disc_id uuid;
  v_disc_resolved public.return_discrepancies;

  v_branding jsonb;
  v_settings jsonb;
  v_updated jsonb;
  v_preview jsonb;
  v_cleanup_res jsonb;
  v_dash jsonb;
  v_audit_search jsonb;

  v_count integer;
  v_rows integer;
  v_pre_audit_count integer;
  v_status_text text;
  v_check_text text;
  v_check_ts timestamptz;
  v_cat_label text;
BEGIN
  -- --------------------------------------------------------------------------
  -- 0. Reset session context & seed isolated transactional fixtures
  -- --------------------------------------------------------------------------
  EXECUTE 'RESET ROLE';
  PERFORM set_config('request.jwt.claims', '{}', true);
  PERFORM set_config('request.jwt.claim.sub', '', true);
  PERFORM set_config('request.jwt.claim.role', '', true);

  -- Verify Phase 5 audit enum values are committed
  PERFORM 'SYSTEM_SETTINGS_UPDATED'::public.audit_action_type;
  PERFORM 'NOTIFICATION_TEST_SENT'::public.audit_action_type;
  PERFORM 'NOTIFICATION_DELIVERY_RETRIED'::public.audit_action_type;
  PERFORM 'AUTHORIZED_TEST_DATA_CLEANUP'::public.audit_action_type;

  SELECT id INTO v_dept_id FROM public.departments WHERE is_active = true LIMIT 1;
  IF v_dept_id IS NULL THEN
    INSERT INTO public.departments (code, name, description, cost_center, can_request_equipment, is_active)
    VALUES ('P5-OPS', 'Operations (Phase 5 Fixture)', 'Isolated active dept', 'CC-P5-OPS', true, true)
    RETURNING id INTO v_dept_id;
  END IF;

  INSERT INTO public.departments (code, name, description, cost_center, can_request_equipment, is_active)
  VALUES ('P5-INACT', 'Inactive Fixture Dept', 'Inactive department guard fixture', 'CC-P5-INACT', true, false)
  RETURNING id INTO v_inactive_dept_id;

  -- Include v_bad_emp_id & v_rogue_emp_id in auth.users so FK constraints cannot mask guard errors
  INSERT INTO auth.users (id, instance_id, aud, role, email, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
  VALUES
    (v_admin_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'p5-admin@tcems-test.local', '{}'::jsonb, '{}'::jsonb, now(), now()),
    (v_req_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'p5-req@tcems-test.local', '{}'::jsonb, '{}'::jsonb, now(), now()),
    (v_stock_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'p5-stk@tcems-test.local', '{}'::jsonb, '{}'::jsonb, now(), now()),
    (v_fin_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'p5-fin@tcems-test.local', '{}'::jsonb, '{}'::jsonb, now(), now()),
    (v_md_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'p5-md@tcems-test.local', '{}'::jsonb, '{}'::jsonb, now(), now()),
    (v_sec_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'p5-sec@tcems-test.local', '{}'::jsonb, '{}'::jsonb, now(), now()),
    (v_real_staff_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'real.engineer@tconnect.co.ls', '{}'::jsonb, '{}'::jsonb, now(), now()),
    (v_deact_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'p5-off@tcems-test.local', '{}'::jsonb, '{}'::jsonb, now(), now()),
    (v_bad_emp_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'bad@tcems-test.local', '{}'::jsonb, '{}'::jsonb, now(), now()),
    (v_rogue_emp_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'rogue@tcems-test.local', '{}'::jsonb, '{}'::jsonb, now(), now());

  INSERT INTO public.employees (id, employee_code, email, full_name, job_title, role, department_id, status)
  VALUES
    (v_admin_id, 'P5-ADM-001', 'p5-admin@tcems-test.local', 'Phase5 Test Admin', 'Systems Admin', 'Administrator', v_dept_id, 'active'),
    (v_req_id, 'P5-REQ-001', 'p5-req@tcems-test.local', 'Phase5 Test Requester', 'Field Staff', 'Requester', v_dept_id, 'active'),
    (v_stock_id, 'P5-STK-001', 'p5-stk@tcems-test.local', 'Phase5 Test Stock', 'Warehouse Controller', 'Stock Controller', v_dept_id, 'active'),
    (v_fin_id, 'P5-FIN-001', 'p5-fin@tcems-test.local', 'Phase5 Test Finance', 'Finance Manager', 'Finance Manager', v_dept_id, 'active'),
    (v_md_id, 'P5-MD-001', 'p5-md@tcems-test.local', 'Phase5 Test MD', 'Managing Director', 'Managing Director', v_dept_id, 'active'),
    (v_sec_id, 'P5-SEC-001', 'p5-sec@tcems-test.local', 'Phase5 Test Security', 'Gate Security Officer', 'Security Officer', v_dept_id, 'active'),
    -- Genuine employee fixture starting with P1- (must NEVER be deactivated by test cleanup!)
    (v_real_staff_id, 'P1-001', 'real.engineer@tconnect.co.ls', 'Real T-Connect Engineer', 'Senior Network Engineer', 'Technician', v_dept_id, 'active'),
    (v_deact_id, 'P5-OFF-001', 'p5-off@tcems-test.local', 'Phase5 Deactivated Staff', 'Former Staff', 'Stock Controller', v_dept_id, 'deactivated');

  -- Seed a persistent notification_deliveries fixture row for Section 3 UPDATE/DELETE protection tests
  INSERT INTO public.notification_deliveries (
    dedupe_key, event_type, channel, record_ref, request_ref, title, subject, summary, recipient_summary, status, attempts
  ) VALUES (
    'test:p5:sec:guard', 'RETURN_OVERDUE', 'email', 'TC-REQ-SEC-0', 'TC-REQ-SEC-0', 'Guard Test', 'Guard Test', 'Guard fixture', 'ops@t-connect.co.ls', 'pending', 0
  )
  RETURNING id, status, summary INTO v_guard_del_id, v_delivery_status_before, v_delivery_summary_before;

  SELECT company_name INTO v_settings_company_before FROM public.system_settings WHERE id = 1;
  SELECT COUNT(*)::integer INTO v_pre_audit_count FROM public.audit_logs;

  -- --------------------------------------------------------------------------
  -- 1. Singleton branding access & Authentication / Deactivated Guards
  -- --------------------------------------------------------------------------
  EXECUTE 'SET LOCAL ROLE anon';
  v_branding := public.get_system_branding_phase5();
  IF v_branding IS NULL OR (v_branding->>'system_timezone') IS DISTINCT FROM 'Africa/Maseru' THEN
    RAISE EXCEPTION 'TEST 1A FAILED: Expected default system_timezone = Africa/Maseru, got %', v_branding;
  END IF;

  -- Unauthenticated (anon) cannot call admin settings RPC
  BEGIN
    PERFORM public.get_system_settings_phase5();
    RAISE EXCEPTION 'TEST 1B FAILED: Anon user accessed get_system_settings_phase5.';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;

  -- Unauthenticated session context (authenticated role but empty sub) blocked by assert_authenticated_employee_context
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claims', '{"role":"authenticated"}', true);
  PERFORM set_config('request.jwt.claim.sub', '', true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

  BEGIN
    PERFORM public.get_system_settings_phase5();
    RAISE EXCEPTION 'TEST 1C FAILED: Missing sub claim bypassed authentication guard.';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT ILIKE '%Authentication required%' THEN
      RAISE EXCEPTION 'TEST 1C FAILED: Expected Authentication required error, got [%] %', SQLSTATE, SQLERRM;
    END IF;
  END;

  -- Deactivated employee blocked by assert_authenticated_employee_context and sees 0 system_settings rows
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_deact_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_deact_id::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

  SELECT COUNT(*)::integer INTO v_count FROM public.system_settings;
  IF v_count IS DISTINCT FROM 0 THEN
    RAISE EXCEPTION 'TEST 1D FAILED: Deactivated employee read % system_settings rows.', v_count;
  END IF;

  BEGIN
    PERFORM public.get_system_settings_phase5();
    RAISE EXCEPTION 'TEST 1E FAILED: Deactivated employee accessed get_system_settings_phase5.';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT ILIKE '%active T-Connect employee profile required%' THEN
      RAISE EXCEPTION 'TEST 1E FAILED: Expected active profile error, got [%] %', SQLSTATE, SQLERRM;
    END IF;
  END;

  -- --------------------------------------------------------------------------
  -- 2. Non-Administrator Authorization Blocks (Authentic Role + Full JWT)
  -- --------------------------------------------------------------------------
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_req_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_req_id::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

  SELECT COUNT(*)::integer INTO v_count FROM public.system_settings;
  IF v_count IS DISTINCT FROM 1 THEN
    RAISE EXCEPTION 'TEST 2A FAILED: Expected active employee to read 1 system_settings row, got %.', v_count;
  END IF;

  BEGIN
    PERFORM public.get_system_settings_phase5();
    RAISE EXCEPTION 'TEST 2B FAILED: Non-admin read get_system_settings_phase5.';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT ILIKE '%restricted to Administrators%' THEN
      RAISE EXCEPTION 'TEST 2B FAILED: Expected authorization error, got [%] %', SQLSTATE, SQLERRM;
    END IF;
  END;

  BEGIN
    PERFORM public.update_system_settings_phase5('{"company_name":"Hijacked Corp"}'::jsonb);
    RAISE EXCEPTION 'TEST 2C FAILED: Non-admin updated settings.';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT ILIKE '%only Administrators%' THEN
      RAISE EXCEPTION 'TEST 2C FAILED: Expected authorization error, got [%] %', SQLSTATE, SQLERRM;
    END IF;
  END;

  BEGIN
    PERFORM public.admin_preview_test_data_cleanup_phase5();
    RAISE EXCEPTION 'TEST 2D FAILED: Non-admin previewed cleanup.';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT ILIKE '%restricted to Administrators%' THEN
      RAISE EXCEPTION 'TEST 2D FAILED: Expected authorization error, got [%] %', SQLSTATE, SQLERRM;
    END IF;
  END;

  BEGIN
    PERFORM public.admin_execute_test_data_cleanup_phase5('DELETE_TEST_DATA_CONFIRMED');
    RAISE EXCEPTION 'TEST 2E FAILED: Non-admin executed cleanup.';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT ILIKE '%only Administrators%' THEN
      RAISE EXCEPTION 'TEST 2E FAILED: Expected authorization error, got [%] %', SQLSTATE, SQLERRM;
    END IF;
  END;

  -- --------------------------------------------------------------------------
  -- 3. Direct INSERT / UPDATE / DELETE Blocked Under Authenticated & Trigger
  -- --------------------------------------------------------------------------
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_admin_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_admin_id::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

  -- 3A. Authenticated Admin blocked from direct INSERT to system_settings (42501 grant/RLS OR P0001 write-guard)
  BEGIN
    INSERT INTO public.system_settings (id, company_name) VALUES (2, 'Rogue Row');
    RAISE EXCEPTION 'TEST 3A FAILED: Direct INSERT to system_settings succeeded under authenticated role.';
  EXCEPTION WHEN OTHERS THEN
    IF SQLSTATE = '42501' THEN
      NULL;
    ELSIF SQLSTATE = 'P0001' AND SQLERRM ILIKE '%Direct writes to system_settings are prohibited%' THEN
      NULL;
    ELSE
      RAISE EXCEPTION 'TEST 3A FAILED: Unexpected error on direct INSERT to system_settings: [%] %', SQLSTATE, SQLERRM;
    END IF;
  END;

  SELECT COUNT(*)::integer INTO v_count FROM public.system_settings;
  IF v_count IS DISTINCT FROM 1 THEN
    RAISE EXCEPTION 'TEST 3A FAILED: system_settings row count altered to %.', v_count;
  END IF;

  -- 3B. Authenticated Admin blocked from direct UPDATE to system_settings (0 rows by RLS OR 42501 OR write-guard)
  v_rows := -1;
  BEGIN
    UPDATE public.system_settings SET company_name = 'Bypass Test' WHERE id = 1;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
    IF v_rows IS DISTINCT FROM 0 THEN
      RAISE EXCEPTION 'TEST 3B FAILED: Direct UPDATE modified % row(s) on system_settings under authenticated.', v_rows;
    END IF;
  EXCEPTION WHEN OTHERS THEN
    IF SQLSTATE = '42501' THEN
      NULL;
    ELSIF SQLSTATE = 'P0001' AND SQLERRM ILIKE '%Direct writes to system_settings are prohibited%' THEN
      NULL;
    ELSE
      RAISE EXCEPTION 'TEST 3B FAILED: Unexpected error on direct UPDATE to system_settings: [%] %', SQLSTATE, SQLERRM;
    END IF;
  END;

  SELECT company_name INTO v_check_text FROM public.system_settings WHERE id = 1;
  IF v_check_text IS DISTINCT FROM v_settings_company_before THEN
    RAISE EXCEPTION 'TEST 3B FAILED: system_settings.company_name mutated to %!', v_check_text;
  END IF;

  -- 3C. Authenticated Admin blocked from direct DELETE of singleton row id = 1
  v_rows := -1;
  BEGIN
    DELETE FROM public.system_settings WHERE id = 1;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
    IF v_rows IS DISTINCT FROM 0 THEN
      RAISE EXCEPTION 'TEST 3C FAILED: Direct DELETE affected % row(s) on system_settings under authenticated.', v_rows;
    END IF;
  EXCEPTION WHEN OTHERS THEN
    IF SQLSTATE = '42501' THEN
      NULL;
    ELSIF SQLSTATE = 'P0001' AND SQLERRM ILIKE '%Direct writes to system_settings are prohibited%' THEN
      NULL;
    ELSE
      RAISE EXCEPTION 'TEST 3C FAILED: Unexpected error on direct DELETE of system_settings: [%] %', SQLSTATE, SQLERRM;
    END IF;
  END;

  SELECT COUNT(*)::integer INTO v_count FROM public.system_settings WHERE id = 1;
  IF v_count IS DISTINCT FROM 1 THEN
    RAISE EXCEPTION 'TEST 3C FAILED: Singleton system_settings record missing after DELETE attempt.';
  END IF;

  -- 3D. Authenticated Admin blocked from direct INSERT to notification_deliveries (42501 grant/RLS)
  BEGIN
    INSERT INTO public.notification_deliveries (dedupe_key, event_type, channel, recipient_summary, status)
    VALUES ('rogue:1', 'RETURN_OVERDUE', 'email', 'x@t.co', 'pending');
    RAISE EXCEPTION 'TEST 3D FAILED: Direct INSERT to notification_deliveries succeeded under authenticated role.';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;

  -- 3E. Authenticated Admin blocked from direct UPDATE of existing fixture notification_deliveries row
  v_rows := -1;
  BEGIN
    UPDATE public.notification_deliveries
    SET status = 'delivered', summary = 'Tampered'
    WHERE id = v_guard_del_id;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
    IF v_rows IS DISTINCT FROM 0 THEN
      RAISE EXCEPTION 'TEST 3E FAILED: Direct UPDATE modified % row(s) in notification_deliveries.', v_rows;
    END IF;
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;

  -- 3F. Authenticated Admin blocked from direct DELETE of existing fixture notification_deliveries row
  v_rows := -1;
  BEGIN
    DELETE FROM public.notification_deliveries WHERE id = v_guard_del_id;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
    IF v_rows IS DISTINCT FROM 0 THEN
      RAISE EXCEPTION 'TEST 3F FAILED: Direct DELETE removed % row(s) from notification_deliveries.', v_rows;
    END IF;
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;

  -- 3G/3H/3I. Under privileged RESET ROLE without RPC context, write-guard trigger MUST block INSERT/UPDATE/DELETE
  EXECUTE 'RESET ROLE';
  PERFORM set_config('request.jwt.claims', '{}', true);
  PERFORM set_config('request.jwt.claim.sub', '', true);
  PERFORM set_config('request.jwt.claim.role', '', true);

  -- Confirm 3E/3F fixture remained completely intact
  SELECT status, summary INTO v_check_text, v_settings_audit_summary
  FROM public.notification_deliveries
  WHERE id = v_guard_del_id;
  IF v_check_text IS DISTINCT FROM v_delivery_status_before
     OR v_settings_audit_summary IS DISTINCT FROM v_delivery_summary_before THEN
    RAISE EXCEPTION 'TEST 3E/3F FAILED: Guarded delivery row was altered or deleted (status=%, summary=%).', v_check_text, v_settings_audit_summary;
  END IF;
  v_settings_audit_summary := NULL;

  BEGIN
    INSERT INTO public.system_settings (id, company_name) VALUES (2, 'Trigger Insert Bypass');
    RAISE EXCEPTION 'TEST 3G FAILED: Direct INSERT bypassed trg_guard_system_settings_write.';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT ILIKE '%Direct writes to system_settings are prohibited%' THEN
      RAISE EXCEPTION 'TEST 3G FAILED: Expected write-guard exception, got [%] %', SQLSTATE, SQLERRM;
    END IF;
  END;

  BEGIN
    UPDATE public.system_settings SET company_name = 'Trigger Bypass' WHERE id = 1;
    RAISE EXCEPTION 'TEST 3H FAILED: Direct UPDATE bypassed trg_guard_system_settings_write.';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT ILIKE '%Direct writes to system_settings are prohibited%' THEN
      RAISE EXCEPTION 'TEST 3H FAILED: Expected write-guard exception, got [%] %', SQLSTATE, SQLERRM;
    END IF;
  END;

  BEGIN
    DELETE FROM public.system_settings WHERE id = 1;
    RAISE EXCEPTION 'TEST 3I FAILED: Direct DELETE bypassed trg_guard_system_settings_write.';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT ILIKE '%Direct writes to system_settings are prohibited%' THEN
      RAISE EXCEPTION 'TEST 3I FAILED: Expected write-guard exception, got [%] %', SQLSTATE, SQLERRM;
    END IF;
  END;

  SELECT company_name INTO v_check_text FROM public.system_settings WHERE id = 1;
  IF v_check_text IS DISTINCT FROM v_settings_company_before THEN
    RAISE EXCEPTION 'TEST 3H/3I FAILED: Singleton system_settings altered after trigger tests!';
  END IF;

  -- --------------------------------------------------------------------------
  -- 4 & 5. Settings Validation (Logo XSS, Website XSS, Timezone, Date, Bounds, Prefs)
  -- --------------------------------------------------------------------------
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_admin_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_admin_id::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

  -- 4A. Reject SVG data URL
  BEGIN
    PERFORM public.update_system_settings_phase5('{"company_logo_url":"data:image/svg+xml;base64,PHN2Zz4="}'::jsonb);
    RAISE EXCEPTION 'TEST 4A FAILED: SVG data URL was accepted.';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT ILIKE '%Invalid company logo URL%' THEN
      RAISE EXCEPTION 'TEST 4A FAILED: Unexpected error: [%] %', SQLSTATE, SQLERRM;
    END IF;
  END;

  -- 4B. Reject javascript: logo URL
  BEGIN
    PERFORM public.update_system_settings_phase5('{"company_logo_url":"javascript:alert(1)"}'::jsonb);
    RAISE EXCEPTION 'TEST 4B FAILED: javascript: logo URL was accepted.';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT ILIKE '%Invalid company logo URL%' THEN
      RAISE EXCEPTION 'TEST 4B FAILED: Unexpected error: [%] %', SQLSTATE, SQLERRM;
    END IF;
  END;

  -- 4C. Reject javascript: website URL
  BEGIN
    PERFORM public.update_system_settings_phase5('{"company_website":"javascript:alert(1)"}'::jsonb);
    RAISE EXCEPTION 'TEST 4C FAILED: javascript: website URL was accepted.';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT ILIKE '%Invalid company website URL%' THEN
      RAISE EXCEPTION 'TEST 4C FAILED: Unexpected error: [%] %', SQLSTATE, SQLERRM;
    END IF;
  END;

  -- 5A. Reject invalid IANA timezone
  BEGIN
    PERFORM public.update_system_settings_phase5('{"system_timezone":"Mars/Olympus"}'::jsonb);
    RAISE EXCEPTION 'TEST 5A FAILED: Invalid timezone accepted.';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT ILIKE '%Invalid IANA system timezone%' THEN
      RAISE EXCEPTION 'TEST 5A FAILED: Unexpected error: [%] %', SQLSTATE, SQLERRM;
    END IF;
  END;

  -- 5B. Reject invalid date format
  BEGIN
    PERFORM public.update_system_settings_phase5('{"date_format":"DD.MM.YYYY"}'::jsonb);
    RAISE EXCEPTION 'TEST 5B FAILED: Invalid date_format accepted.';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT ILIKE '%Unsupported date format%' THEN
      RAISE EXCEPTION 'TEST 5B FAILED: Unexpected error: [%] %', SQLSTATE, SQLERRM;
    END IF;
  END;

  -- 5C. Reject out-of-range frequency/escalation bounds
  BEGIN
    PERFORM public.update_system_settings_phase5('{"overdue_reminder_frequency_hours":0}'::jsonb);
    RAISE EXCEPTION 'TEST 5C FAILED: Out-of-bounds frequency hours accepted.';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT ILIKE '%between 1 and 720%' THEN
      RAISE EXCEPTION 'TEST 5C FAILED: Unexpected error: [%] %', SQLSTATE, SQLERRM;
    END IF;
  END;

  BEGIN
    PERFORM public.update_system_settings_phase5('{"overdue_escalation_days":120}'::jsonb);
    RAISE EXCEPTION 'TEST 5D FAILED: Out-of-bounds escalation days accepted.';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT ILIKE '%between 1 and 90%' THEN
      RAISE EXCEPTION 'TEST 5D FAILED: Unexpected error: [%] %', SQLSTATE, SQLERRM;
    END IF;
  END;

  -- 5E-5G. Reject unknown notification event key and invalid channel/value types
  BEGIN
    PERFORM public.update_system_settings_phase5('{"notification_event_preferences":{"UNKNOWN_EVENT":{"in_app":true}}}'::jsonb);
    RAISE EXCEPTION 'TEST 5E FAILED: Unknown notification preference key accepted.';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT ILIKE '%Unsupported notification event preference key%' THEN
      RAISE EXCEPTION 'TEST 5E FAILED: Unexpected error: [%] %', SQLSTATE, SQLERRM;
    END IF;
  END;

  BEGIN
    PERFORM public.update_system_settings_phase5('{"notification_event_preferences":{"RETURN_OVERDUE":{"sms":true}}}'::jsonb);
    RAISE EXCEPTION 'TEST 5F FAILED: Unsupported channel key accepted.';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT ILIKE '%Unsupported notification channel key%' THEN
      RAISE EXCEPTION 'TEST 5F FAILED: Unexpected error: [%] %', SQLSTATE, SQLERRM;
    END IF;
  END;

  BEGIN
    PERFORM public.update_system_settings_phase5('{"notification_event_preferences":{"RETURN_OVERDUE":{"email":"yes"}}}'::jsonb);
    RAISE EXCEPTION 'TEST 5G FAILED: Non-boolean channel value accepted.';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT ILIKE '%must be boolean%' THEN
      RAISE EXCEPTION 'TEST 5G FAILED: Unexpected error: [%] %', SQLSTATE, SQLERRM;
    END IF;
  END;

  -- --------------------------------------------------------------------------
  -- 6. Valid Admin Settings Update + Audit Creation & Immutability
  -- --------------------------------------------------------------------------
  v_updated := public.update_system_settings_phase5(
    p_updates => jsonb_build_object(
      'company_name', 'T-Connect (Pty) Ltd — Verified',
      'company_short_name', 'T-Connect Ops',
      'company_website', 'https://t-connect.co.ls',
      'company_logo_url', 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
      'include_logo_in_documents', true,
      'system_timezone', 'Africa/Johannesburg',
      'date_format', 'DD/MM/YYYY',
      'overdue_reminder_frequency_hours', 12,
      'overdue_escalation_days', 5,
      'notification_event_preferences', jsonb_build_object(
        'RETURN_OVERDUE', jsonb_build_object('in_app', true, 'email', false, 'slack', true)
      )
    )
  );

  IF v_updated IS NULL
     OR (v_updated->>'company_name') IS DISTINCT FROM 'T-Connect (Pty) Ltd — Verified'
     OR (v_updated->>'company_short_name') IS DISTINCT FROM 'T-Connect Ops'
     OR (v_updated->>'company_website') IS DISTINCT FROM 'https://t-connect.co.ls'
     OR (v_updated->>'system_timezone') IS DISTINCT FROM 'Africa/Johannesburg'
     OR (v_updated->>'date_format') IS DISTINCT FROM 'DD/MM/YYYY'
     OR ((v_updated->>'overdue_reminder_frequency_hours')::integer) IS DISTINCT FROM 12
     OR ((v_updated->>'overdue_escalation_days')::integer) IS DISTINCT FROM 5
     OR ((v_updated->'notification_event_preferences'->'RETURN_OVERDUE'->>'email')::boolean) IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'TEST 6A FAILED: Updated settings mismatch: %', v_updated;
  END IF;

  v_settings := public.get_system_settings_phase5();
  IF (v_settings->>'updated_by_email') IS DISTINCT FROM 'p5-admin@tcems-test.local' THEN
    RAISE EXCEPTION 'TEST 6B FAILED: Expected updated_by_email = p5-admin@tcems-test.local, got %', v_settings->>'updated_by_email';
  END IF;

  -- Verify UI-supported 'MMM D, YYYY' date format succeeds and round-trips via branding & settings RPCs
  v_updated := public.update_system_settings_phase5(
    p_updates => jsonb_build_object('date_format', 'MMM D, YYYY')
  );
  v_branding := public.get_system_branding_phase5();
  IF (v_updated->>'date_format') IS DISTINCT FROM 'MMM D, YYYY'
     OR (v_branding->>'date_format') IS DISTINCT FROM 'MMM D, YYYY' THEN
    RAISE EXCEPTION 'TEST 6B FAILED: Expected date_format = MMM D, YYYY, got updated=%, branding=%', v_updated->>'date_format', v_branding->>'date_format';
  END IF;

  SELECT id, summary INTO v_settings_audit_id, v_settings_audit_summary
  FROM public.audit_logs
  WHERE action = 'SYSTEM_SETTINGS_UPDATED'
    AND actor_id = v_admin_id
  ORDER BY created_at DESC
  LIMIT 1;
  IF v_settings_audit_id IS NULL THEN
    RAISE EXCEPTION 'TEST 6C FAILED: Expected SYSTEM_SETTINGS_UPDATED audit log for Admin.';
  END IF;

  -- 6D. Immutable audit_logs blocks UPDATE/DELETE (under authenticated AND RESET ROLE; zero swallowed errors)
  v_rows := -1;
  BEGIN
    UPDATE public.audit_logs SET summary = 'Tampered' WHERE id = v_settings_audit_id;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
    IF v_rows IS DISTINCT FROM 0 THEN
      RAISE EXCEPTION 'TEST 6D FAILED: Admin UPDATE modified % audit_logs row(s)!', v_rows;
    END IF;
  EXCEPTION WHEN OTHERS THEN
    IF SQLSTATE = '42501' THEN
      NULL;
    ELSIF SQLSTATE = 'P0001' AND SQLERRM ILIKE '%Audit logs are strictly immutable%' THEN
      NULL;
    ELSE
      RAISE EXCEPTION 'TEST 6D FAILED: Unexpected error on authenticated audit UPDATE: [%] %', SQLSTATE, SQLERRM;
    END IF;
  END;

  EXECUTE 'RESET ROLE';
  PERFORM set_config('request.jwt.claims', '{}', true);
  PERFORM set_config('request.jwt.claim.sub', '', true);
  PERFORM set_config('request.jwt.claim.role', '', true);

  BEGIN
    UPDATE public.audit_logs SET summary = 'Tampered' WHERE id = v_settings_audit_id;
    RAISE EXCEPTION 'TEST 6D FAILED: Privileged UPDATE bypassed trg_audit_logs_immutable!';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT ILIKE '%Audit logs are strictly immutable%' THEN
      RAISE EXCEPTION 'TEST 6D FAILED: Expected immutability exception on UPDATE, got [%] %', SQLSTATE, SQLERRM;
    END IF;
  END;

  BEGIN
    DELETE FROM public.audit_logs WHERE id = v_settings_audit_id;
    RAISE EXCEPTION 'TEST 6D FAILED: Privileged DELETE bypassed trg_audit_logs_immutable!';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT ILIKE '%Audit logs are strictly immutable%' THEN
      RAISE EXCEPTION 'TEST 6D FAILED: Expected immutability exception on DELETE, got [%] %', SQLSTATE, SQLERRM;
    END IF;
  END;

  SELECT summary INTO v_check_text FROM public.audit_logs WHERE id = v_settings_audit_id;
  IF v_check_text IS DISTINCT FROM v_settings_audit_summary THEN
    RAISE EXCEPTION 'TEST 6D FAILED: audit_logs summary changed after immutability tests!';
  END IF;

  -- --------------------------------------------------------------------------
  -- 7. Employee Creation & Privilege-Escalation Guards Under Authenticated Role
  -- --------------------------------------------------------------------------
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_admin_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_admin_id::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

  -- 7A. Admin cannot register employee (valid auth.users FK v_bad_emp_id) into inactive department
  BEGIN
    INSERT INTO public.employees (id, employee_code, email, full_name, job_title, role, department_id, status)
    VALUES (v_bad_emp_id, 'P5-BAD-001', 'bad@tcems-test.local', 'Bad Dept', 'Staff', 'Requester', v_inactive_dept_id, 'active');
    RAISE EXCEPTION 'TEST 7A FAILED: Employee assigned to inactive department.';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT ILIKE '%Cannot assign new employee to an inactive department%' THEN
      RAISE EXCEPTION 'TEST 7A FAILED: Expected inactive department error, got [%] %', SQLSTATE, SQLERRM;
    END IF;
  END;

  IF EXISTS (SELECT 1 FROM public.employees WHERE id = v_bad_emp_id) THEN
    RAISE EXCEPTION 'TEST 7A FAILED: Employee row persisted for inactive department!';
  END IF;

  -- 7B & 7C. Non-admin Requester cannot insert employee or escalate own role
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_req_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_req_id::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

  BEGIN
    INSERT INTO public.employees (id, employee_code, email, full_name, job_title, role, department_id, status)
    VALUES (v_rogue_emp_id, 'P5-ROGUE-1', 'rogue@tcems-test.local', 'Rogue User', 'Admin', 'Administrator', v_dept_id, 'active');
    RAISE EXCEPTION 'TEST 7B FAILED: Requester inserted employee.';
  EXCEPTION WHEN OTHERS THEN
    IF SQLSTATE = '42501' THEN
      NULL;
    ELSIF SQLSTATE = 'P0001' AND SQLERRM ILIKE '%only Administrators can register employees%' THEN
      NULL;
    ELSE
      RAISE EXCEPTION 'TEST 7B FAILED: Expected authorization/RLS error, got [%] %', SQLSTATE, SQLERRM;
    END IF;
  END;

  IF EXISTS (SELECT 1 FROM public.employees WHERE id = v_rogue_emp_id) THEN
    RAISE EXCEPTION 'TEST 7B FAILED: Rogue employee row persisted!';
  END IF;

  BEGIN
    UPDATE public.employees SET role = 'Administrator' WHERE id = v_req_id;
    RAISE EXCEPTION 'TEST 7C FAILED: Requester escalated own role.';
  EXCEPTION WHEN OTHERS THEN
    IF SQLSTATE = '42501' THEN
      NULL;
    ELSIF SQLSTATE = 'P0001' AND SQLERRM ILIKE '%protected employee fields can only be modified by an Administrator%' THEN
      NULL;
    ELSE
      RAISE EXCEPTION 'TEST 7C FAILED: Expected self-escalation block, got [%] %', SQLSTATE, SQLERRM;
    END IF;
  END;

  SELECT role::text INTO v_check_text FROM public.employees WHERE id = v_req_id;
  IF v_check_text IS DISTINCT FROM 'Requester' THEN
    RAISE EXCEPTION 'TEST 7C FAILED: Requester role changed to %!', v_check_text;
  END IF;

  -- --------------------------------------------------------------------------
  -- 8. Notification Delivery Ledger Constraints, Notifications Guard & RLS
  -- --------------------------------------------------------------------------
  EXECUTE 'RESET ROLE';
  PERFORM set_config('request.jwt.claims', '{}', true);
  PERFORM set_config('request.jwt.claim.sub', '', true);
  PERFORM set_config('request.jwt.claim.role', '', true);

  INSERT INTO public.notification_deliveries (
    dedupe_key, event_type, channel, record_ref, request_ref, title, subject, summary, payload, recipient_summary, status, attempts
  ) VALUES (
    'test:p5:dedupe:live', 'RETURN_OVERDUE', 'email', 'TC-REQ-P5-1', 'TC-REQ-P5-1',
    'Overdue Alert', 'Overdue Alert', 'Live alert',
    '{"is_test":"not_a_boolean"}'::jsonb, 'ops@t-connect.co.ls', 'delivered', 1
  )
  RETURNING id INTO v_del_live_id;

  INSERT INTO public.notification_deliveries (
    dedupe_key, event_type, channel, record_ref, request_ref, title, subject, summary, recipient_summary, status, attempts
  ) VALUES (
    'test:p5:dedupe:test', 'TEST_DELIVERY', 'slack', 'ADMIN-TEST', 'ADMIN-TEST',
    'Test Slack', 'Test Slack', 'Test payload', 'Slack', 'not_configured', 0
  )
  RETURNING id INTO v_del_test_id;

  -- Matches exact server/notifications.ts column contract (record_ref, title, summary without legacy request_ref/subject)
  INSERT INTO public.notification_deliveries (
    dedupe_key, event_type, channel, record_ref, title, summary, payload, recipient_summary, status, attempts
  ) VALUES (
    'test:p5:dedupe:notif_test', 'NOTIFICATION_TEST_SENT', 'email', 'ADMIN-TEST',
    'Admin Email Test', 'Test email payload',
    '{"is_test":true}'::jsonb, 'admin@t-connect.co.ls', 'not_configured', 0
  )
  RETURNING id INTO v_del_notif_test_id;

  -- Duplicate dedupe_key rejected
  BEGIN
    INSERT INTO public.notification_deliveries (
      dedupe_key, event_type, channel, record_ref, title, recipient_summary, status, attempts
    ) VALUES (
      'test:p5:dedupe:live', 'RETURN_OVERDUE', 'email', 'TC-REQ-P5-1', 'Overdue Alert', 'ops@t-connect.co.ls', 'pending', 0
    );
    RAISE EXCEPTION 'TEST 8A FAILED: Duplicate dedupe_key allowed.';
  EXCEPTION WHEN unique_violation THEN
    NULL;
  END;

  -- Invalid channel rejected
  BEGIN
    INSERT INTO public.notification_deliveries (
      dedupe_key, event_type, channel, record_ref, title, recipient_summary, status
    ) VALUES ('test:p5:badchan', 'RETURN_OVERDUE', 'sms', 'TC-REQ-P5-1', 'Alert', 'x', 'pending');
    RAISE EXCEPTION 'TEST 8B FAILED: Invalid channel sms allowed.';
  EXCEPTION WHEN check_violation THEN
    NULL;
  END;

  -- Invalid delivery status rejected
  BEGIN
    INSERT INTO public.notification_deliveries (
      dedupe_key, event_type, channel, record_ref, title, recipient_summary, status
    ) VALUES ('test:p5:badstat', 'RETURN_OVERDUE', 'email', 'TC-REQ-P5-1', 'Alert', 'x', 'unknown_status');
    RAISE EXCEPTION 'TEST 8C FAILED: Invalid delivery status allowed.';
  EXCEPTION WHEN check_violation THEN
    NULL;
  END;

  -- Negative attempts & out-of-range max_attempts rejected
  BEGIN
    INSERT INTO public.notification_deliveries (
      dedupe_key, event_type, channel, record_ref, title, recipient_summary, status, attempts
    ) VALUES ('test:p5:negatt', 'RETURN_OVERDUE', 'email', 'TC-REQ-P5-1', 'Alert', 'x', 'pending', -1);
    RAISE EXCEPTION 'TEST 8D FAILED: Negative attempts allowed.';
  EXCEPTION WHEN check_violation THEN
    NULL;
  END;

  BEGIN
    INSERT INTO public.notification_deliveries (
      dedupe_key, event_type, channel, record_ref, title, recipient_summary, status, max_attempts
    ) VALUES ('test:p5:badmax', 'RETURN_OVERDUE', 'email', 'TC-REQ-P5-1', 'Alert', 'x', 'pending', 11);
    RAISE EXCEPTION 'TEST 8E FAILED: Out-of-range max_attempts allowed.';
  EXCEPTION WHEN check_violation THEN
    NULL;
  END;

  -- Seed notifications inside authorized workflow context to test write guard & cleanup
  PERFORM tcems_private.enter_workflow_rpc('phase5_test_seed');
  INSERT INTO public.notifications (recipient_id, type, title, message, is_read, read_at)
  VALUES (v_req_id, 'RETURN_OVERDUE', '[TEST] Read Overdue Fixture', 'Sandbox read notification', true, now())
  RETURNING id INTO v_notif_read_test_id;

  INSERT INTO public.notifications (recipient_id, type, title, message, is_read, read_at)
  VALUES (v_req_id, 'RETURN_OVERDUE', '[TEST] Unread Fixture', 'Sandbox unread notification', false, NULL)
  RETURNING id INTO v_notif_unread_test_id;

  INSERT INTO public.notifications (recipient_id, type, title, message, is_read, read_at)
  VALUES (v_req_id, 'RETURN_OVERDUE', 'Live Overdue Alert', 'Live read notification', true, now())
  RETURNING id INTO v_notif_live_read_id;
  PERFORM tcems_private.exit_workflow_rpc();

  -- Verify notifications guard & RLS under authenticated Requester vs Admin
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_req_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_req_id::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

  -- Requester sees 0 notification_deliveries under RLS
  SELECT COUNT(*)::integer INTO v_count FROM public.notification_deliveries;
  IF v_count IS DISTINCT FROM 0 THEN
    RAISE EXCEPTION 'TEST 8F FAILED: Non-admin saw % notification_deliveries rows under RLS.', v_count;
  END IF;

  -- Requester can mark own notification as read and back to unread cleanly
  UPDATE public.notifications SET is_read = true WHERE id = v_notif_unread_test_id;
  SELECT read_at INTO v_check_ts FROM public.notifications WHERE id = v_notif_unread_test_id;
  IF v_check_ts IS NULL THEN
    RAISE EXCEPTION 'TEST 8G FAILED: Marking notification as read did not populate read_at.';
  END IF;
  UPDATE public.notifications SET is_read = false WHERE id = v_notif_unread_test_id;

  -- Requester cannot tamper with notification title/message (enforce_notification_write_guard)
  BEGIN
    UPDATE public.notifications SET title = 'Tampered Title' WHERE id = v_notif_unread_test_id;
    RAISE EXCEPTION 'TEST 8H FAILED: Recipient mutated notification title directly.';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT ILIKE '%Direct notification mutations are prohibited%' THEN
      RAISE EXCEPTION 'TEST 8H FAILED: Expected notification write-guard error, got [%] %', SQLSTATE, SQLERRM;
    END IF;
  END;

  -- Requester cannot DELETE own notification directly
  v_rows := -1;
  BEGIN
    DELETE FROM public.notifications WHERE id = v_notif_read_test_id;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
    IF v_rows IS DISTINCT FROM 0 THEN
      RAISE EXCEPTION 'TEST 8I FAILED: Direct DELETE affected % notification rows.', v_rows;
    END IF;
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;

  IF NOT EXISTS (SELECT 1 FROM public.notifications WHERE id = v_notif_read_test_id) THEN
    RAISE EXCEPTION 'TEST 8I FAILED: Notification % disappeared after blocked DELETE.', v_notif_read_test_id;
  END IF;

  -- Admin CAN see notification_deliveries rows under RLS
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_admin_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_admin_id::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

  SELECT COUNT(*)::integer INTO v_count
  FROM public.notification_deliveries
  WHERE id IN (v_guard_del_id, v_del_live_id, v_del_test_id, v_del_notif_test_id);
  IF v_count IS DISTINCT FROM 4 THEN
    RAISE EXCEPTION 'TEST 8J FAILED: Admin expected 4 notification_deliveries rows under RLS, got %.', v_count;
  END IF;

  -- --------------------------------------------------------------------------
  -- 9. Guarded Cleanup Isolation (Individual ID Checks + Testimony Protection)
  -- --------------------------------------------------------------------------
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_stock_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_stock_id::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

  INSERT INTO public.equipment_categories (code, name, description)
  VALUES ('P5-CAT', 'Phase 5 Regression Category', 'Temp category')
  RETURNING id INTO v_cat_id;

  INSERT INTO public.equipment_types (
    category_id, sku_code, name, manufacturer, model, tracking_mode,
    requires_kit_serial, requires_ut_id, requires_router_serial
  ) VALUES (
    v_cat_id, 'P5-KIT', 'Starlink Enterprise P5', 'SpaceX', 'UT-P5', 'serialized', true, true, true
  )
  RETURNING id INTO v_type_id;

  v_item := public.receive_equipment_stock(
    v_type_id, 'New', 'Bay P5-1', CURRENT_DATE, 1, 'Available',
    'KIT-REG-501', 'UT-REG-501', 'RTR-REG-501', 'Regression asset'
  );

  -- Create genuine request for client "Testimony Ministries Ltd" as genuine employee P1-001
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_real_staff_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_real_staff_id::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

  v_testimony_req := public.create_equipment_request(
    'Testimony Ministries Ltd', 'Maseru Central', 'ACC-TESTIMONY-1',
    'Contract', 'New installation', NULL, 'Legitimate client request',
    jsonb_build_array(jsonb_build_object('equipment_type_id', v_type_id, 'requested_quantity', 1)),
    true
  );

  SELECT id INTO v_req_line_id
  FROM public.equipment_request_lines
  WHERE request_id = v_testimony_req.id
    AND approval_revision = v_testimony_req.approval_revision
  LIMIT 1;

  -- Switch to Admin for cleanup preview & execution
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_admin_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_admin_id::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

  v_preview := public.admin_preview_test_data_cleanup_phase5();
  IF COALESCE((v_preview->>'matched_test_employees')::integer, 0) < 5 THEN
    RAISE EXCEPTION 'TEST 9A FAILED: Preview expected >=5 sandbox employees (req/stk/fin/md/sec), got %', v_preview;
  END IF;

  -- Genuine P1-001 employee & Testimony Ministries client must NOT match cleanup criteria
  SELECT COUNT(*)::integer INTO v_count
  FROM public.employees
  WHERE id = v_real_staff_id
    AND (
      email ~* '(@tcems-test\.local$|@test\.local$)'
      OR employee_code ~* '^(TEST-[0-9A-Z_-]+|TST-[0-9A-Z_-]+|P[1-5]-(ADM|REQ|TCH|TECH|STK|FIN|MD|SEC|GRW|COM|OFF)-[0-9]+)$'
    );
  IF v_count IS DISTINCT FROM 0 THEN
    RAISE EXCEPTION 'TEST 9B FAILED: Genuine employee P1-001 matched cleanup criteria!';
  END IF;

  IF v_testimony_req.client_or_recipient ~* '^(TEST[-_ :#]|\[TEST_FIXTURE\]|Test Fixture|Phase [0-9] Verification)' THEN
    RAISE EXCEPTION 'TEST 9C FAILED: Genuine client Testimony Ministries Ltd matched cleanup criteria!';
  END IF;

  -- Wrong & NULL confirmation phrases rejected
  BEGIN
    PERFORM public.admin_execute_test_data_cleanup_phase5('WRONG_PHRASE');
    RAISE EXCEPTION 'TEST 9D FAILED: Wrong cleanup confirmation phrase accepted.';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT ILIKE '%DELETE_TEST_DATA_CONFIRMED%' THEN
      RAISE EXCEPTION 'TEST 9D FAILED: Unexpected error: [%] %', SQLSTATE, SQLERRM;
    END IF;
  END;

  BEGIN
    PERFORM public.admin_execute_test_data_cleanup_phase5(NULL);
    RAISE EXCEPTION 'TEST 9E FAILED: NULL cleanup confirmation phrase accepted.';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT ILIKE '%DELETE_TEST_DATA_CONFIRMED%' THEN
      RAISE EXCEPTION 'TEST 9E FAILED: Unexpected error: [%] %', SQLSTATE, SQLERRM;
    END IF;
  END;

  v_cleanup_res := public.admin_execute_test_data_cleanup_phase5('DELETE_TEST_DATA_CONFIRMED');

  -- Verify exact individual fixture cleanup outcomes (under RESET ROLE to inspect all tables directly)
  EXECUTE 'RESET ROLE';
  PERFORM set_config('request.jwt.claims', '{}', true);
  PERFORM set_config('request.jwt.claim.sub', '', true);
  PERFORM set_config('request.jwt.claim.role', '', true);

  -- Deleted test deliveries & read test notification MUST be gone
  IF EXISTS (SELECT 1 FROM public.notification_deliveries WHERE id IN (v_del_test_id, v_del_notif_test_id)) THEN
    RAISE EXCEPTION 'TEST 9F FAILED: Test delivery fixture(s) were not deleted: %', v_cleanup_res;
  END IF;

  IF EXISTS (SELECT 1 FROM public.notifications WHERE id = v_notif_read_test_id) THEN
    RAISE EXCEPTION 'TEST 9G FAILED: Read [TEST] notification % was not deleted.', v_notif_read_test_id;
  END IF;

  -- Unread [TEST] notification, live read notification, and live/guard deliveries MUST remain
  IF NOT EXISTS (SELECT 1 FROM public.notifications WHERE id = v_notif_unread_test_id)
     OR NOT EXISTS (SELECT 1 FROM public.notifications WHERE id = v_notif_live_read_id) THEN
    RAISE EXCEPTION 'TEST 9H FAILED: Unread test or live notification was erroneously deleted!';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM public.notification_deliveries WHERE id = v_del_live_id)
     OR NOT EXISTS (SELECT 1 FROM public.notification_deliveries WHERE id = v_guard_del_id) THEN
    RAISE EXCEPTION 'TEST 9I FAILED: Live/guard notification_deliveries row was erroneously deleted!';
  END IF;

  -- Individual active/deactivated account checks
  SELECT status::text INTO v_status_text FROM public.employees WHERE id = v_admin_id;
  IF v_status_text IS DISTINCT FROM 'active' THEN
    RAISE EXCEPTION 'TEST 9J FAILED: Executing Admin % deactivated (status=%)!', v_admin_id, v_status_text;
  END IF;

  SELECT status::text INTO v_status_text FROM public.employees WHERE id = v_real_staff_id;
  IF v_status_text IS DISTINCT FROM 'active' THEN
    RAISE EXCEPTION 'TEST 9K FAILED: Genuine employee P1-001 % deactivated (status=%)!', v_real_staff_id, v_status_text;
  END IF;

  SELECT COUNT(*)::integer INTO v_count
  FROM public.employees
  WHERE id IN (v_req_id, v_stock_id, v_fin_id, v_md_id, v_sec_id)
    AND status = 'deactivated'
    AND deactivated_by = v_admin_id;
  IF v_count IS DISTINCT FROM 5 THEN
    RAISE EXCEPTION 'TEST 9L FAILED: Expected all 5 sandbox test accounts deactivated by Admin, got %.', v_count;
  END IF;

  -- Genuine "Testimony Ministries Ltd" request & inventory & departments & audit logs MUST remain intact
  SELECT status::text, client_or_recipient
  INTO v_status_text, v_check_text
  FROM public.equipment_requests
  WHERE id = v_testimony_req.id;
  IF v_status_text IS DISTINCT FROM 'Pending Stock Verification'
     OR v_check_text IS DISTINCT FROM 'Testimony Ministries Ltd' THEN
    RAISE EXCEPTION 'TEST 9M FAILED: Testimony Ministries Ltd request altered/missing (status=%, client=%).', v_status_text, v_check_text;
  END IF;

  IF NOT EXISTS (SELECT 1 FROM public.departments WHERE id = v_dept_id)
     OR NOT EXISTS (SELECT 1 FROM public.departments WHERE id = v_inactive_dept_id)
     OR NOT EXISTS (SELECT 1 FROM public.audit_logs WHERE id = v_settings_audit_id) THEN
    RAISE EXCEPTION 'TEST 9N FAILED: Protected departments or historical audit record missing after cleanup!';
  END IF;

  SELECT COUNT(*)::integer INTO v_count FROM public.audit_logs;
  IF v_count <= v_pre_audit_count THEN
    RAISE EXCEPTION 'TEST 9O FAILED: Audit log count did not grow/preserve.';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.audit_logs
    WHERE action = 'AUTHORIZED_TEST_DATA_CLEANUP' AND actor_id = v_admin_id
  ) THEN
    RAISE EXCEPTION 'TEST 9P FAILED: Missing AUTHORIZED_TEST_DATA_CLEANUP audit log.';
  END IF;

  -- --------------------------------------------------------------------------
  -- 10. Private Helper Isolation & Phase 1–4 Regression Integrity
  -- --------------------------------------------------------------------------
  -- 10A. Private schema/helper isolation under authenticated role + categorization under RESET ROLE
  IF tcems_private.audit_event_category('SYSTEM_SETTINGS_UPDATED') IS DISTINCT FROM 'System Administration'
     OR tcems_private.audit_event_category('AUTHORIZED_TEST_DATA_CLEANUP') IS DISTINCT FROM 'System Administration' THEN
    RAISE EXCEPTION 'TEST 10A FAILED: Unexpected audit_event_category classification.';
  END IF;

  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_admin_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_admin_id::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

  BEGIN
    PERFORM tcems_private.audit_event_category('SYSTEM_SETTINGS_UPDATED');
    RAISE EXCEPTION 'TEST 10A FAILED: authenticated role accessed private tcems_private.audit_event_category!';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;

  BEGIN
    PERFORM tcems_private.is_safe_logo_url('https://example.com/logo.png');
    RAISE EXCEPTION 'TEST 10A FAILED: authenticated role accessed private tcems_private.is_safe_logo_url!';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;

  BEGIN
    PERFORM tcems_private.is_safe_website_url('https://example.com');
    RAISE EXCEPTION 'TEST 10A FAILED: authenticated role accessed private tcems_private.is_safe_website_url!';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;

  BEGIN
    PERFORM tcems_private.assert_authenticated_employee_context();
    RAISE EXCEPTION 'TEST 10A FAILED: authenticated role called private assert_authenticated_employee_context!';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;

  -- 10B. Phase 1 department invariant: can_request_equipment forced to true
  INSERT INTO public.departments (code, name, description, cost_center, can_request_equipment, is_active)
  VALUES ('P5-NOREQ', 'Blocked Dept', 'Should auto-force true', 'CC-NR', false, true)
  RETURNING id INTO v_new_dept_id;

  SELECT COUNT(*)::integer INTO v_count
  FROM public.departments
  WHERE id = v_new_dept_id AND can_request_equipment = true;
  IF v_count IS DISTINCT FROM 1 THEN
    RAISE EXCEPTION 'TEST 10B FAILED: Department % did not enforce can_request_equipment = true.', v_new_dept_id;
  END IF;

  -- Reactivate temporary workflow staff via SQL Editor context to execute Phase 2B -> Phase 3 lifecycle
  EXECUTE 'RESET ROLE';
  PERFORM set_config('request.jwt.claims', '{}', true);
  PERFORM set_config('request.jwt.claim.sub', '', true);
  PERFORM set_config('request.jwt.claim.role', '', true);
  UPDATE public.employees SET status = 'active' WHERE id IN (v_req_id, v_stock_id, v_fin_id, v_md_id, v_sec_id);

  -- Stock Verify Testimony request
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_stock_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_stock_id::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

  PERFORM public.stock_verify_equipment_request(
    v_testimony_req.id,
    jsonb_build_array(jsonb_build_object(
      'request_line_id', v_req_line_id,
      'equipment_item_id', v_item.id,
      'allocated_quantity', 1,
      'stock_record_verified', true
    )),
    'Stock verified for regression'
  );

  -- 10C. Phase 2B sequential approval guard: MD cannot skip Finance Manager approval
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_md_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_md_id::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

  BEGIN
    PERFORM public.md_approve_equipment_request(v_testimony_req.id, 'Premature MD sign-off');
    RAISE EXCEPTION 'TEST 10C FAILED: MD bypassed sequential Finance approval!';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT ILIKE '%Sequential workflow enforced%'
       OR SQLERRM NOT ILIKE '%Finance Manager must approve%' THEN
      RAISE EXCEPTION 'TEST 10C FAILED: Unexpected error on sequential approval check: [%] %', SQLSTATE, SQLERRM;
    END IF;
  END;

  -- Complete Finance -> MD -> Security Gate Exit -> Return -> Security Entry -> Warehouse Discrepancy
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_fin_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_fin_id::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
  PERFORM public.finance_approve_equipment_request(v_testimony_req.id, 'Finance approved');

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_md_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_md_id::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
  v_md_res := public.md_approve_equipment_request(v_testimony_req.id, 'MD approved');
  v_gp_id := (v_md_res->'gate_pass'->>'id')::uuid;
  IF v_gp_id IS NULL THEN
    RAISE EXCEPTION 'TEST 10C/10D SETUP FAILED: Missing gate_pass id in md_approve response: %', v_md_res;
  END IF;

  SELECT id INTO v_alloc_id
  FROM public.equipment_request_allocations
  WHERE request_id = v_testimony_req.id
    AND approval_revision = v_testimony_req.approval_revision
  LIMIT 1;
  IF v_alloc_id IS NULL THEN
    RAISE EXCEPTION 'TEST 10C/10D SETUP FAILED: Missing allocation row for request %.', v_testimony_req.id;
  END IF;

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_sec_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_sec_id::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
  PERFORM public.verify_gate_pass_exit(
    v_gp_id, 'Driver Regression', 'ID-998877', 'LS-P5-01',
    jsonb_build_array(jsonb_build_object(
      'allocation_id', v_alloc_id,
      'verified_quantity', 1,
      'physical_verified', true,
      'serial_verified', true
    )),
    true, true, 'Exit verified'
  );

  -- Confirm Migration 006 custody sync under authorized inventory oversight.
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_admin_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_admin_id::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
  SELECT current_custodian_type INTO v_check_text
  FROM public.equipment_items WHERE id = v_item.id;
  IF v_check_text IS DISTINCT FROM 'Requester / Field Transit' THEN
    RAISE EXCEPTION 'TEST 10D SETUP FAILED: Custody sync mismatch after gate exit: %', v_check_text;
  END IF;

  -- Initiate return -> Security verify -> Stock confirm with 1-unit warehouse shortfall to create real Open discrepancy
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_real_staff_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_real_staff_id::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
  v_ret := public.initiate_equipment_return(
    v_testimony_req.id, 'Regression Check Return', 'Driver Regression', '+26658000001', 'Returning kit',
    jsonb_build_array(jsonb_build_object(
      'allocation_id', v_alloc_id,
      'source_state', 'Released',
      'returned_quantity', 1,
      'reported_condition', 'Good',
      'item_remarks', 'Returned at gate'
    ))
  );

  SELECT id INTO v_ret_item_id FROM public.equipment_return_items WHERE return_id = v_ret.id LIMIT 1;

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_sec_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_sec_id::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
  PERFORM public.verify_equipment_return_security(
    v_ret.id, 'Driver Regression', 'ID-998877', 'LS-P5-01',
    jsonb_build_array(jsonb_build_object(
      'return_item_id', v_ret_item_id,
      'received_quantity', 1,
      'physical_verified', true,
      'serial_verified', true
    )),
    true, 'Gate return entry verified'
  );

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_stock_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_stock_id::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
  PERFORM public.confirm_equipment_return_receipt(
    v_ret.id,
    jsonb_build_array(jsonb_build_object(
      'return_item_id', v_ret_item_id,
      'available_qty', 0,
      'under_maintenance_qty', 0,
      'faulty_qty', 0,
      'actual_condition', 'Good',
      'storage_location', 'Quarantine Hold',
      'discrepancy_notes', 'Unit missing from sealed transit case upon warehouse inspection'
    )),
    'Shortfall logged for discrepancy testing'
  );

  SELECT id INTO v_disc_id
  FROM public.return_discrepancies
  WHERE return_id = v_ret.id AND status = 'Open'
  LIMIT 1;
  IF v_disc_id IS NULL THEN
    RAISE EXCEPTION 'TEST 10D SETUP FAILED: Expected Open return_discrepancies record for return %.', v_ret.id;
  END IF;

  -- 10D. Phase 3 disabled write-off policy tested against real Open discrepancy v_disc_id
  BEGIN
    PERFORM public.resolve_return_discrepancy(
      v_disc_id,
      'Confirmed Lost / Written Off',
      'Attempt unauthorized permanent write-off',
      'Damaged',
      'Quarantine Hold'
    );
    RAISE EXCEPTION 'TEST 10D FAILED: Permanent write-off disposition was allowed!';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT ILIKE '%Permanent equipment write-off is disabled%'
       OR SQLERRM NOT ILIKE '%write-off policy%' THEN
      RAISE EXCEPTION 'TEST 10D FAILED: Unexpected error on write-off policy guard: [%] %', SQLSTATE, SQLERRM;
    END IF;
  END;

  -- Verify discrepancy stayed Open and item stayed Pending Return
  SELECT status INTO v_status_text FROM public.return_discrepancies WHERE id = v_disc_id;
  SELECT status::text INTO v_check_text FROM public.equipment_items WHERE id = v_item.id;
  IF v_status_text IS DISTINCT FROM 'Open' OR v_check_text IS DISTINCT FROM 'Pending Return' THEN
    RAISE EXCEPTION 'TEST 10D FAILED: Write-off attempt altered discrepancy (%) or item (%).', v_status_text, v_check_text;
  END IF;

  -- Legitimate recovery still succeeds
  v_disc_resolved := public.resolve_return_discrepancy(
    v_disc_id, 'Recovered to Available', 'Recovered intact during physical bin recount', 'Good', 'Bay P5-1'
  );
  IF v_disc_resolved.status IS DISTINCT FROM 'Resolved' THEN
    RAISE EXCEPTION 'TEST 10D FAILED: Valid discrepancy recovery did not resolve %.', v_disc_id;
  END IF;

  -- 10E. Phase 4 dashboard structure & metrics under Admin role
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_admin_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_admin_id::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

  v_dash := public.get_phase4_management_dashboard(CURRENT_DATE, CURRENT_DATE, NULL);
  IF v_dash IS NULL
     OR jsonb_typeof(v_dash->'inventory') IS DISTINCT FROM 'object'
     OR jsonb_typeof(v_dash->'requests') IS DISTINCT FROM 'object'
     OR jsonb_typeof(v_dash->'returns') IS DISTINCT FROM 'object'
     OR (v_dash->'inventory'->>'total_equipment_units') IS NULL THEN
    RAISE EXCEPTION 'TEST 10E FAILED: Phase 4 dashboard returned invalid payload: %', v_dash;
  END IF;

  -- 10F. Phase 4 audit search strictly validates non-NULL array & matching log entry
  v_audit_search := public.search_audit_logs_phase4(
    jsonb_build_object('action', 'SYSTEM_SETTINGS_UPDATED', 'event_type', 'System Administration')
  );
  IF v_audit_search IS NULL
     OR jsonb_typeof(v_audit_search->'logs') IS DISTINCT FROM 'array'
     OR jsonb_array_length(v_audit_search->'logs') < 1
     OR NOT EXISTS (
       SELECT 1
       FROM jsonb_array_elements(v_audit_search->'logs') AS elem
       WHERE (elem->>'id')::uuid = v_settings_audit_id
         AND (elem->>'action') = 'SYSTEM_SETTINGS_UPDATED'
         AND (elem->>'event_type') = 'System Administration'
     ) THEN
    RAISE EXCEPTION 'TEST 10F FAILED: Invalid or missing SYSTEM_SETTINGS_UPDATED log (%) from search_audit_logs_phase4: %', v_settings_audit_id, v_audit_search;
  END IF;

  RAISE NOTICE 'ALL PHASE 5 SECURITY, SETTINGS, NOTIFICATION, CLEANUP & REGRESSION TESTS PASSED.';
END $$;

ROLLBACK;
