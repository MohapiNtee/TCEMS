-- ============================================================================
-- TCEMS Phase 2B - Equipment Requests, Sequential Approvals, Digital Gate Pass
-- & Security Exit Verification SQL Security & Functional Tests
-- ============================================================================
-- PREREQUISITE: Run & commit supabase/migrations/004_equipment_requests_and_gate_pass.sql
-- BEFORE executing this test script so all newly added enum values are committed.
--
-- Executes inside a single rolled-back transaction (BEGIN; ... ROLLBACK;) so
-- zero test rows persist in your database.
--
-- For genuine multi-session row-lock concurrency testing (Session A vs Session B),
-- see the dedicated Two-Session Concurrency Test Procedure at the bottom of
-- this file.
-- ============================================================================

BEGIN;

DO $$
DECLARE
  v_admin_id uuid := gen_random_uuid();
  v_tech_id uuid := gen_random_uuid();
  v_grw_req_id uuid := gen_random_uuid();
  v_tech_deact_id uuid := gen_random_uuid();
  v_stock_id uuid := gen_random_uuid();
  v_finance_id uuid := gen_random_uuid();
  v_md_id uuid := gen_random_uuid();
  v_security_id uuid := gen_random_uuid();

  -- T-Connect departments: TECH, GRW, FIN, OPS, COM
  v_dept_tech uuid;
  v_dept_grw uuid;
  v_dept_fin uuid;
  v_dept_ops uuid;
  v_dept_com uuid;
  v_dept_inactive uuid;

  v_cat_id uuid;
  v_cat_inactive_id uuid;
  v_type_kit_id uuid;
  v_type_qty_id uuid;
  v_type_damaged_id uuid;
  v_type_inact_cat_id uuid;
  v_kit_item public.equipment_items;
  v_kit_item_2 public.equipment_items;
  v_kit_damaged public.equipment_items;
  v_qty_item public.equipment_items;
  v_qty_inact_cat public.equipment_items;

  v_req1 public.equipment_requests;
  v_req2 public.equipment_requests;
  v_req_dmg public.equipment_requests;
  v_req_inact_cat public.equipment_requests;
  v_req_rev public.equipment_requests;
  v_req_rev_rej public.equipment_requests;
  v_req_draft public.equipment_requests;
  v_req_self public.equipment_requests;
  v_req_no_fin public.equipment_requests;
  v_req_grw public.equipment_requests;

  v_line1_kit uuid;
  v_line1_qty uuid;
  v_line2_kit uuid;
  v_line_dmg uuid;
  v_line_inact_cat uuid;
  v_line_rev_kit uuid;
  v_line_rev_rej_kit uuid;
  v_alloc_kit_id uuid;
  v_alloc_qty_id uuid;

  v_rev1_submitted_at timestamptz;
  v_rev2_submitted_at timestamptz;

  v_md_result jsonb;
  v_gp public.digital_gate_passes;
  v_gp_rev1 public.digital_gate_passes;
  v_exit_result jsonb;
  v_ver_row public.gate_pass_verifications;
  v_check_item public.equipment_items;
  v_check_kit public.equipment_items;
  v_readiness jsonb;
  v_count integer;
  v_extra_key_count integer;
  v_rls_enabled boolean;
BEGIN
  -- --------------------------------------------------------------------------
  -- 0. Verify committed Phase 2B enum values and resolve/isolate T-Connect
  --    departments (TECH, GRW, FIN, OPS, COM) inside rolled-back transaction
  -- --------------------------------------------------------------------------
  PERFORM set_config('request.jwt.claims', '{}', true);
  PERFORM set_config('request.jwt.claim.sub', '', true);
  PERFORM set_config('request.jwt.claim.role', '', true);

  PERFORM 'ALTERNATE_APPROVER_REQUIRED'::public.notification_type;
  PERFORM 'GATE_PASS_VOIDED'::public.audit_action_type;
  PERFORM 'REQUEST_RESERVED'::public.stock_movement_type;
  PERFORM 'REQUEST_RESERVATION_RELEASED'::public.stock_movement_type;
  PERFORM 'REQUEST_RELEASED'::public.stock_movement_type;

  -- Tech (TECH)
  SELECT id INTO v_dept_tech FROM public.departments WHERE code = 'TECH' AND is_active = true LIMIT 1;
  IF v_dept_tech IS NULL THEN
    IF NOT EXISTS (SELECT 1 FROM public.departments WHERE code = 'TECH') THEN
      INSERT INTO public.departments (code, name, description, cost_center, can_request_equipment, is_active)
      VALUES ('TECH', 'Tech', 'Technology & network engineering unit', 'CC-TECH', true, true)
      RETURNING id INTO v_dept_tech;
    ELSE
      INSERT INTO public.departments (code, name, description, cost_center, can_request_equipment, is_active)
      VALUES ('TECH-TST', 'Tech (Test Fixture)', 'Isolated active Tech fixture', 'CC-TECH-T', true, true)
      RETURNING id INTO v_dept_tech;
    END IF;
  END IF;

  -- Growth (GRW)
  SELECT id INTO v_dept_grw FROM public.departments WHERE code = 'GRW' AND is_active = true LIMIT 1;
  IF v_dept_grw IS NULL THEN
    IF NOT EXISTS (SELECT 1 FROM public.departments WHERE code = 'GRW') THEN
      INSERT INTO public.departments (code, name, description, cost_center, can_request_equipment, is_active)
      VALUES ('GRW', 'Growth', 'Growth and market expansion unit', 'CC-GRW', true, true)
      RETURNING id INTO v_dept_grw;
    ELSE
      INSERT INTO public.departments (code, name, description, cost_center, can_request_equipment, is_active)
      VALUES ('GRW-TST', 'Growth (Test Fixture)', 'Isolated active Growth fixture', 'CC-GRW-T', true, true)
      RETURNING id INTO v_dept_grw;
    END IF;
  END IF;

  -- Finance (FIN)
  SELECT id INTO v_dept_fin FROM public.departments WHERE code = 'FIN' AND is_active = true LIMIT 1;
  IF v_dept_fin IS NULL THEN
    IF NOT EXISTS (SELECT 1 FROM public.departments WHERE code = 'FIN') THEN
      INSERT INTO public.departments (code, name, description, cost_center, can_request_equipment, is_active)
      VALUES ('FIN', 'Finance', 'Corporate finance and procurement unit', 'CC-FIN', true, true)
      RETURNING id INTO v_dept_fin;
    ELSE
      INSERT INTO public.departments (code, name, description, cost_center, can_request_equipment, is_active)
      VALUES ('FIN-TST', 'Finance (Test Fixture)', 'Isolated active Finance fixture', 'CC-FIN-T', true, true)
      RETURNING id INTO v_dept_fin;
    END IF;
  END IF;

  -- Operations (OPS)
  SELECT id INTO v_dept_ops FROM public.departments WHERE code = 'OPS' AND is_active = true LIMIT 1;
  IF v_dept_ops IS NULL THEN
    IF NOT EXISTS (SELECT 1 FROM public.departments WHERE code = 'OPS') THEN
      INSERT INTO public.departments (code, name, description, cost_center, can_request_equipment, is_active)
      VALUES ('OPS', 'Operations', 'Warehouse, logistics, and security operations', 'CC-OPS', true, true)
      RETURNING id INTO v_dept_ops;
    ELSE
      INSERT INTO public.departments (code, name, description, cost_center, can_request_equipment, is_active)
      VALUES ('OPS-TST', 'Operations (Test Fixture)', 'Isolated active Operations fixture', 'CC-OPS-T', true, true)
      RETURNING id INTO v_dept_ops;
    END IF;
  END IF;

  -- Commercial (COM)
  SELECT id INTO v_dept_com FROM public.departments WHERE code = 'COM' AND is_active = true LIMIT 1;
  IF v_dept_com IS NULL THEN
    IF NOT EXISTS (SELECT 1 FROM public.departments WHERE code = 'COM') THEN
      INSERT INTO public.departments (code, name, description, cost_center, can_request_equipment, is_active)
      VALUES ('COM', 'Commercial', 'Commercial partnerships and executive oversight', 'CC-COM', true, true)
      RETURNING id INTO v_dept_com;
    ELSE
      INSERT INTO public.departments (code, name, description, cost_center, can_request_equipment, is_active)
      VALUES ('COM-TST', 'Commercial (Test Fixture)', 'Isolated active Commercial fixture', 'CC-COM-T', true, true)
      RETURNING id INTO v_dept_com;
    END IF;
  END IF;

  INSERT INTO auth.users (id, instance_id, aud, role, email, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
  VALUES
    (v_admin_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'p2b-admin@tconnect.local', '{}'::jsonb, '{}'::jsonb, now(), now()),
    (v_tech_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'p2b-tech@tconnect.local', '{}'::jsonb, '{}'::jsonb, now(), now()),
    (v_grw_req_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'p2b-growth@tconnect.local', '{}'::jsonb, '{}'::jsonb, now(), now()),
    (v_tech_deact_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'p2b-tech-off@tconnect.local', '{}'::jsonb, '{}'::jsonb, now(), now()),
    (v_stock_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'p2b-stock@tconnect.local', '{}'::jsonb, '{}'::jsonb, now(), now()),
    (v_finance_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'p2b-finance@tconnect.local', '{}'::jsonb, '{}'::jsonb, now(), now()),
    (v_md_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'p2b-md@tconnect.local', '{}'::jsonb, '{}'::jsonb, now(), now()),
    (v_security_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'p2b-sec@tconnect.local', '{}'::jsonb, '{}'::jsonb, now(), now());

  INSERT INTO public.employees (id, employee_code, email, full_name, job_title, role, department_id, status, phone)
  VALUES
    (v_admin_id, 'P2B-ADM-1', 'p2b-admin@tconnect.local', 'Test Admin', 'Systems Admin', 'Administrator', v_dept_ops, 'active', '+254700000001'),
    (v_tech_id, 'P2B-TCH-1', 'p2b-tech@tconnect.local', 'Test Technician', 'Senior Field Engineer', 'Technician', v_dept_tech, 'active', '+254700000002'),
    (v_grw_req_id, 'P2B-GRW-1', 'p2b-growth@tconnect.local', 'Test Growth Lead', 'Growth Manager', 'Requester', v_dept_grw, 'active', '+254700000008'),
    (v_tech_deact_id, 'P2B-TCH-2', 'p2b-tech-off@tconnect.local', 'Suspended Tech', 'Field Engineer', 'Technician', v_dept_tech, 'active', '+254700000009'),
    (v_stock_id, 'P2B-STK-1', 'p2b-stock@tconnect.local', 'Test Stock Controller', 'Warehouse Controller', 'Stock Controller', v_dept_ops, 'active', '+254700000003'),
    (v_finance_id, 'P2B-FIN-1', 'p2b-finance@tconnect.local', 'Test Finance Mgr', 'Capital Finance Manager', 'Finance Manager', v_dept_fin, 'active', '+254700000004'),
    (v_md_id, 'P2B-MD-1', 'p2b-md@tconnect.local', 'Test Managing Dir', 'Managing Director', 'Managing Director', v_dept_com, 'active', '+254700000005'),
    (v_security_id, 'P2B-SEC-1', 'p2b-sec@tconnect.local', 'Test Security Officer', 'Gate Compliance Officer', 'Security Officer', v_dept_ops, 'active', '+254700000006');

  -- Inactive department fixture for draft-submit revalidation testing
  INSERT INTO public.departments (code, name, description, cost_center, can_request_equipment, is_active)
  VALUES ('P2B-INACT', 'P2B Archived Unit', 'Inactive test unit', 'CC-P2B-0', true, false)
  RETURNING id INTO v_dept_inactive;

  -- Check private workflow_tx_context RLS protection
  SELECT relrowsecurity INTO v_rls_enabled
  FROM pg_class c
  JOIN pg_namespace n ON n.oid = c.relnamespace
  WHERE n.nspname = 'tcems_private' AND c.relname = 'workflow_tx_context';
  IF COALESCE(v_rls_enabled, false) IS NOT TRUE THEN
    RAISE EXCEPTION 'SECURITY TEST FAILED: tcems_private.workflow_tx_context does not have RLS enabled!';
  END IF;

  -- Seed Phase 2A inventory
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_stock_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_stock_id::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

  INSERT INTO public.equipment_categories (code, name, description)
  VALUES ('P2B-CAT', 'Phase 2B Test Category', 'Test category')
  RETURNING id INTO v_cat_id;

  INSERT INTO public.equipment_categories (code, name, description)
  VALUES ('P2B-CAT-INACT', 'Phase 2B Deactivatable Category', 'Will be deactivated after intake')
  RETURNING id INTO v_cat_inactive_id;

  INSERT INTO public.equipment_types (
    category_id, sku_code, name, manufacturer, model, tracking_mode,
    requires_kit_serial, requires_ut_id, requires_router_serial
  ) VALUES
    (v_cat_id, 'P2B-KIT-1', 'Starlink Enterprise Kit', 'SpaceX', 'UT-ENT-3', 'serialized', true, true, true),
    (v_cat_id, 'P2B-KIT-DMG', 'Starlink Standard Refurb', 'SpaceX', 'UT-STD-2', 'serialized', true, false, false),
    (v_cat_id, 'P2B-CBL-1', 'Shielded Cat6A 15m', 'Ubiquiti', 'U-C6A-15M', 'quantity', false, false, false),
    (v_cat_inactive_id, 'P2B-INACT-ACC', 'Legacy Bracket', 'Generic', 'BRK-1', 'quantity', false, false, false);

  SELECT id INTO v_type_kit_id FROM public.equipment_types WHERE sku_code = 'P2B-KIT-1';
  SELECT id INTO v_type_damaged_id FROM public.equipment_types WHERE sku_code = 'P2B-KIT-DMG';
  SELECT id INTO v_type_qty_id FROM public.equipment_types WHERE sku_code = 'P2B-CBL-1';
  SELECT id INTO v_type_inact_cat_id FROM public.equipment_types WHERE sku_code = 'P2B-INACT-ACC';

  v_kit_item := public.receive_equipment_stock(
    v_type_kit_id, 'New', 'Bay A1', CURRENT_DATE, 1, 'Available',
    'KIT-P2B-101', 'UT-P2B-101', 'RTR-P2B-101', 'Test kit 1'
  );
  v_kit_item_2 := public.receive_equipment_stock(
    v_type_kit_id, 'New', 'Bay A2', CURRENT_DATE, 1, 'Available',
    'KIT-P2B-102', 'UT-P2B-102', 'RTR-P2B-102', 'Test kit 2'
  );
  v_kit_damaged := public.receive_equipment_stock(
    v_type_damaged_id, 'Damaged', 'Quarantine Rack', CURRENT_DATE, 1, 'Available',
    'KIT-P2B-DMG', NULL, NULL, 'Damaged test unit'
  );
  v_qty_item := public.receive_equipment_stock(
    v_type_qty_id, 'New', 'Bin B2', CURRENT_DATE, 20, 'Available',
    NULL, NULL, NULL, 'Test cable batch'
  );
  v_qty_inact_cat := public.receive_equipment_stock(
    v_type_inact_cat_id, 'New', 'Bin Z9', CURRENT_DATE, 5, 'Available',
    NULL, NULL, NULL, 'Before category deactivation'
  );

  -- --------------------------------------------------------------------------
  -- 1. Missing JWT claims & malformed / NULL JSON payloads
  -- --------------------------------------------------------------------------
  PERFORM set_config('request.jwt.claims', '{}', true);
  PERFORM set_config('request.jwt.claim.sub', '', true);
  PERFORM set_config('request.jwt.claim.role', '', true);

  BEGIN
    PERFORM public.create_equipment_request(
      'Null Claim Corp', 'Test Site', '', 'N/A', 'New installation', NULL, '',
      jsonb_build_array(jsonb_build_object('equipment_type_id', v_type_kit_id, 'requested_quantity', 1)), true
    );
    RAISE EXCEPTION 'SECURITY TEST FAILED: Missing JWT claims permitted RPC execution!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%Authentication required%' THEN RAISE; END IF;
  END;

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_tech_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_tech_id::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

  BEGIN
    PERFORM public.create_equipment_request(
      'Null Lines Corp', 'Test Site', '', 'N/A', 'New installation', NULL, '', NULL, true
    );
    RAISE EXCEPTION 'VALIDATION TEST FAILED: NULL p_lines was accepted!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%At least one requested equipment type%' THEN RAISE; END IF;
  END;

  -- --------------------------------------------------------------------------
  -- 2. Technician (TECH) & Growth Requester (GRW) submit requests;
  --    mandatory return date and direct write blocks verified strictly
  -- --------------------------------------------------------------------------
  BEGIN
    PERFORM public.create_equipment_request(
      'Acme Logistics Ltd', 'Mombasa Port Gate 4', 'ACC-8812', 'Trial', 'Trial/Demo',
      NULL, 'Missing return date',
      jsonb_build_array(jsonb_build_object('equipment_type_id', v_type_kit_id, 'requested_quantity', 1)),
      true
    );
    RAISE EXCEPTION 'VALIDATION TEST FAILED: Trial/Demo accepted without expected_return_date!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%Expected return date is mandatory%' THEN RAISE; END IF;
  END;

  v_req1 := public.create_equipment_request(
    'Acme Logistics Ltd', 'Mombasa Port Gate 4', 'ACC-8812', 'Trial', 'Trial/Demo',
    CURRENT_DATE + 14, 'Urgent trial deployment',
    jsonb_build_array(
      jsonb_build_object('equipment_type_id', v_type_kit_id, 'requested_quantity', 1),
      jsonb_build_object('equipment_type_id', v_type_qty_id, 'requested_quantity', 5)
    ),
    true
  );

  IF v_req1.request_ref NOT LIKE 'TC-REQ-%' OR v_req1.status <> 'Pending Stock Verification' OR v_req1.submitted_at IS NULL THEN
    RAISE EXCEPTION 'REQUEST TEST FAILED: Expected TC-REQ-* in Pending Stock Verification with submitted_at.';
  END IF;

  -- Direct UPDATE on equipment_requests MUST fail specifically with insufficient_privilege (42501)
  BEGIN
    UPDATE public.equipment_requests SET status = 'Awaiting Security Verification' WHERE id = v_req1.id;
    RAISE EXCEPTION 'SECURITY TEST FAILED: Direct UPDATE bypassed workflow RPC!';
  EXCEPTION
    WHEN insufficient_privilege THEN NULL;
  END;

  -- Direct DELETE on equipment_request_lines as authenticated MUST fail with insufficient_privilege (42501)
  BEGIN
    DELETE FROM public.equipment_request_lines WHERE request_id = v_req1.id;
    RAISE EXCEPTION 'SECURITY TEST FAILED: Direct DELETE on equipment_request_lines succeeded!';
  EXCEPTION
    WHEN insufficient_privilege THEN NULL;
  END;

  -- --------------------------------------------------------------------------
  -- 3. Deactivated employee isolation & inactive-department draft revalidation
  -- --------------------------------------------------------------------------
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_tech_deact_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_tech_deact_id::text, true);

  v_req_draft := public.create_equipment_request(
    'Draft Client Ltd', 'Kisumu Depot', 'DRF-01', 'N/A', 'New installation',
    NULL, 'Draft before deactivation',
    jsonb_build_array(jsonb_build_object('equipment_type_id', v_type_qty_id, 'requested_quantity', 2)),
    false
  );
  IF v_req_draft.submitted_at IS NOT NULL THEN
    RAISE EXCEPTION 'DRAFT TEST FAILED: Unsubmitted draft must have NULL submitted_at.';
  END IF;

  -- Deactivate v_tech_deact_id under authorized authenticated Administrator context
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_admin_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_admin_id::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

  UPDATE public.employees SET status = 'deactivated', deactivated_at = now() WHERE id = v_tech_deact_id;

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_tech_deact_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_tech_deact_id::text, true);

  SELECT count(*) INTO v_count FROM public.equipment_requests;
  IF v_count <> 0 THEN
    RAISE EXCEPTION 'SECURITY TEST FAILED: Deactivated employee read % equipment_requests rows!', v_count;
  END IF;

  SELECT count(*) INTO v_count FROM public.equipment_request_lines;
  IF v_count <> 0 THEN
    RAISE EXCEPTION 'SECURITY TEST FAILED: Deactivated employee read % equipment_request_lines rows!', v_count;
  END IF;

  BEGIN
    PERFORM public.update_equipment_request_draft(
      v_req_draft.id, 'Draft Client Ltd', 'Kisumu Depot', 'DRF-01', 'N/A', 'New installation',
      NULL, 'Attempt after deactivation',
      jsonb_build_array(jsonb_build_object('equipment_type_id', v_type_qty_id, 'requested_quantity', 2)),
      true
    );
    RAISE EXCEPTION 'SECURITY TEST FAILED: Deactivated employee submitted a draft request!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%active T-Connect employee profile required%' THEN RAISE; END IF;
  END;

  -- Under authorized Administrator context:
  -- 1) Phase 1/2 employee write guard blocks assigning an employee to an inactive department
  -- 2) Reactivating the employee restores draft submission eligibility
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_admin_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_admin_id::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

  BEGIN
    UPDATE public.employees
    SET status = 'active', deactivated_at = NULL, department_id = v_dept_inactive
    WHERE id = v_tech_deact_id;
    RAISE EXCEPTION 'GUARD TEST FAILED: Employee write guard allowed assignment to an inactive department!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%Cannot reassign employee to an inactive department%' THEN RAISE; END IF;
  END;

  UPDATE public.employees
  SET status = 'active', deactivated_at = NULL
  WHERE id = v_tech_deact_id;

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_tech_deact_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_tech_deact_id::text, true);

  v_req_draft := public.update_equipment_request_draft(
    v_req_draft.id, 'Draft Client Ltd', 'Kisumu Depot', 'DRF-01', 'N/A', 'New installation',
    NULL, 'Submitted after administrator reactivation',
    jsonb_build_array(jsonb_build_object('equipment_type_id', v_type_qty_id, 'requested_quantity', 2)),
    true
  );
  IF v_req_draft.status <> 'Pending Stock Verification' OR v_req_draft.submitted_at IS NULL THEN
    RAISE EXCEPTION 'REACTIVATION TEST FAILED: Reactivated employee could not submit draft request.';
  END IF;

  -- Create valid requests for damaged check, inactive-category check, sequential duplicate check,
  -- and two separate reopen-revision tests (one cancelled, one rejected)
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_tech_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_tech_id::text, true);

  v_req2 := public.create_equipment_request(
    'Horizon Energy', 'Nakuru Substation', 'CTR-4410', 'Contract', 'New installation',
    NULL, 'Secondary deployment',
    jsonb_build_array(jsonb_build_object('equipment_type_id', v_type_kit_id, 'requested_quantity', 1)),
    true
  );

  -- Separate valid request specifically for damaged equipment test (no direct table UPDATE!)
  v_req_dmg := public.create_equipment_request(
    'Damaged Check Site', 'Yard Bay', 'DMG-01', 'N/A', 'Replacement/Swap',
    NULL, 'Authorized request for damaged unit check',
    jsonb_build_array(jsonb_build_object('equipment_type_id', v_type_damaged_id, 'requested_quantity', 1)),
    true
  );

  v_req_inact_cat := public.create_equipment_request(
    'Inactive Cat Site', 'Annex', 'CAT-01', 'N/A', 'New installation',
    NULL, 'Created while category active, verified after category deactivated',
    jsonb_build_array(jsonb_build_object('equipment_type_id', v_type_inact_cat_id, 'requested_quantity', 1)),
    true
  );

  v_req_rev := public.create_equipment_request(
    'Savannah Telecom', 'Eldoret Tower 2', 'CTR-7700', 'Contract', 'New installation',
    NULL, 'Revision cancel preservation test',
    jsonb_build_array(jsonb_build_object('equipment_type_id', v_type_kit_id, 'requested_quantity', 1)),
    true
  );
  v_rev1_submitted_at := v_req_rev.submitted_at;

  v_req_rev_rej := public.create_equipment_request(
    'Rift Valley Link', 'Naivasha Hub', 'CTR-7701', 'Contract', 'New installation',
    NULL, 'Revision reject preservation test',
    jsonb_build_array(jsonb_build_object('equipment_type_id', v_type_kit_id, 'requested_quantity', 1)),
    true
  );

  v_req_no_fin := public.create_equipment_request(
    'No Approver Test Client', 'Thika Site', 'FIN-00', 'N/A', 'New installation',
    NULL, 'Tests admin alert when zero Finance Managers exist',
    jsonb_build_array(jsonb_build_object('equipment_type_id', v_type_qty_id, 'requested_quantity', 1)),
    true
  );

  -- Growth (GRW) Requester submits a request for dynamic employee-role-change test
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_grw_req_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_grw_req_id::text, true);

  v_req_grw := public.create_equipment_request(
    'Growth Demo Client', 'Westlands Hub', 'GRW-101', 'Trial', 'Trial/Demo',
    CURRENT_DATE + 7, 'Tests dynamic employee role evaluation',
    jsonb_build_array(jsonb_build_object('equipment_type_id', v_type_qty_id, 'requested_quantity', 1)),
    true
  );

  -- Switch to authorized Stock Controller context so RLS permits reading all request lines
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_stock_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_stock_id::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

  SELECT id INTO v_line1_kit FROM public.equipment_request_lines WHERE request_id = v_req1.id AND equipment_type_id = v_type_kit_id AND approval_revision = 1;
  SELECT id INTO v_line1_qty FROM public.equipment_request_lines WHERE request_id = v_req1.id AND equipment_type_id = v_type_qty_id AND approval_revision = 1;
  SELECT id INTO v_line2_kit FROM public.equipment_request_lines WHERE request_id = v_req2.id AND equipment_type_id = v_type_kit_id AND approval_revision = 1;
  SELECT id INTO v_line_dmg FROM public.equipment_request_lines WHERE request_id = v_req_dmg.id AND equipment_type_id = v_type_damaged_id AND approval_revision = 1;
  SELECT id INTO v_line_inact_cat FROM public.equipment_request_lines WHERE request_id = v_req_inact_cat.id AND equipment_type_id = v_type_inact_cat_id AND approval_revision = 1;
  SELECT id INTO v_line_rev_kit FROM public.equipment_request_lines WHERE request_id = v_req_rev.id AND equipment_type_id = v_type_kit_id AND approval_revision = 1;
  SELECT id INTO v_line_rev_rej_kit FROM public.equipment_request_lines WHERE request_id = v_req_rev_rej.id AND equipment_type_id = v_type_kit_id AND approval_revision = 1;

  IF v_line1_kit IS NULL OR v_line1_qty IS NULL OR v_line2_kit IS NULL
     OR v_line_dmg IS NULL OR v_line_inact_cat IS NULL OR v_line_rev_kit IS NULL OR v_line_rev_rej_kit IS NULL THEN
    RAISE EXCEPTION 'FIXTURE LOOKUP FAILED: Stock Controller could not resolve all required request line IDs under RLS.';
  END IF;

  -- --------------------------------------------------------------------------
  -- 4. Sequential Approval Order Checks (Finance before Stock, MD before Finance)
  -- --------------------------------------------------------------------------
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_finance_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_finance_id::text, true);

  BEGIN
    PERFORM public.finance_approve_equipment_request(v_req1.id, 'Premature finance approval');
    RAISE EXCEPTION 'WORKFLOW TEST FAILED: Finance approved before Stock Verification!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%Sequential workflow enforced%' THEN RAISE; END IF;
  END;

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_md_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_md_id::text, true);

  BEGIN
    PERFORM public.md_approve_equipment_request(v_req1.id, 'Premature MD approval');
    RAISE EXCEPTION 'WORKFLOW TEST FAILED: MD approved before Finance Approval!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%Sequential workflow enforced%' THEN RAISE; END IF;
  END;

  -- --------------------------------------------------------------------------
  -- 5. Stock Verification: Explicit Confirmation, Damaged Equipment,
  --    Inactive Category/Type Revalidation, and Sequential Duplicate Block
  -- --------------------------------------------------------------------------
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_stock_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_stock_id::text, true);

  -- Missing stock_record_verified MUST fail
  BEGIN
    PERFORM public.stock_verify_equipment_request(
      v_req1.id,
      jsonb_build_array(
        jsonb_build_object('request_line_id', v_line1_kit, 'equipment_item_id', v_kit_item.id, 'allocated_quantity', 1),
        jsonb_build_object('request_line_id', v_line1_qty, 'equipment_item_id', v_qty_item.id, 'allocated_quantity', 5, 'stock_record_verified', true)
      ),
      'Missing explicit verification flag'
    );
    RAISE EXCEPTION 'VALIDATION TEST FAILED: stock_verify accepted missing stock_record_verified!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%Explicit stock record verification confirmation%' THEN RAISE; END IF;
  END;

  -- NULL p_allocations MUST fail cleanly
  BEGIN
    PERFORM public.stock_verify_equipment_request(v_req1.id, NULL, 'Null payload');
    RAISE EXCEPTION 'VALIDATION TEST FAILED: stock_verify accepted NULL p_allocations!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%At least one equipment allocation%' THEN RAISE; END IF;
  END;

  -- Damaged equipment blocked via separate authorized request (no direct line mutation)
  BEGIN
    PERFORM public.stock_verify_equipment_request(
      v_req_dmg.id,
      jsonb_build_array(jsonb_build_object('request_line_id', v_line_dmg, 'equipment_item_id', v_kit_damaged.id, 'allocated_quantity', 1, 'stock_record_verified', true)),
      'Damaged condition test'
    );
    RAISE EXCEPTION 'VALIDATION TEST FAILED: Allocated Damaged hardware!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%Unserviceable equipment blocked%Damaged%' THEN RAISE; END IF;
  END;

  -- Deactivate v_type_kit_id and v_cat_inactive_id temporarily under Administrator context -> allocation MUST fail
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_admin_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_admin_id::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

  UPDATE public.equipment_types SET is_active = false WHERE id = v_type_kit_id;
  UPDATE public.equipment_categories SET is_active = false WHERE id = v_cat_inactive_id;

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_stock_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_stock_id::text, true);

  BEGIN
    PERFORM public.stock_verify_equipment_request(
      v_req2.id,
      jsonb_build_array(jsonb_build_object('request_line_id', v_line2_kit, 'equipment_item_id', v_kit_item.id, 'allocated_quantity', 1, 'stock_record_verified', true)),
      'Inactive equipment type test'
    );
    RAISE EXCEPTION 'VALIDATION TEST FAILED: Allocated an inactive equipment type!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%currently inactive%' THEN RAISE; END IF;
  END;

  BEGIN
    PERFORM public.stock_verify_equipment_request(
      v_req_inact_cat.id,
      jsonb_build_array(jsonb_build_object('request_line_id', v_line_inact_cat, 'equipment_item_id', v_qty_inact_cat.id, 'allocated_quantity', 1, 'stock_record_verified', true)),
      'Inactive equipment category test'
    );
    RAISE EXCEPTION 'VALIDATION TEST FAILED: Allocated stock from an inactive category!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%currently inactive%' THEN RAISE; END IF;
  END;

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_admin_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_admin_id::text, true);
  UPDATE public.equipment_types SET is_active = true WHERE id = v_type_kit_id;

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_stock_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_stock_id::text, true);

  -- Valid Stock Verification on v_req1 (reserves v_kit_item + 5 of 20 v_qty_item)
  v_req1 := public.stock_verify_equipment_request(
    v_req1.id,
    jsonb_build_array(
      jsonb_build_object('request_line_id', v_line1_kit, 'equipment_item_id', v_kit_item.id, 'allocated_quantity', 1, 'stock_record_verified', true),
      jsonb_build_object('request_line_id', v_line1_qty, 'equipment_item_id', v_qty_item.id, 'allocated_quantity', 5, 'stock_record_verified', true)
    ),
    'Kit serials and cable batch physically inspected.'
  );

  -- Sequential Duplicate-Allocation Rejection: v_kit_item is already Reserved by v_req1
  -- (For genuine concurrent two-session lock racing, see the Two-Session procedure below.)
  BEGIN
    PERFORM public.stock_verify_equipment_request(
      v_req2.id,
      jsonb_build_array(jsonb_build_object('request_line_id', v_line2_kit, 'equipment_item_id', v_kit_item.id, 'allocated_quantity', 1, 'stock_record_verified', true)),
      'Sequential duplicate allocation check'
    );
    RAISE EXCEPTION 'SECURITY TEST FAILED: Double-allocated an already Reserved kit!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%Duplicate allocation blocked%' THEN RAISE; END IF;
  END;

  -- --------------------------------------------------------------------------
  -- 6. Deterministic Sole-Approver, Zero-Approver & Live-Role Readiness Tests
  --    (Temporarily isolates Finance Manager roster under authorized Admin context)
  -- --------------------------------------------------------------------------
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_admin_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_admin_id::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

  UPDATE public.employees
  SET status = 'deactivated', deactivated_at = now()
  WHERE role = 'Finance Manager'
    AND status = 'active'
    AND id <> v_finance_id;

  -- 6A. Sole active Finance Manager submits own request
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_finance_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_finance_id::text, true);

  v_req_self := public.create_equipment_request(
    'Finance Audit Site', 'HQ Annex', 'INT-FIN', 'N/A', 'Other',
    CURRENT_DATE + 7, 'Self-approval deadlock detection test',
    jsonb_build_array(jsonb_build_object('equipment_type_id', v_type_qty_id, 'requested_quantity', 2)),
    true
  );

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_stock_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_stock_id::text, true);

  PERFORM public.stock_verify_equipment_request(
    v_req_self.id,
    jsonb_build_array(
      jsonb_build_object(
        'request_line_id', (SELECT id FROM public.equipment_request_lines WHERE request_id = v_req_self.id AND approval_revision = 1 LIMIT 1),
        'equipment_item_id', v_qty_item.id,
        'allocated_quantity', 2,
        'stock_record_verified', true
      )
    ),
    'Ready for Finance'
  );

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_admin_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_admin_id::text, true);

  v_readiness := public.get_request_approver_readiness(v_req_self.id);
  IF (v_readiness->>'alternate_approver_available')::boolean IS NOT FALSE
     OR (v_readiness->>'requester_holds_required_role')::boolean IS NOT TRUE
     OR COALESCE(v_readiness->>'deadlock_warning', '') NOT LIKE '%only active Finance Manager%' THEN
    RAISE EXCEPTION 'READINESS TEST FAILED (6A): Unexpected readiness payload: %', v_readiness::text;
  END IF;

  SELECT count(*) INTO v_count
  FROM public.notifications
  WHERE recipient_id = v_admin_id
    AND request_id = v_req_self.id
    AND type = 'ALTERNATE_APPROVER_REQUIRED';
  IF v_count <> 1 THEN
    RAISE EXCEPTION 'DEADLOCK ALERT FAILED (6A): Expected 1 admin alert for sole Finance Manager request, got %.', v_count;
  END IF;

  -- Sole Finance Manager CANNOT self-approve
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_finance_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_finance_id::text, true);

  BEGIN
    PERFORM public.finance_approve_equipment_request(v_req_self.id, 'Approving my own request');
    RAISE EXCEPTION 'SECURITY TEST FAILED: Finance Manager approved their own request!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%Self-approval blocked%' THEN RAISE; END IF;
  END;

  PERFORM public.cancel_equipment_request(v_req_self.id, 'No longer needed');

  -- 6B. Zero active Finance Managers exist & requester is a Technician ->
  --     Administrator MUST STILL be alerted regardless of requester_role!
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_admin_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_admin_id::text, true);

  UPDATE public.employees
  SET status = 'deactivated', deactivated_at = now()
  WHERE id = v_finance_id;

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_stock_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_stock_id::text, true);

  PERFORM public.stock_verify_equipment_request(
    v_req_no_fin.id,
    jsonb_build_array(
      jsonb_build_object(
        'request_line_id', (SELECT id FROM public.equipment_request_lines WHERE request_id = v_req_no_fin.id AND approval_revision = 1 LIMIT 1),
        'equipment_item_id', v_qty_item.id,
        'allocated_quantity', 1,
        'stock_record_verified', true
      )
    ),
    'Routed with zero active Finance Managers'
  );

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_admin_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_admin_id::text, true);

  v_readiness := public.get_request_approver_readiness(v_req_no_fin.id);
  IF (v_readiness->>'alternate_approver_available')::boolean IS NOT FALSE
     OR (v_readiness->>'requester_holds_required_role')::boolean IS NOT FALSE
     OR COALESCE(v_readiness->>'deadlock_warning', '') NOT LIKE '%No active Finance Manager is currently available%' THEN
    RAISE EXCEPTION 'READINESS TEST FAILED (6B): Expected missing-approver warning for Technician request, got: %', v_readiness::text;
  END IF;

  SELECT count(*) INTO v_count
  FROM public.notifications
  WHERE recipient_id = v_admin_id
    AND request_id = v_req_no_fin.id
    AND type = 'ALTERNATE_APPROVER_REQUIRED';
  IF v_count <> 1 THEN
    RAISE EXCEPTION 'DEADLOCK ALERT FAILED (6B): Administrator was NOT alerted when zero Finance Managers existed for a Technician request!';
  END IF;

  -- 6C. Live employee role check: Growth Requester (who submitted v_req_grw as 'Requester')
  --     is promoted to sole active Finance Manager under Administrator context ->
  --     readiness & alert MUST evaluate current public.employees record (NOT snapshot)
  UPDATE public.employees SET role = 'Finance Manager' WHERE id = v_grw_req_id;

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_stock_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_stock_id::text, true);

  PERFORM public.stock_verify_equipment_request(
    v_req_grw.id,
    jsonb_build_array(
      jsonb_build_object(
        'request_line_id', (SELECT id FROM public.equipment_request_lines WHERE request_id = v_req_grw.id AND approval_revision = 1 LIMIT 1),
        'equipment_item_id', v_qty_item.id,
        'allocated_quantity', 1,
        'stock_record_verified', true
      )
    ),
    'Routed after requester promotion'
  );

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_admin_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_admin_id::text, true);

  v_readiness := public.get_request_approver_readiness(v_req_grw.id);
  IF (v_readiness->>'requester_holds_required_role')::boolean IS NOT TRUE
     OR (v_readiness->>'alternate_approver_available')::boolean IS NOT FALSE
     OR COALESCE(v_readiness->>'deadlock_warning', '') NOT LIKE '%only active Finance Manager%' THEN
    RAISE EXCEPTION 'LIVE ROLE TEST FAILED (6C): Readiness used stale snapshot instead of current employee role: %', v_readiness::text;
  END IF;

  SELECT count(*) INTO v_count
  FROM public.notifications
  WHERE recipient_id = v_admin_id
    AND request_id = v_req_grw.id
    AND type = 'ALTERNATE_APPROVER_REQUIRED'
    AND title LIKE 'Alternate Finance Manager Required:%';
  IF v_count <> 1 THEN
    RAISE EXCEPTION 'LIVE ROLE ALERT FAILED (6C): Admin alert did not reflect requester current Finance Manager role.';
  END IF;

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_grw_req_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_grw_req_id::text, true);

  BEGIN
    PERFORM public.finance_approve_equipment_request(v_req_grw.id, 'Promoted requester self-approval attempt');
    RAISE EXCEPTION 'SECURITY TEST FAILED (6C): Promoted requester approved own request!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%Self-approval blocked%' THEN RAISE; END IF;
  END;

  -- Cancel temporary readiness test requests & restore Finance Manager / Growth Requester under Administrator context
  PERFORM public.cancel_equipment_request(v_req_grw.id, 'Readiness test complete');
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_admin_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_admin_id::text, true);
  PERFORM public.cancel_equipment_request(v_req_no_fin.id, 'Missing approver test complete');

  UPDATE public.employees SET role = 'Requester' WHERE id = v_grw_req_id;
  UPDATE public.employees SET status = 'active', deactivated_at = NULL WHERE id = v_finance_id;

  -- --------------------------------------------------------------------------
  -- 7. Reopen, Fresh Submission Timestamps, and Preservation of Historical
  --    Allocated Quantities Across Both Cancellation & Rejection of Reopened Revisions
  -- --------------------------------------------------------------------------
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_stock_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_stock_id::text, true);

  PERFORM public.stock_verify_equipment_request(
    v_req_rev.id,
    jsonb_build_array(
      jsonb_build_object('request_line_id', v_line_rev_kit, 'equipment_item_id', v_kit_item_2.id, 'allocated_quantity', 1, 'stock_record_verified', true)
    ),
    'Allocated Kit 2 for cancel-revision test'
  );

  -- Approve v_req1 and v_req_rev through Finance -> MD
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_finance_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_finance_id::text, true);

  v_req1 := public.finance_approve_equipment_request(v_req1.id, 'Commercial terms & trial budget approved.');
  PERFORM public.finance_approve_equipment_request(v_req_rev.id, 'Finance approved rev 1.');

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_md_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_md_id::text, true);

  v_md_result := public.md_approve_equipment_request(v_req1.id, 'Executive clearance granted.');
  SELECT * INTO v_gp FROM public.digital_gate_passes WHERE request_id = v_req1.id AND status = 'Active';

  PERFORM public.md_approve_equipment_request(v_req_rev.id, 'MD approved rev 1.');
  SELECT * INTO v_gp_rev1 FROM public.digital_gate_passes WHERE request_id = v_req_rev.id AND approval_revision = 1;

  -- Reopen v_req_rev -> submitted_at MUST reset to NULL & voided gate pass logged
  PERFORM pg_sleep(0.02);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_tech_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_tech_id::text, true);

  v_req_rev := public.reopen_equipment_request_for_edit(v_req_rev.id, 'Swapping to Cat6A cable batch');
  IF v_req_rev.approval_revision <> 2 OR v_req_rev.status <> 'Draft' OR v_req_rev.submitted_at IS NOT NULL THEN
    RAISE EXCEPTION 'REOPEN TEST FAILED: Expected revision 2 in Draft with submitted_at = NULL (got status=%, submitted_at=%).', v_req_rev.status, v_req_rev.submitted_at;
  END IF;

  -- Save as Draft without submitting -> submitted_at MUST remain NULL
  v_req_rev := public.update_equipment_request_draft(
    v_req_rev.id,
    'Savannah Telecom', 'Eldoret Tower 2', 'CTR-7700', 'Contract', 'New installation',
    NULL, 'Revision 2 draft save',
    jsonb_build_array(jsonb_build_object('equipment_type_id', v_type_qty_id, 'requested_quantity', 3)),
    false
  );
  IF v_req_rev.submitted_at IS NOT NULL THEN
    RAISE EXCEPTION 'TIMESTAMP TEST FAILED: Saving reopened draft set submitted_at prematurely.';
  END IF;

  -- Submit revision 2 -> submitted_at MUST be fresh (> rev 1 submitted_at)
  PERFORM pg_sleep(0.02);
  v_req_rev := public.update_equipment_request_draft(
    v_req_rev.id,
    'Savannah Telecom', 'Eldoret Tower 2', 'CTR-7700', 'Contract', 'New installation',
    NULL, 'Revision 2 updated equipment',
    jsonb_build_array(jsonb_build_object('equipment_type_id', v_type_qty_id, 'requested_quantity', 3)),
    true
  );
  v_rev2_submitted_at := v_req_rev.submitted_at;
  IF v_rev2_submitted_at IS NULL OR v_rev2_submitted_at <= v_rev1_submitted_at THEN
    RAISE EXCEPTION 'TIMESTAMP TEST FAILED: Revision 2 submitted_at (%) did not advance beyond revision 1 (%).', v_rev2_submitted_at, v_rev1_submitted_at;
  END IF;

  -- Stock-verify revision 2 (allocates 3 cables), then CANCEL revision 2 ->
  -- Revision 1 allocated_quantity (1) MUST remain intact!
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_stock_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_stock_id::text, true);

  PERFORM public.stock_verify_equipment_request(
    v_req_rev.id,
    jsonb_build_array(
      jsonb_build_object(
        'request_line_id', (SELECT id FROM public.equipment_request_lines WHERE request_id = v_req_rev.id AND approval_revision = 2 LIMIT 1),
        'equipment_item_id', v_qty_item.id,
        'allocated_quantity', 3,
        'stock_record_verified', true
      )
    ),
    'Allocated 3 cables on revision 2'
  );

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_tech_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_tech_id::text, true);

  v_req_rev := public.cancel_equipment_request(v_req_rev.id, 'Client deferred rev 2 installation');

  EXECUTE 'RESET ROLE';
  -- Rev 2 line reset to 0, while Rev 1 line STILL has allocated_quantity = 1
  SELECT allocated_quantity INTO v_count
  FROM public.equipment_request_lines
  WHERE request_id = v_req_rev.id AND approval_revision = 2;
  IF v_count <> 0 THEN
    RAISE EXCEPTION 'CANCELLATION TEST FAILED: Active revision 2 allocated_quantity was not reset to 0.';
  END IF;

  SELECT allocated_quantity INTO v_count
  FROM public.equipment_request_lines
  WHERE request_id = v_req_rev.id AND approval_revision = 1;
  IF v_count <> 1 THEN
    RAISE EXCEPTION 'HISTORICAL INTEGRITY FAILED: Cancelling revision 2 wiped revision 1 allocated_quantity (got %)!', v_count;
  END IF;

  SELECT * INTO v_gp_rev1 FROM public.digital_gate_passes WHERE id = v_gp_rev1.id;
  IF v_gp_rev1.status <> 'Voided' OR v_gp_rev1.approval_revision <> 1 THEN
    RAISE EXCEPTION 'GATE PASS REVISION FAILED: Rev 1 gate pass not preserved as Voided.';
  END IF;

  SELECT count(*) INTO v_count
  FROM public.audit_logs
  WHERE action = 'GATE_PASS_VOIDED'
    AND new_values->>'gate_pass_number' = v_gp_rev1.gate_pass_number;
  IF v_count <> 1 THEN
    RAISE EXCEPTION 'AUDIT TEST FAILED: Expected GATE_PASS_VOIDED audit record for %.', v_gp_rev1.gate_pass_number;
  END IF;

  -- Now verify REJECTION of a reopened request ALSO preserves revision 1 allocated_quantity = 1
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_stock_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_stock_id::text, true);

  PERFORM public.stock_verify_equipment_request(
    v_req_rev_rej.id,
    jsonb_build_array(
      jsonb_build_object('request_line_id', v_line_rev_rej_kit, 'equipment_item_id', v_kit_item_2.id, 'allocated_quantity', 1, 'stock_record_verified', true)
    ),
    'Allocated Kit 2 on rev 1 before reopen/reject test'
  );

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_tech_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_tech_id::text, true);

  v_req_rev_rej := public.reopen_equipment_request_for_edit(v_req_rev_rej.id, 'Switching rev 2 to cables before finance reject');
  v_req_rev_rej := public.update_equipment_request_draft(
    v_req_rev_rej.id,
    'Rift Valley Link', 'Naivasha Hub', 'CTR-7701', 'Contract', 'New installation',
    NULL, 'Revision 2 cable allocation',
    jsonb_build_array(jsonb_build_object('equipment_type_id', v_type_qty_id, 'requested_quantity', 2)),
    true
  );

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_stock_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_stock_id::text, true);

  PERFORM public.stock_verify_equipment_request(
    v_req_rev_rej.id,
    jsonb_build_array(
      jsonb_build_object(
        'request_line_id', (SELECT id FROM public.equipment_request_lines WHERE request_id = v_req_rev_rej.id AND approval_revision = 2 LIMIT 1),
        'equipment_item_id', v_qty_item.id,
        'allocated_quantity', 2,
        'stock_record_verified', true
      )
    ),
    'Allocated 2 cables on rev 2'
  );

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_finance_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_finance_id::text, true);

  v_req_rev_rej := public.reject_equipment_request(v_req_rev_rej.id, 'Budget freeze on revision 2');

  EXECUTE 'RESET ROLE';
  SELECT allocated_quantity INTO v_count
  FROM public.equipment_request_lines
  WHERE request_id = v_req_rev_rej.id AND approval_revision = 2;
  IF v_count <> 0 THEN
    RAISE EXCEPTION 'REJECTION TEST FAILED: Active revision 2 allocated_quantity was not reset to 0.';
  END IF;

  SELECT allocated_quantity INTO v_count
  FROM public.equipment_request_lines
  WHERE request_id = v_req_rev_rej.id AND approval_revision = 1;
  IF v_count <> 1 THEN
    RAISE EXCEPTION 'HISTORICAL INTEGRITY FAILED: Rejecting revision 2 wiped revision 1 allocated_quantity (got %)!', v_count;
  END IF;

  -- Verify FK ON DELETE RESTRICT specifically (SQLSTATE 23503 foreign_key_violation)
  -- by temporarily entering workflow tx context as superuser inside rolled-back tx
  PERFORM tcems_private.enter_workflow_rpc('test_fk_restrict');
  BEGIN
    DELETE FROM public.equipment_request_lines WHERE id = v_line_rev_kit;
    PERFORM tcems_private.exit_workflow_rpc();
    RAISE EXCEPTION 'INTEGRITY TEST FAILED: Historical line with allocations was deleted despite ON DELETE RESTRICT!';
  EXCEPTION
    WHEN foreign_key_violation THEN
      PERFORM tcems_private.exit_workflow_rpc();
  END;

  -- --------------------------------------------------------------------------
  -- 8. Security Exit Verification, Collector Privacy, Extra JSON Sanitization,
  --    Duplicate Gate Pass Block, and Final Stock/Request/GatePass/Movement Checks
  -- --------------------------------------------------------------------------
  SELECT id INTO v_alloc_kit_id FROM public.equipment_request_allocations WHERE request_id = v_req1.id AND approval_revision = 1 AND tracking_mode = 'serialized';
  SELECT id INTO v_alloc_qty_id FROM public.equipment_request_allocations WHERE request_id = v_req1.id AND approval_revision = 1 AND tracking_mode = 'quantity';

  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_security_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_security_id::text, true);

  -- NULL p_verified_allocations MUST fail securely
  BEGIN
    PERFORM public.verify_gate_pass_exit(
      v_gp.id, 'Samuel Ochieng', 'NID-987654321', 'KDK 842Z', NULL, true, true, ''
    );
    RAISE EXCEPTION 'VALIDATION TEST FAILED: NULL p_verified_allocations was accepted!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%Physical count and serial verification checklist%' THEN RAISE; END IF;
  END;

  -- Deliberately inject arbitrary extra JSON keys into p_verified_allocations ->
  -- verify_gate_pass_exit MUST strip extra keys so sensitive data cannot leak!
  v_exit_result := public.verify_gate_pass_exit(
    v_gp.id,
    'Samuel Ochieng',
    'NID-987654321',
    'KDK 842Z',
    jsonb_build_array(
      jsonb_build_object(
        'allocation_id', v_alloc_kit_id,
        'verified_quantity', 1,
        'physical_verified', true,
        'serial_verified', true,
        'leaked_national_id', 'NID-987654321',
        'extra_secret', 'SHOULD_BE_STRIPPED'
      ),
      jsonb_build_object(
        'allocation_id', v_alloc_qty_id,
        'verified_quantity', 5,
        'physical_verified', true,
        'serial_verified', true,
        'arbitrary_payload', jsonb_build_object('id_copy', '987654321')
      )
    ),
    true,
    true,
    'All seals and serial numbers matched physical units at main gate.'
  );

  -- Privacy checks across gate_pass_verifications, request_approval_history, audit_logs, and notifications
  EXECUTE 'RESET ROLE';
  SELECT * INTO v_ver_row FROM public.gate_pass_verifications WHERE gate_pass_id = v_gp.id;
  IF v_ver_row.collector_id_number = 'NID-987654321' OR v_ver_row.collector_id_number NOT LIKE '%4321' THEN
    RAISE EXCEPTION 'PRIVACY TEST FAILED: gate_pass_verifications exposed unmasked collector ID (%).', v_ver_row.collector_id_number;
  END IF;

  IF v_ver_row.verified_allocations::text LIKE '%987654321%'
     OR v_ver_row.verified_allocations::text LIKE '%leaked_national_id%'
     OR v_ver_row.verified_allocations::text LIKE '%SHOULD_BE_STRIPPED%'
     OR v_ver_row.verified_allocations::text LIKE '%arbitrary_payload%' THEN
    RAISE EXCEPTION 'PRIVACY TEST FAILED: Arbitrary extra JSON properties leaked into gate_pass_verifications.verified_allocations: %', v_ver_row.verified_allocations::text;
  END IF;

  SELECT count(*) INTO v_extra_key_count
  FROM jsonb_array_elements(v_ver_row.verified_allocations) elem,
       LATERAL jsonb_object_keys(elem) k
  WHERE k NOT IN ('allocation_id', 'verified_quantity', 'physical_verified', 'serial_verified');
  IF v_extra_key_count <> 0 THEN
    RAISE EXCEPTION 'PRIVACY TEST FAILED: Unexpected keys remained in verified_allocations.';
  END IF;

  SELECT count(*) INTO v_count
  FROM public.request_approval_history
  WHERE request_id = v_req1.id AND notes LIKE '%987654321%';
  IF v_count <> 0 THEN
    RAISE EXCEPTION 'PRIVACY TEST FAILED: Full collector ID stored in request_approval_history!';
  END IF;

  SELECT count(*) INTO v_count
  FROM public.audit_logs
  WHERE (summary LIKE '%987654321%'
         OR COALESCE(previous_values::text, '') LIKE '%987654321%'
         OR COALESCE(new_values::text, '') LIKE '%987654321%');
  IF v_count <> 0 THEN
    RAISE EXCEPTION 'PRIVACY TEST FAILED: Full collector ID stored in audit_logs!';
  END IF;

  SELECT count(*) INTO v_count
  FROM public.notifications
  WHERE request_id = v_req1.id AND (message LIKE '%987654321%' OR title LIKE '%987654321%');
  IF v_count <> 0 THEN
    RAISE EXCEPTION 'PRIVACY TEST FAILED: Full collector ID stored in notifications!';
  END IF;

  -- Non-Security/non-Admin users CANNOT read public.security_collector_id_records
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_finance_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_finance_id::text, true);

  SELECT count(*) INTO v_count FROM public.security_collector_id_records;
  IF v_count <> 0 THEN
    RAISE EXCEPTION 'PRIVACY TEST FAILED: Finance Manager read restricted collector ID records!';
  END IF;

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_tech_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_tech_id::text, true);

  SELECT count(*) INTO v_count FROM public.security_collector_id_records;
  IF v_count <> 0 THEN
    RAISE EXCEPTION 'PRIVACY TEST FAILED: Requester/Technician read restricted collector ID records!';
  END IF;

  -- Security Officer & Administrator CAN read full collector ID in security_collector_id_records
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_security_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_security_id::text, true);

  SELECT count(*) INTO v_count
  FROM public.security_collector_id_records
  WHERE gate_pass_id = v_gp.id AND collector_id_number = 'NID-987654321';
  IF v_count <> 1 THEN
    RAISE EXCEPTION 'SECURITY TEST FAILED: Security Officer could not read full collector ID from restricted register.';
  END IF;

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_admin_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_admin_id::text, true);

  SELECT count(*) INTO v_count
  FROM public.security_collector_id_records
  WHERE gate_pass_id = v_gp.id AND collector_id_number = 'NID-987654321';
  IF v_count <> 1 THEN
    RAISE EXCEPTION 'SECURITY TEST FAILED: Administrator could not read full collector ID from restricted register.';
  END IF;

  -- Duplicate gate pass reuse MUST fail
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_security_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_security_id::text, true);

  BEGIN
    PERFORM public.verify_gate_pass_exit(
      v_gp.id,
      'Samuel Ochieng',
      'NID-987654321',
      'KDK 842Z',
      jsonb_build_array(
        jsonb_build_object('allocation_id', v_alloc_kit_id, 'verified_quantity', 1, 'physical_verified', true, 'serial_verified', true),
        jsonb_build_object('allocation_id', v_alloc_qty_id, 'verified_quantity', 5, 'physical_verified', true, 'serial_verified', true)
      ),
      true,
      true,
      'Duplicate attempt'
    );
    RAISE EXCEPTION 'SECURITY TEST FAILED: Reused an already Used gate pass!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%Duplicate gate pass blocked%' THEN RAISE; END IF;
  END;

  -- Final state assertions: serialized status, quantity balances, request status, gate pass status & stock movements
  EXECUTE 'RESET ROLE';

  SELECT * INTO v_check_kit FROM public.equipment_items WHERE id = v_kit_item.id;
  IF v_check_kit.status <> 'Released'
     OR v_check_kit.available_quantity <> 0
     OR v_check_kit.reserved_quantity <> 0
     OR v_check_kit.released_quantity <> 1 THEN
    RAISE EXCEPTION 'FINAL STATE FAILED (Serialized): Expected Released (0/0/1), got % (%/%/%).',
      v_check_kit.status, v_check_kit.available_quantity, v_check_kit.reserved_quantity, v_check_kit.released_quantity;
  END IF;

  SELECT * INTO v_check_item FROM public.equipment_items WHERE id = v_qty_item.id;
  IF v_check_item.status <> 'Available'
     OR v_check_item.quantity <> 20
     OR v_check_item.available_quantity <> 15
     OR v_check_item.reserved_quantity <> 0
     OR v_check_item.released_quantity <> 5 THEN
    RAISE EXCEPTION 'FINAL STATE FAILED (Quantity): Expected Available qty=20 avail=15 res=0 rel=5, got % (%/%/%/%).',
      v_check_item.status, v_check_item.quantity, v_check_item.available_quantity, v_check_item.reserved_quantity, v_check_item.released_quantity;
  END IF;

  SELECT * INTO v_req1 FROM public.equipment_requests WHERE id = v_req1.id;
  IF v_req1.status <> 'Released' OR v_req1.released_at IS NULL OR v_req1.security_verified_by <> v_security_id THEN
    RAISE EXCEPTION 'FINAL STATE FAILED (Request): Expected Released with security_verified_by, got %.', v_req1.status;
  END IF;

  SELECT * INTO v_gp FROM public.digital_gate_passes WHERE id = v_gp.id;
  IF v_gp.status <> 'Used' OR v_gp.used_at IS NULL OR v_gp.used_by <> v_security_id THEN
    RAISE EXCEPTION 'FINAL STATE FAILED (Gate Pass): Expected Used with used_by, got %.', v_gp.status;
  END IF;

  SELECT count(*) INTO v_count
  FROM public.stock_movements
  WHERE equipment_item_id = v_kit_item.id
    AND movement_type = 'REQUEST_RESERVED'
    AND new_status = 'Reserved';
  IF v_count <> 1 THEN
    RAISE EXCEPTION 'MOVEMENT LEDGER FAILED: Missing REQUEST_RESERVED movement for serialized kit.';
  END IF;

  SELECT count(*) INTO v_count
  FROM public.stock_movements
  WHERE equipment_item_id = v_kit_item.id
    AND movement_type = 'REQUEST_RELEASED'
    AND previous_status = 'Reserved'
    AND new_status = 'Released';
  IF v_count <> 1 THEN
    RAISE EXCEPTION 'MOVEMENT LEDGER FAILED: Missing REQUEST_RELEASED movement for serialized kit.';
  END IF;

  SELECT count(*) INTO v_count
  FROM public.stock_movements
  WHERE equipment_item_id = v_qty_item.id
    AND movement_type = 'PARTIAL_ALLOCATION'
    AND previous_status = 'Reserved'
    AND new_status = 'Released';
  IF v_count <> 1 THEN
    RAISE EXCEPTION 'MOVEMENT LEDGER FAILED: Missing Reserved -> Released PARTIAL_ALLOCATION movement for quantity batch.';
  END IF;

  RAISE NOTICE 'ALL HARDENED PHASE 2B SINGLE-SESSION SECURITY, INTEGRITY, REVISION, PRIVACY & WORKFLOW TESTS PASSED.';
END;
$$;

ROLLBACK;

-- ============================================================================
-- SEPARATE TWO-SESSION CONCURRENCY TEST PROCEDURE (psql / Dual SQL Sessions)
-- ============================================================================
-- Single-session DO blocks cannot race two concurrent transactions against the
-- same row locks. To verify true concurrent lock serialization (FOR UPDATE) on
-- serialized allocation and gate pass exit release, run the following steps
-- across TWO separate database sessions (Session A and Session B) against a
-- disposable staging/test database or clean up the test fixture afterward.
--
-- PROCEDURE 1: Concurrent Serialized Stock Reservation Race
-- ----------------------------------------------------------------------------
-- Setup (either session, committed temporarily for the 2-session race):
--   Identify or create two submitted requests (req_A, req_B) in status
--   'Pending Stock Verification' requesting the SAME serialized equipment_type,
--   and one Available serialized item (item_X) plus two Stock Controllers
--   (stock_1, stock_2).
--
-- [Session A]:
--   BEGIN;
--   SET LOCAL ROLE authenticated;
--   SELECT set_config('request.jwt.claims', json_build_object('sub', '<stock_1_uuid>', 'role', 'authenticated')::text, true);
--   SELECT set_config('request.jwt.claim.sub', '<stock_1_uuid>', true);
--   SELECT set_config('request.jwt.claim.role', 'authenticated', true);
--   SELECT public.stock_verify_equipment_request(
--     '<req_A_uuid>',
--     jsonb_build_array(jsonb_build_object(
--       'request_line_id', '<req_A_line_uuid>',
--       'equipment_item_id', '<item_X_uuid>',
--       'allocated_quantity', 1,
--       'stock_record_verified', true
--     )),
--     'Session A concurrent reservation'
--   );
--   -- PAUSE HERE before COMMIT! Session A now holds the FOR UPDATE lock on item_X.
--
-- [Session B] (while Session A transaction is still open):
--   BEGIN;
--   SET LOCAL ROLE authenticated;
--   SELECT set_config('request.jwt.claims', json_build_object('sub', '<stock_2_uuid>', 'role', 'authenticated')::text, true);
--   SELECT set_config('request.jwt.claim.sub', '<stock_2_uuid>', true);
--   SELECT set_config('request.jwt.claim.role', 'authenticated', true);
--   SELECT public.stock_verify_equipment_request(
--     '<req_B_uuid>',
--     jsonb_build_array(jsonb_build_object(
--       'request_line_id', '<req_B_line_uuid>',
--       'equipment_item_id', '<item_X_uuid>',
--       'allocated_quantity', 1,
--       'stock_record_verified', true
--     )),
--     'Session B competing reservation'
--   );
--   -- EXPECTED BEHAVIOR: Session B BLOCKS on equipment_items FOR UPDATE lock until Session A commits.
--
-- [Session A]:
--   COMMIT;
--
-- EXPECTED RESULT IN [Session B]:
--   Immediately unblocks and FAILS with:
--   ERROR: Duplicate allocation blocked: serialized asset <asset_id> is currently Reserved and unavailable.
--   Run ROLLBACK; in Session B.
--
-- PROCEDURE 2: Concurrent Digital Gate Pass Exit Release Race
-- ----------------------------------------------------------------------------
-- Given one Active Digital Gate Pass (gp_X) in 'Awaiting Security Verification':
-- [Session A]: Begin transaction as <security_1_uuid>, call verify_gate_pass_exit(gp_X, ...), PAUSE before COMMIT.
-- [Session B]: Begin transaction as <security_2_uuid>, call verify_gate_pass_exit(gp_X, ...).
--   EXPECTED BEHAVIOR: Session B BLOCKS on equipment_requests / digital_gate_passes FOR UPDATE lock.
-- [Session A]: COMMIT;
-- EXPECTED RESULT IN [Session B]:
--   Immediately unblocks and FAILS with:
--   ERROR: Duplicate gate pass blocked: Gate Pass <gate_pass_number> is already Used and cannot be reused.
--   Run ROLLBACK; in Session B.
-- ============================================================================
