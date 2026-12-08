-- ============================================================================
-- TCEMS Phase 4 - Reporting, Analytics, Management Intelligence & Enhanced
-- Audit Log Filtering SQL Verification Tests
-- ============================================================================
-- PREREQUISITE: Apply supabase/migrations/007_reporting_and_analytics.sql
-- and supabase/migrations/008_reporting_corrections.sql
-- (along with Phases 1, 2A, 2B & 3 migrations 001..006).
--
-- Executes inside a single rolled-back transaction (BEGIN; ... ROLLBACK;) so
-- zero test rows persist in your database.
-- ============================================================================

BEGIN;

DO $$
DECLARE
  -- Role & employee fixtures
  v_admin_id uuid := gen_random_uuid();
  v_md_id uuid := gen_random_uuid();
  v_finance_id uuid := gen_random_uuid();
  v_stock_id uuid := gen_random_uuid();
  v_security_id uuid := gen_random_uuid();
  v_tech_id uuid := gen_random_uuid();
  v_grw_req_id uuid := gen_random_uuid();
  v_other_req_id uuid := gen_random_uuid();
  v_deact_id uuid := gen_random_uuid();

  -- T-Connect departments
  v_dept_ops uuid;
  v_dept_com uuid;
  v_dept_fin uuid;
  v_dept_tech uuid;
  v_dept_grw uuid;

  -- Phase 2A catalog & stock fixtures
  v_cat_id uuid;
  v_type_kit_id uuid;
  v_type_qty_id uuid;
  v_kit_a public.equipment_items;
  v_kit_b public.equipment_items;
  v_qty_batch public.equipment_items;

  -- Phase 2B / Phase 3 workflow fixtures
  v_req_reopen public.equipment_requests;
  v_req_overdue public.equipment_requests;
  v_req_install public.equipment_requests;
  v_req_realloc public.equipment_requests;

  v_gp_reopen public.digital_gate_passes;
  v_gp_overdue public.digital_gate_passes;
  v_gp_install public.digital_gate_passes;
  v_gp_realloc public.digital_gate_passes;

  v_alloc_reopen_qty uuid;
  v_alloc_overdue_kit uuid;
  v_alloc_overdue_qty uuid;
  v_alloc_install_kit uuid;
  v_alloc_install_qty uuid;
  v_alloc_realloc_kit uuid;

  v_ret_partial public.equipment_returns;
  v_ret_realloc public.equipment_returns;
  v_ret_p_item_kit uuid;
  v_ret_p_item_qty uuid;
  v_ret_r_item_kit uuid;

  -- Phase 4 JSON outputs & counters
  v_dash jsonb;
  v_intel jsonb;
  v_rep jsonb;
  v_audit jsonb;
  v_inv jsonb;
  v_bucket_sum integer;
  v_db_total_units integer;
  v_cbl_requested integer;
  v_cnt integer;
  v_dept_total_count integer;
  v_dept_row jsonb;
  v_rep_p2 jsonb;
  v_report_key text;
  v_transactional_reports text[] := ARRAY[
    'inventory_stock',
    'equipment_movement',
    'requests_approvals',
    'gate_pass_security',
    'returns_discrepancies',
    'installation_activation',
    'outstanding_overdue',
    'faulty_maintenance',
    'employee_activity_audit'
  ];
BEGIN
  -- --------------------------------------------------------------------------
  -- 0. Department & Employee Fixtures (strictly isolated in rolled-back tx)
  -- --------------------------------------------------------------------------
  PERFORM set_config('request.jwt.claims', '{}', true);
  PERFORM set_config('request.jwt.claim.sub', '', true);
  PERFORM set_config('request.jwt.claim.role', '', true);

  SELECT id INTO v_dept_ops FROM public.departments WHERE code = 'OPS' AND is_active = true LIMIT 1;
  IF v_dept_ops IS NULL THEN
    INSERT INTO public.departments (code, name, description, cost_center, can_request_equipment, is_active)
    VALUES ('OPS-P4', 'Operations (Phase 4 Fixture)', 'Isolated Operations fixture', 'CC-OPS-P4', true, true)
    RETURNING id INTO v_dept_ops;
  END IF;

  SELECT id INTO v_dept_com FROM public.departments WHERE code = 'COM' AND is_active = true AND can_request_equipment = true LIMIT 1;
  IF v_dept_com IS NULL THEN
    INSERT INTO public.departments (code, name, description, cost_center, can_request_equipment, is_active)
    VALUES ('COM-P4', 'Commercial (Phase 4 Fixture)', 'Isolated Commercial fixture', 'CC-COM-P4', true, true)
    RETURNING id INTO v_dept_com;
  END IF;

  SELECT id INTO v_dept_fin FROM public.departments WHERE code = 'FIN' AND is_active = true LIMIT 1;
  IF v_dept_fin IS NULL THEN
    INSERT INTO public.departments (code, name, description, cost_center, can_request_equipment, is_active)
    VALUES ('FIN-P4', 'Finance (Phase 4 Fixture)', 'Isolated Finance fixture', 'CC-FIN-P4', true, true)
    RETURNING id INTO v_dept_fin;
  END IF;

  SELECT id INTO v_dept_tech FROM public.departments WHERE code = 'TECH' AND is_active = true AND can_request_equipment = true LIMIT 1;
  IF v_dept_tech IS NULL THEN
    INSERT INTO public.departments (code, name, description, cost_center, can_request_equipment, is_active)
    VALUES ('TECH-P4', 'Tech (Phase 4 Fixture)', 'Isolated Tech fixture', 'CC-TECH-P4', true, true)
    RETURNING id INTO v_dept_tech;
  END IF;

  SELECT id INTO v_dept_grw FROM public.departments WHERE code = 'GRW' AND is_active = true AND can_request_equipment = true LIMIT 1;
  IF v_dept_grw IS NULL THEN
    INSERT INTO public.departments (code, name, description, cost_center, can_request_equipment, is_active)
    VALUES ('GRW-P4', 'Growth (Phase 4 Fixture)', 'Isolated Growth fixture', 'CC-GRW-P4', true, true)
    RETURNING id INTO v_dept_grw;
  END IF;

  INSERT INTO auth.users (id, instance_id, aud, role, email, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
  VALUES
    (v_admin_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'p4-admin@tconnect.local', '{}'::jsonb, '{}'::jsonb, now(), now()),
    (v_md_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'p4-md@tconnect.local', '{}'::jsonb, '{}'::jsonb, now(), now()),
    (v_finance_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'p4-fin@tconnect.local', '{}'::jsonb, '{}'::jsonb, now(), now()),
    (v_stock_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'p4-stk@tconnect.local', '{}'::jsonb, '{}'::jsonb, now(), now()),
    (v_security_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'p4-sec@tconnect.local', '{}'::jsonb, '{}'::jsonb, now(), now()),
    (v_tech_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'p4-tech@tconnect.local', '{}'::jsonb, '{}'::jsonb, now(), now()),
    (v_grw_req_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'p4-grw@tconnect.local', '{}'::jsonb, '{}'::jsonb, now(), now()),
    (v_other_req_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'p4-com@tconnect.local', '{}'::jsonb, '{}'::jsonb, now(), now()),
    (v_deact_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'p4-deact@tconnect.local', '{}'::jsonb, '{}'::jsonb, now(), now());

  INSERT INTO public.employees (id, employee_code, email, full_name, job_title, role, department_id, status, phone)
  VALUES
    (v_admin_id, 'P4-ADM-1', 'p4-admin@tconnect.local', 'Phase4 Admin', 'Systems Administrator', 'Administrator', v_dept_ops, 'active', '+254740000001'),
    (v_md_id, 'P4-MD-1', 'p4-md@tconnect.local', 'Phase4 MD', 'Managing Director', 'Managing Director', v_dept_com, 'active', '+254740000002'),
    (v_finance_id, 'P4-FIN-1', 'p4-fin@tconnect.local', 'Phase4 Finance', 'Finance Manager', 'Finance Manager', v_dept_fin, 'active', '+254740000003'),
    (v_stock_id, 'P4-STK-1', 'p4-stk@tconnect.local', 'Phase4 Stock', 'Warehouse Controller', 'Stock Controller', v_dept_ops, 'active', '+254740000004'),
    (v_security_id, 'P4-SEC-1', 'p4-sec@tconnect.local', 'Phase4 Security', 'Gate Security Officer', 'Security Officer', v_dept_ops, 'active', '+254740000005'),
    (v_tech_id, 'P4-TCH-1', 'p4-tech@tconnect.local', 'Phase4 Technician', 'Field Engineer', 'Technician', v_dept_tech, 'active', '+254740000006'),
    (v_grw_req_id, 'P4-GRW-1', 'p4-grw@tconnect.local', 'Phase4 Growth Req', 'Growth Specialist', 'Requester', v_dept_grw, 'active', '+254740000007'),
    (v_other_req_id, 'P4-COM-1', 'p4-com@tconnect.local', 'Phase4 Com Req', 'Commercial Lead', 'Requester', v_dept_com, 'active', '+254740000008'),
    (v_deact_id, 'P4-OFF-1', 'p4-deact@tconnect.local', 'Phase4 Deactivated', 'Former Staff', 'Stock Controller', v_dept_ops, 'deactivated', '+254740000009');

  -- --------------------------------------------------------------------------
  -- 1. Empty / Future-Filtered Dataset & Invalid Date Range Edge Cases
  -- --------------------------------------------------------------------------
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_admin_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_admin_id::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

  -- Invalid date range (start > end) must fail cleanly
  BEGIN
    PERFORM public.get_phase4_management_dashboard(CURRENT_DATE, CURRENT_DATE - 1, NULL);
    RAISE EXCEPTION 'VALIDATION TEST FAILED: Dashboard allowed start date after end date!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%Invalid date range%' THEN RAISE; END IF;
  END;

  BEGIN
    PERFORM public.get_phase4_management_intelligence(CURRENT_DATE, CURRENT_DATE - 1, NULL);
    RAISE EXCEPTION 'VALIDATION TEST FAILED: Intelligence allowed start date after end date!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%Invalid date range%' THEN RAISE; END IF;
  END;

  BEGIN
    PERFORM public.get_phase4_report_data(
      'requests_approvals',
      jsonb_build_object('date_from', CURRENT_DATE::text, 'date_to', (CURRENT_DATE - 1)::text)
    );
    RAISE EXCEPTION 'VALIDATION TEST FAILED: Report RPC allowed start date after end date!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%Invalid date range%' THEN RAISE; END IF;
  END;

  BEGIN
    PERFORM public.search_audit_logs_phase4(
      jsonb_build_object('date_from', CURRENT_DATE::text, 'date_to', (CURRENT_DATE - 1)::text)
    );
    RAISE EXCEPTION 'VALIDATION TEST FAILED: Audit search allowed start date after end date!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%Invalid date range%' THEN RAISE; END IF;
  END;

  -- Future date window returning empty datasets (verifies zero-division safety)
  v_dash := public.get_phase4_management_dashboard(CURRENT_DATE + 30, CURRENT_DATE + 60, NULL);
  IF v_dash IS NULL
     OR (v_dash->'requests'->>'total_requests')::integer IS DISTINCT FROM 0
     OR (v_dash->'returns'->>'total_returns')::integer IS DISTINCT FROM 0
     OR (v_dash->'installations'->>'activation_rate_pct')::numeric IS DISTINCT FROM 0 THEN
    RAISE EXCEPTION 'EMPTY DATASET FAILED on dashboard: %', v_dash::text;
  END IF;

  v_intel := public.get_phase4_management_intelligence(CURRENT_DATE + 30, CURRENT_DATE + 60, NULL);
  IF v_intel IS NULL
     OR (v_intel->'return_compliance'->>'compliance_rate_pct')::numeric IS DISTINCT FROM 100
     OR (v_intel->'installation_performance'->>'activation_completion_rate_pct')::numeric IS DISTINCT FROM 0 THEN
    RAISE EXCEPTION 'EMPTY DATASET FAILED on intelligence: %', v_intel::text;
  END IF;

  FOREACH v_report_key IN ARRAY v_transactional_reports
  LOOP
    v_rep := public.get_phase4_report_data(
      v_report_key,
      jsonb_build_object('date_from', (CURRENT_DATE + 30)::text, 'date_to', (CURRENT_DATE + 60)::text)
    );
    IF v_rep IS NULL
       OR (v_rep->'pagination'->>'total_count')::integer IS DISTINCT FROM 0
       OR jsonb_array_length(v_rep->'rows') IS DISTINCT FROM 0 THEN
      RAISE EXCEPTION 'EMPTY REPORT FAILED for %: %', v_report_key, v_rep::text;
    END IF;
  END LOOP;

  -- departmental_usage intentionally lists all departments with zeroed metrics in an empty reporting window
  EXECUTE 'RESET ROLE';
  SELECT COUNT(*)::integer INTO v_dept_total_count FROM public.departments;
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_admin_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_admin_id::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

  v_rep := public.get_phase4_report_data(
    'departmental_usage',
    jsonb_build_object('date_from', (CURRENT_DATE + 30)::text, 'date_to', (CURRENT_DATE + 60)::text, 'page_size', 500)
  );
  IF v_rep IS NULL
     OR (v_rep->'pagination'->>'total_count')::integer IS DISTINCT FROM v_dept_total_count
     OR (v_rep->'summary'->>'total_departments')::integer IS DISTINCT FROM v_dept_total_count
     OR jsonb_array_length(v_rep->'rows') IS DISTINCT FROM v_dept_total_count
     OR (v_rep->'summary'->>'total_requests')::integer IS DISTINCT FROM 0
     OR (v_rep->'summary'->>'total_released_outstanding_units')::integer IS DISTINCT FROM 0
     OR (v_rep->'summary'->>'total_installed_units')::integer IS DISTINCT FROM 0
     OR (v_rep->'summary'->>'total_returned_units')::integer IS DISTINCT FROM 0
     OR (v_rep->'summary'->>'total_overdue_allocations')::integer IS DISTINCT FROM 0 THEN
    RAISE EXCEPTION 'EMPTY DEPARTMENTAL USAGE SUMMARY FAILED (expected % departments with zero metrics): %', v_dept_total_count, v_rep::text;
  END IF;

  FOR v_dept_row IN SELECT value FROM jsonb_array_elements(v_rep->'rows')
  LOOP
    IF (v_dept_row->>'total_requests')::integer IS DISTINCT FROM 0
       OR (v_dept_row->>'approved_requests')::integer IS DISTINCT FROM 0
       OR (v_dept_row->>'released_requests')::integer IS DISTINCT FROM 0
       OR (v_dept_row->>'rejected_or_cancelled_requests')::integer IS DISTINCT FROM 0
       OR (v_dept_row->>'active_allocations_count')::integer IS DISTINCT FROM 0
       OR (v_dept_row->>'released_outstanding_units')::integer IS DISTINCT FROM 0
       OR (v_dept_row->>'installed_active_units')::integer IS DISTINCT FROM 0
       OR (v_dept_row->>'pending_return_units')::integer IS DISTINCT FROM 0
       OR (v_dept_row->>'returned_units')::integer IS DISTINCT FROM 0
       OR (v_dept_row->>'overdue_allocations_count')::integer IS DISTINCT FROM 0
       OR (v_dept_row->>'completed_returns_count')::integer IS DISTINCT FROM 0 THEN
      RAISE EXCEPTION 'EMPTY DEPARTMENTAL USAGE ROW NON-ZERO METRIC: %', v_dept_row::text;
    END IF;
  END LOOP;

  -- Verify departmental_usage department_id filter, empty search filter, and pagination during empty period
  v_rep := public.get_phase4_report_data(
    'departmental_usage',
    jsonb_build_object('date_from', (CURRENT_DATE + 30)::text, 'date_to', (CURRENT_DATE + 60)::text, 'department_id', v_dept_tech::text)
  );
  IF (v_rep->'pagination'->>'total_count')::integer IS DISTINCT FROM 1
     OR (v_rep->'summary'->>'total_departments')::integer IS DISTINCT FROM 1
     OR jsonb_array_length(v_rep->'rows') IS DISTINCT FROM 1
     OR (v_rep->'rows'->0->>'id')::uuid IS DISTINCT FROM v_dept_tech
     OR (v_rep->'rows'->0->>'total_requests')::integer IS DISTINCT FROM 0 THEN
    RAISE EXCEPTION 'DEPARTMENTAL USAGE DEPT FILTER FAILED: %', v_rep::text;
  END IF;

  v_rep := public.get_phase4_report_data(
    'departmental_usage',
    jsonb_build_object('date_from', (CURRENT_DATE + 30)::text, 'date_to', (CURRENT_DATE + 60)::text, 'search', 'NONEXISTENT-DEPT-P4-XYZ')
  );
  IF (v_rep->'pagination'->>'total_count')::integer IS DISTINCT FROM 0
     OR (v_rep->'summary'->>'total_departments')::integer IS DISTINCT FROM 0
     OR jsonb_array_length(v_rep->'rows') IS DISTINCT FROM 0 THEN
    RAISE EXCEPTION 'DEPARTMENTAL USAGE EMPTY SEARCH FAILED: %', v_rep::text;
  END IF;

  IF v_dept_total_count >= 3 THEN
    v_rep := public.get_phase4_report_data(
      'departmental_usage',
      jsonb_build_object('date_from', (CURRENT_DATE + 30)::text, 'date_to', (CURRENT_DATE + 60)::text, 'page', 1, 'page_size', 2, 'sort_by', 'department_name', 'sort_dir', 'asc')
    );
    v_rep_p2 := public.get_phase4_report_data(
      'departmental_usage',
      jsonb_build_object('date_from', (CURRENT_DATE + 30)::text, 'date_to', (CURRENT_DATE + 60)::text, 'page', 2, 'page_size', 2, 'sort_by', 'department_name', 'sort_dir', 'asc')
    );
    IF (v_rep->'pagination'->>'total_count')::integer IS DISTINCT FROM v_dept_total_count
       OR (v_rep->'pagination'->>'total_pages')::integer IS DISTINCT FROM CEIL(v_dept_total_count::numeric / 2)::integer
       OR jsonb_array_length(v_rep->'rows') IS DISTINCT FROM 2
       OR jsonb_array_length(v_rep_p2->'rows') < 1
       OR (v_rep->'rows'->0->>'id')::uuid = (v_rep_p2->'rows'->0->>'id')::uuid THEN
      RAISE EXCEPTION 'DEPARTMENTAL USAGE PAGINATION FAILED: p1=% p2=%', v_rep::text, v_rep_p2::text;
    END IF;
  END IF;

  -- --------------------------------------------------------------------------
  -- 2. Seed Multi-Phase Operational Fixtures Using Authentic RPCs
  -- --------------------------------------------------------------------------
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_stock_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_stock_id::text, true);

  INSERT INTO public.equipment_categories (code, name, description)
  VALUES ('P4-CAT', 'Phase 4 Analytics Category', 'Isolated Phase 4 test category')
  RETURNING id INTO v_cat_id;

  INSERT INTO public.equipment_types (
    category_id, sku_code, name, manufacturer, model, tracking_mode,
    requires_kit_serial, requires_ut_id, requires_router_serial
  ) VALUES
    (v_cat_id, 'P4-KIT', 'Starlink Enterprise Kit P4', 'SpaceX', 'UT-ENT-P4', 'serialized', true, true, true),
    (v_cat_id, 'P4-CBL', 'Armored Fiber Patch 50m P4', 'Ubiquiti', 'U-FBR-50M', 'quantity', false, false, false);

  SELECT id INTO v_type_kit_id FROM public.equipment_types WHERE sku_code = 'P4-KIT';
  SELECT id INTO v_type_qty_id FROM public.equipment_types WHERE sku_code = 'P4-CBL';

  v_kit_a := public.receive_equipment_stock(
    v_type_kit_id, 'New', 'Bay P4-1', CURRENT_DATE, 1, 'Available',
    'KIT-P4-101', 'UT-P4-101', 'RTR-P4-101', 'Phase 4 Kit A'
  );
  v_kit_b := public.receive_equipment_stock(
    v_type_kit_id, 'New', 'Bay P4-2', CURRENT_DATE, 1, 'Available',
    'KIT-P4-102', 'UT-P4-102', 'RTR-P4-102', 'Phase 4 Kit B (Realloc)'
  );
  v_qty_batch := public.receive_equipment_stock(
    v_type_qty_id, 'New', 'Bin P4-C', CURRENT_DATE, 12, 'Available',
    NULL, NULL, NULL, 'Phase 4 Cable Batch'
  );

  -- A) Reopened Request Fixture (v_req_reopen):
  --    Revision 1 requests 2 cables -> Stock verifies -> Reopened -> Revision 2 requests 3 cables -> Released.
  --    Ensures revision 1 lines (2 units) are NEVER double-counted with revision 2 (3 units)!
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_grw_req_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_grw_req_id::text, true);

  v_req_reopen := public.create_equipment_request(
    'Savannah Telecom', 'Westlands Hub', 'TRL-P4-001', 'Trial', 'Trial/Demo',
    CURRENT_DATE + 10, 'Initial revision 1 requesting 2 cables',
    jsonb_build_array(jsonb_build_object('equipment_type_id', v_type_qty_id, 'requested_quantity', 2)),
    true
  );

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_stock_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_stock_id::text, true);

  PERFORM public.stock_verify_equipment_request(
    v_req_reopen.id,
    jsonb_build_array(
      jsonb_build_object(
        'request_line_id', (SELECT id FROM public.equipment_request_lines WHERE request_id = v_req_reopen.id AND approval_revision = 1 LIMIT 1),
        'equipment_item_id', v_qty_batch.id,
        'allocated_quantity', 2,
        'stock_record_verified', true
      )
    ),
    'Rev 1 verified 2 cables'
  );

  -- Reopen as requester & update revision 2 to 3 cables
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_grw_req_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_grw_req_id::text, true);

  v_req_reopen := public.reopen_equipment_request_for_edit(v_req_reopen.id, 'Need 3 cables instead of 2');
  v_req_reopen := public.update_equipment_request_draft(
    v_req_reopen.id,
    'Savannah Telecom', 'Westlands Hub', 'TRL-P4-001', 'Trial', 'Trial/Demo',
    CURRENT_DATE + 10, 'Revision 2 requesting 3 cables',
    jsonb_build_array(jsonb_build_object('equipment_type_id', v_type_qty_id, 'requested_quantity', 3)),
    true
  );

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_stock_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_stock_id::text, true);
  PERFORM public.stock_verify_equipment_request(
    v_req_reopen.id,
    jsonb_build_array(
      jsonb_build_object(
        'request_line_id', (SELECT id FROM public.equipment_request_lines WHERE request_id = v_req_reopen.id AND approval_revision = 2 LIMIT 1),
        'equipment_item_id', v_qty_batch.id,
        'allocated_quantity', 3,
        'stock_record_verified', true
      )
    ),
    'Rev 2 verified 3 cables'
  );

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_finance_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_finance_id::text, true);
  PERFORM public.finance_approve_equipment_request(v_req_reopen.id, 'Approved rev 2');

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_md_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_md_id::text, true);
  PERFORM public.md_approve_equipment_request(v_req_reopen.id, 'MD approved rev 2');

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_security_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_security_id::text, true);
  SELECT * INTO v_gp_reopen FROM public.digital_gate_passes WHERE request_id = v_req_reopen.id AND status = 'Active';
  SELECT id INTO v_alloc_reopen_qty FROM public.equipment_request_allocations WHERE request_id = v_req_reopen.id AND approval_revision = 2 LIMIT 1;
  IF v_gp_reopen IS NULL OR v_alloc_reopen_qty IS NULL THEN
    RAISE EXCEPTION 'FIXTURE SETUP FAILED: Missing gate pass or allocation for v_req_reopen rev 2.';
  END IF;

  PERFORM public.verify_gate_pass_exit(
    v_gp_reopen.id, 'Samwel Mwangi', 'NID-99887766', 'KDP 401A',
    jsonb_build_array(jsonb_build_object('allocation_id', v_alloc_reopen_qty, 'verified_quantity', 3, 'physical_verified', true, 'serial_verified', true)),
    true, true, 'Exit rev 2'
  );

  -- B) Overdue + Partial Return + Partitioned Faulty/Maintenance Fixture (v_req_overdue by v_other_req_id in COM)
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_other_req_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_other_req_id::text, true);

  v_req_overdue := public.create_equipment_request(
    'Coastal Port Ltd', 'Lamu Berths', 'TRL-P4-002', 'Trial', 'Trial/Demo',
    CURRENT_DATE - 4, 'Overdue trial with partial return and discrepancy',
    jsonb_build_array(
      jsonb_build_object('equipment_type_id', v_type_kit_id, 'requested_quantity', 1),
      jsonb_build_object('equipment_type_id', v_type_qty_id, 'requested_quantity', 4)
    ),
    true
  );

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_stock_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_stock_id::text, true);
  PERFORM public.stock_verify_equipment_request(
    v_req_overdue.id,
    jsonb_build_array(
      jsonb_build_object('request_line_id', (SELECT id FROM public.equipment_request_lines WHERE request_id = v_req_overdue.id AND equipment_type_id = v_type_kit_id), 'equipment_item_id', v_kit_a.id, 'allocated_quantity', 1, 'stock_record_verified', true),
      jsonb_build_object('request_line_id', (SELECT id FROM public.equipment_request_lines WHERE request_id = v_req_overdue.id AND equipment_type_id = v_type_qty_id), 'equipment_item_id', v_qty_batch.id, 'allocated_quantity', 4, 'stock_record_verified', true)
    ),
    'Verified overdue trial'
  );

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_finance_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_finance_id::text, true);
  PERFORM public.finance_approve_equipment_request(v_req_overdue.id, 'Approved');

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_md_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_md_id::text, true);
  PERFORM public.md_approve_equipment_request(v_req_overdue.id, 'Approved');

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_security_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_security_id::text, true);
  SELECT * INTO v_gp_overdue FROM public.digital_gate_passes WHERE request_id = v_req_overdue.id AND status = 'Active';
  SELECT id INTO v_alloc_overdue_kit FROM public.equipment_request_allocations WHERE request_id = v_req_overdue.id AND equipment_item_id = v_kit_a.id;
  SELECT id INTO v_alloc_overdue_qty FROM public.equipment_request_allocations WHERE request_id = v_req_overdue.id AND equipment_item_id = v_qty_batch.id;

  PERFORM public.verify_gate_pass_exit(
    v_gp_overdue.id, 'Mercy Achieng', 'NID-77665544', 'KDP 402B',
    jsonb_build_array(
      jsonb_build_object('allocation_id', v_alloc_overdue_kit, 'verified_quantity', 1, 'physical_verified', true, 'serial_verified', true),
      jsonb_build_object('allocation_id', v_alloc_overdue_qty, 'verified_quantity', 4, 'physical_verified', true, 'serial_verified', true)
    ),
    true, true, 'Exit overdue trial'
  );

  -- Partial return with security shortfall + maintenance/faulty partition
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_other_req_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_other_req_id::text, true);
  v_ret_partial := public.initiate_equipment_return(
    v_req_overdue.id, 'Partial return of damaged kit and 2 cables', 'Mercy Achieng', '+254740000008', 'Initial field recovery',
      jsonb_build_array(
      jsonb_build_object('allocation_id', v_alloc_overdue_kit, 'source_state', 'Released', 'returned_quantity', 1, 'reported_condition', 'Damaged'),
      jsonb_build_object('allocation_id', v_alloc_overdue_qty, 'source_state', 'Released', 'returned_quantity', 2, 'reported_condition', 'Fair')
    )
  );
  SELECT id INTO v_ret_p_item_kit FROM public.equipment_return_items WHERE return_id = v_ret_partial.id AND equipment_item_id = v_kit_a.id;
  SELECT id INTO v_ret_p_item_qty FROM public.equipment_return_items WHERE return_id = v_ret_partial.id AND equipment_item_id = v_qty_batch.id;

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_security_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_security_id::text, true);
  PERFORM public.verify_equipment_return_security(
    v_ret_partial.id, 'Mercy Achieng', 'RET-88776655', 'KDP 402B',
    jsonb_build_array(
      jsonb_build_object('return_item_id', v_ret_p_item_kit, 'received_quantity', 1, 'physical_verified', true, 'serial_verified', true),
      jsonb_build_object('return_item_id', v_ret_p_item_qty, 'received_quantity', 1, 'physical_verified', true, 'serial_verified', true)
    ),
    true, 'Received kit_a and 1 cable (1 cable missing)'
  );

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_stock_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_stock_id::text, true);
  PERFORM public.confirm_equipment_return_receipt(
    v_ret_partial.id,
    jsonb_build_array(
      jsonb_build_object('return_item_id', v_ret_p_item_kit, 'available_qty', 0, 'under_maintenance_qty', 1, 'faulty_qty', 0, 'maintenance_condition', 'Damaged', 'maintenance_location', 'Maint P4'),
      jsonb_build_object('return_item_id', v_ret_p_item_qty, 'available_qty', 0, 'under_maintenance_qty', 0, 'faulty_qty', 1, 'faulty_condition', 'Damaged', 'faulty_location', 'Quarantine P4')
    ),
    'Segregated kit_a to Under Maintenance and 1 cable to Faulty'
  );

  -- C) Installation + Clean Return + Serialized Reallocation Fixture (v_kit_b used twice!)
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_tech_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_tech_id::text, true);
  v_req_install := public.create_equipment_request(
    'Alpine Coffee Co', 'Nyeri Roastery', 'CTR-P4-003', 'Contract', 'New installation',
    NULL, 'Permanent site deployment',
    jsonb_build_array(
      jsonb_build_object('equipment_type_id', v_type_kit_id, 'requested_quantity', 1),
      jsonb_build_object('equipment_type_id', v_type_qty_id, 'requested_quantity', 2)
    ),
    true
  );

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_stock_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_stock_id::text, true);
  PERFORM public.stock_verify_equipment_request(
    v_req_install.id,
    jsonb_build_array(
      jsonb_build_object('request_line_id', (SELECT id FROM public.equipment_request_lines WHERE request_id = v_req_install.id AND equipment_type_id = v_type_kit_id), 'equipment_item_id', v_kit_b.id, 'allocated_quantity', 1, 'stock_record_verified', true),
      jsonb_build_object('request_line_id', (SELECT id FROM public.equipment_request_lines WHERE request_id = v_req_install.id AND equipment_type_id = v_type_qty_id), 'equipment_item_id', v_qty_batch.id, 'allocated_quantity', 2, 'stock_record_verified', true)
    ),
    'Verified permanent installation'
  );

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_finance_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_finance_id::text, true);
  PERFORM public.finance_approve_equipment_request(v_req_install.id, 'Approved');

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_md_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_md_id::text, true);
  PERFORM public.md_approve_equipment_request(v_req_install.id, 'Approved');

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_security_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_security_id::text, true);
  SELECT * INTO v_gp_install FROM public.digital_gate_passes WHERE request_id = v_req_install.id AND status = 'Active';
  SELECT id INTO v_alloc_install_kit FROM public.equipment_request_allocations WHERE request_id = v_req_install.id AND equipment_item_id = v_kit_b.id;
  SELECT id INTO v_alloc_install_qty FROM public.equipment_request_allocations WHERE request_id = v_req_install.id AND equipment_item_id = v_qty_batch.id;

  PERFORM public.verify_gate_pass_exit(
    v_gp_install.id, 'Phase4 Technician', 'NID-44332211', 'KDP 403C',
    jsonb_build_array(
      jsonb_build_object('allocation_id', v_alloc_install_kit, 'verified_quantity', 1, 'physical_verified', true, 'serial_verified', true),
      jsonb_build_object('allocation_id', v_alloc_install_qty, 'verified_quantity', 2, 'physical_verified', true, 'serial_verified', true)
    ),
    true, true, 'Exit permanent site'
  );

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_tech_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_tech_id::text, true);
  PERFORM public.record_equipment_installation(
    v_req_install.id, CURRENT_DATE, CURRENT_DATE, 'Nyeri Roastery Roof', 'Completed & Activated',
    'Commissioned kit_b and 2 fiber cables', true,
    jsonb_build_array(
      jsonb_build_object('allocation_id', v_alloc_install_kit, 'installed_quantity', 1),
      jsonb_build_object('allocation_id', v_alloc_install_qty, 'installed_quantity', 2)
    )
  );

  -- Decommission & cleanly return v_kit_b, then reallocate v_kit_b on v_req_realloc!
  v_ret_realloc := public.initiate_equipment_return(
    v_req_install.id, 'Site swapped to newer terminal', 'Phase4 Technician', '+254740000006', 'Clean recovery',
    jsonb_build_array(jsonb_build_object('allocation_id', v_alloc_install_kit, 'source_state', 'Installed', 'returned_quantity', 1, 'reported_condition', 'Good'))
  );
  SELECT id INTO v_ret_r_item_kit FROM public.equipment_return_items WHERE return_id = v_ret_realloc.id;

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_security_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_security_id::text, true);
  PERFORM public.verify_equipment_return_security(
    v_ret_realloc.id, 'Phase4 Technician', 'RET-11223344', 'KDP 403C',
    jsonb_build_array(jsonb_build_object('return_item_id', v_ret_r_item_kit, 'received_quantity', 1, 'physical_verified', true, 'serial_verified', true)),
    true, 'Clean kit_b recovered'
  );

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_stock_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_stock_id::text, true);
  PERFORM public.confirm_equipment_return_receipt(
    v_ret_realloc.id,
    jsonb_build_array(jsonb_build_object('return_item_id', v_ret_r_item_kit, 'available_qty', 1, 'under_maintenance_qty', 0, 'faulty_qty', 0, 'available_condition', 'Good', 'available_location', 'Bay P4-2')),
    'Kit B tested and returned to Bay P4-2'
  );

  -- Reallocate v_kit_b to v_grw_req_id
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_grw_req_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_grw_req_id::text, true);
  v_req_realloc := public.create_equipment_request(
    'Nairobi CoWork', 'Kilimani Annex', 'TRL-P4-004', 'Trial', 'Trial/Demo',
    CURRENT_DATE + 12, 'Reallocating recovered kit_b',
    jsonb_build_array(jsonb_build_object('equipment_type_id', v_type_kit_id, 'requested_quantity', 1)),
    true
  );

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_stock_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_stock_id::text, true);
  PERFORM public.stock_verify_equipment_request(
    v_req_realloc.id,
    jsonb_build_array(jsonb_build_object(
      'request_line_id', (SELECT id FROM public.equipment_request_lines WHERE request_id = v_req_realloc.id AND approval_revision = 1 LIMIT 1),
      'equipment_item_id', v_kit_b.id,
      'allocated_quantity', 1,
      'stock_record_verified', true
    )),
    'Reallocated kit_b'
  );

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_finance_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_finance_id::text, true);
  PERFORM public.finance_approve_equipment_request(v_req_realloc.id, 'Approved');

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_md_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_md_id::text, true);
  PERFORM public.md_approve_equipment_request(v_req_realloc.id, 'Approved');

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_security_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_security_id::text, true);
  SELECT * INTO v_gp_realloc FROM public.digital_gate_passes WHERE request_id = v_req_realloc.id AND status = 'Active';
  SELECT id INTO v_alloc_realloc_kit FROM public.equipment_request_allocations WHERE request_id = v_req_realloc.id AND equipment_item_id = v_kit_b.id;

  PERFORM public.verify_gate_pass_exit(
    v_gp_realloc.id, 'Samwel Mwangi', 'NID-99887766', 'KDP 401A',
    jsonb_build_array(jsonb_build_object('allocation_id', v_alloc_realloc_kit, 'verified_quantity', 1, 'physical_verified', true, 'serial_verified', true)),
    true, true, 'Exit reallocated kit_b'
  );

  -- Ground-truth unit count directly from equipment_items
  EXECUTE 'RESET ROLE';
  SELECT COALESCE(SUM(quantity), 0) INTO v_db_total_units FROM public.equipment_items;

  -- --------------------------------------------------------------------------
  -- 3. Unauthenticated, Deactivated & Strict RBAC Matrix Verification
  -- --------------------------------------------------------------------------
  EXECUTE 'SET LOCAL ROLE authenticated';

  -- Unauthenticated (no JWT sub) blocked
  PERFORM set_config('request.jwt.claims', '{}', true);
  PERFORM set_config('request.jwt.claim.sub', '', true);
  PERFORM set_config('request.jwt.claim.role', '', true);

  BEGIN
    PERFORM public.get_phase4_management_dashboard(NULL, NULL, NULL);
    RAISE EXCEPTION 'SECURITY TEST FAILED: Unauthenticated caller accessed Phase 4 dashboard!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%Authentication required%' THEN RAISE; END IF;
  END;

  -- Deactivated employee blocked
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_deact_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_deact_id::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

  BEGIN
    PERFORM public.get_phase4_report_data('inventory_stock', '{}'::jsonb);
    RAISE EXCEPTION 'SECURITY TEST FAILED: Deactivated employee accessed Phase 4 report!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%active T-Connect employee profile required%' THEN RAISE; END IF;
  END;

  -- Management Intelligence strictly restricted to Admin, MD, Finance, Stock Controller
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_security_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_security_id::text, true);
  BEGIN
    PERFORM public.get_phase4_management_intelligence(NULL, NULL, NULL);
    RAISE EXCEPTION 'RBAC FAILED: Security Officer accessed Management Intelligence!';
  EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE '%Permission denied%' THEN RAISE; END IF; END;

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_tech_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_tech_id::text, true);
  BEGIN
    PERFORM public.get_phase4_management_intelligence(NULL, NULL, NULL);
    RAISE EXCEPTION 'RBAC FAILED: Technician accessed Management Intelligence!';
  EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE '%Permission denied%' THEN RAISE; END IF; END;

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_grw_req_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_grw_req_id::text, true);
  BEGIN
    PERFORM public.get_phase4_management_intelligence(NULL, NULL, NULL);
    RAISE EXCEPTION 'RBAC FAILED: Requester accessed Management Intelligence!';
  EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE '%Permission denied%' THEN RAISE; END IF; END;

  -- Audit log RPC restricted strictly to Administrator and Security Officer
  FOREACH v_report_key IN ARRAY ARRAY['employee_activity_audit']
  LOOP
    PERFORM set_config('request.jwt.claims', json_build_object('sub', v_md_id::text, 'role', 'authenticated')::text, true);
    PERFORM set_config('request.jwt.claim.sub', v_md_id::text, true);
    BEGIN
      PERFORM public.get_phase4_report_data(v_report_key, '{}'::jsonb);
      RAISE EXCEPTION 'RBAC FAILED: MD accessed employee_activity_audit report!';
    EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE '%Permission denied%' THEN RAISE; END IF; END;

    BEGIN
      PERFORM public.search_audit_logs_phase4('{}'::jsonb);
      RAISE EXCEPTION 'RBAC FAILED: MD accessed search_audit_logs_phase4!';
    EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE '%Permission denied%' THEN RAISE; END IF; END;

    PERFORM set_config('request.jwt.claims', json_build_object('sub', v_finance_id::text, 'role', 'authenticated')::text, true);
    PERFORM set_config('request.jwt.claim.sub', v_finance_id::text, true);
    BEGIN
      PERFORM public.search_audit_logs_phase4('{}'::jsonb);
      RAISE EXCEPTION 'RBAC FAILED: Finance Manager accessed search_audit_logs_phase4!';
    EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE '%Permission denied%' THEN RAISE; END IF; END;

    PERFORM set_config('request.jwt.claims', json_build_object('sub', v_stock_id::text, 'role', 'authenticated')::text, true);
    PERFORM set_config('request.jwt.claim.sub', v_stock_id::text, true);
    BEGIN
      PERFORM public.search_audit_logs_phase4('{}'::jsonb);
      RAISE EXCEPTION 'RBAC FAILED: Stock Controller accessed search_audit_logs_phase4!';
    EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE '%Permission denied%' THEN RAISE; END IF; END;
  END LOOP;

  -- Verify Security Officer CAN access departmental_usage, gate_pass_security, installation_activation, employee_activity_audit,
  -- and CANNOT access inventory_stock, equipment_movement, faulty_maintenance
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_security_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_security_id::text, true);

  PERFORM public.get_phase4_report_data('gate_pass_security', '{}'::jsonb);
  PERFORM public.get_phase4_report_data('departmental_usage', '{}'::jsonb);
  PERFORM public.get_phase4_report_data('installation_activation', '{}'::jsonb);
  PERFORM public.get_phase4_report_data('employee_activity_audit', '{}'::jsonb);
  PERFORM public.search_audit_logs_phase4('{}'::jsonb);

  FOREACH v_report_key IN ARRAY ARRAY['inventory_stock', 'equipment_movement', 'faulty_maintenance']
  LOOP
    BEGIN
      PERFORM public.get_phase4_report_data(v_report_key, '{}'::jsonb);
      RAISE EXCEPTION 'RBAC FAILED: Security Officer accessed restricted report %!', v_report_key;
    EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE '%Permission denied%' THEN RAISE; END IF; END;
  END LOOP;

  -- Verify Technician CAN access faulty_maintenance & installation_activation, and CANNOT access warehouse/gate/audit reports
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_tech_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_tech_id::text, true);

  PERFORM public.get_phase4_report_data('faulty_maintenance', '{}'::jsonb);
  PERFORM public.get_phase4_report_data('installation_activation', '{}'::jsonb);

  FOREACH v_report_key IN ARRAY ARRAY['inventory_stock', 'equipment_movement', 'departmental_usage', 'gate_pass_security', 'employee_activity_audit']
  LOOP
    BEGIN
      PERFORM public.get_phase4_report_data(v_report_key, '{}'::jsonb);
      RAISE EXCEPTION 'RBAC FAILED: Technician accessed restricted report %!', v_report_key;
    EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE '%Permission denied%' THEN RAISE; END IF; END;
  END LOOP;

  -- Verify Requester Isolation: v_grw_req_id sees ONLY own requests/returns/outstanding, NEVER v_other_req_id's records,
  -- even when attempting to pass v_dept_com in filters!
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_grw_req_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_grw_req_id::text, true);

  FOREACH v_report_key IN ARRAY ARRAY['inventory_stock', 'equipment_movement', 'departmental_usage', 'gate_pass_security', 'installation_activation', 'faulty_maintenance', 'employee_activity_audit']
  LOOP
    BEGIN
      PERFORM public.get_phase4_report_data(v_report_key, '{}'::jsonb);
      RAISE EXCEPTION 'RBAC FAILED: Requester accessed restricted report %!', v_report_key;
    EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE '%Permission denied%' THEN RAISE; END IF; END;
  END LOOP;

  v_rep := public.get_phase4_report_data(
    'requests_approvals',
    jsonb_build_object('department_id', v_dept_com::text, 'page_size', 100)
  );
  IF (v_rep->'rows')::text LIKE '%' || v_req_overdue.request_ref || '%' THEN
    RAISE EXCEPTION 'REQUESTER ISOLATION FAILED: Requester saw another requester request in requests_approvals!';
  END IF;
  IF (v_rep->'rows')::text NOT LIKE '%' || v_req_reopen.request_ref || '%' THEN
    RAISE EXCEPTION 'REQUESTER SCOPE FAILED: Requester missing own request % in requests_approvals!', v_req_reopen.request_ref;
  END IF;

  v_rep := public.get_phase4_report_data('returns_discrepancies', jsonb_build_object('page_size', 100));
  IF (v_rep->'rows')::text LIKE '%' || v_ret_partial.return_ref || '%' THEN
    RAISE EXCEPTION 'REQUESTER ISOLATION FAILED: Requester saw another requester return in returns_discrepancies!';
  END IF;

  v_rep := public.get_phase4_report_data('outstanding_overdue', jsonb_build_object('page_size', 100));
  IF (v_rep->'rows')::text LIKE '%' || v_req_overdue.request_ref || '%' THEN
    RAISE EXCEPTION 'REQUESTER ISOLATION FAILED: Requester saw another requester outstanding allocation!';
  END IF;

  v_dash := public.get_phase4_management_dashboard(NULL, NULL, v_dept_com);
  IF (v_dash->'inventory'->>'total_equipment_units') IS NOT NULL
     OR (v_dash->'installations'->>'total_installations') IS NOT NULL
     OR (v_dash->'filters'->>'department_id')::uuid IS DISTINCT FROM v_dept_grw THEN
    RAISE EXCEPTION 'REQUESTER DASHBOARD SCOPE FAILED: %', v_dash::text;
  END IF;

  -- --------------------------------------------------------------------------
  -- 4. Privacy Protection (Zero Unmasked National IDs Anywhere in Phase 4)
  -- --------------------------------------------------------------------------
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_admin_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_admin_id::text, true);

  v_dash := public.get_phase4_management_dashboard(NULL, NULL, NULL);
  v_intel := public.get_phase4_management_intelligence(NULL, NULL, NULL);
  v_rep := public.get_phase4_report_data('gate_pass_security', jsonb_build_object('search', v_gp_reopen.gate_pass_number, 'page_size', 25));

  IF v_rep::text LIKE '%99887766%' OR v_rep::text LIKE '%77665544%' OR v_rep::text LIKE '%44332211%' THEN
    RAISE EXCEPTION 'PRIVACY TEST FAILED: Unmasked collector ID leaked in gate_pass_security report!';
  END IF;
  IF v_rep::text NOT LIKE '%****7766%' THEN
    RAISE EXCEPTION 'MASKING TEST FAILED: Expected masked suffix ****7766 in gate_pass_security report!';
  END IF;

  v_rep := public.get_phase4_report_data('gate_pass_security', jsonb_build_object('search', v_gp_overdue.gate_pass_number, 'page_size', 25));
  IF v_rep::text LIKE '%77665544%' OR v_rep::text NOT LIKE '%****5544%' THEN
    RAISE EXCEPTION 'MASKING TEST FAILED for overdue gate pass %: %', v_gp_overdue.gate_pass_number, v_rep::text;
  END IF;

  v_rep := public.get_phase4_report_data('returns_discrepancies', jsonb_build_object('search', v_ret_partial.return_ref, 'page_size', 25));
  IF v_rep::text LIKE '%88776655%' OR v_rep::text LIKE '%11223344%' THEN
    RAISE EXCEPTION 'PRIVACY TEST FAILED: Unmasked returner ID leaked in returns_discrepancies report!';
  END IF;
  IF v_rep::text NOT LIKE '%****6655%' THEN
    RAISE EXCEPTION 'MASKING TEST FAILED: Expected masked suffix ****6655 in returns_discrepancies report!';
  END IF;

  v_rep := public.get_phase4_report_data('returns_discrepancies', jsonb_build_object('search', v_ret_realloc.return_ref, 'page_size', 25));
  IF v_rep::text LIKE '%11223344%' OR v_rep::text NOT LIKE '%****3344%' THEN
    RAISE EXCEPTION 'MASKING TEST FAILED for realloc return %: %', v_ret_realloc.return_ref, v_rep::text;
  END IF;

  IF v_dash::text LIKE '%99887766%' OR v_dash::text LIKE '%77665544%' OR v_dash::text LIKE '%88776655%' OR v_dash::text LIKE '%44332211%' OR v_dash::text LIKE '%11223344%'
     OR v_intel::text LIKE '%99887766%' OR v_intel::text LIKE '%77665544%' OR v_intel::text LIKE '%88776655%' OR v_intel::text LIKE '%44332211%' OR v_intel::text LIKE '%11223344%' THEN
    RAISE EXCEPTION 'PRIVACY TEST FAILED: National ID leaked in dashboard or intelligence output!';
  END IF;

  -- --------------------------------------------------------------------------
  -- 5. Zero Double-Counting & 7-Bucket Inventory Conservation Assertions
  -- --------------------------------------------------------------------------
  -- A) 7-bucket conservation & exact match against equipment_items total units
  v_inv := v_dash->'inventory';
  v_bucket_sum :=
    (v_inv->>'available_units')::integer
    + (v_inv->>'reserved_units')::integer
    + (v_inv->>'released_units')::integer
    + (v_inv->>'installed_units')::integer
    + (v_inv->>'pending_return_units')::integer
    + (v_inv->>'under_maintenance_units')::integer
    + (v_inv->>'faulty_units')::integer;

  IF (v_inv->>'total_equipment_units')::integer IS DISTINCT FROM v_bucket_sum
     OR (v_inv->>'total_equipment_units')::integer IS DISTINCT FROM v_db_total_units THEN
    RAISE EXCEPTION 'CONSERVATION FAILED: Dashboard total=%, 7-bucket sum=%, DB sum=%.',
      v_inv->>'total_equipment_units', v_bucket_sum, v_db_total_units;
  END IF;

  -- B) Reopened Request Revision Exclusion:
  --    P4-CBL was requested in v_req_reopen (rev1=2 excluded, rev2=3 counted), v_req_overdue (4), v_req_install (2) -> total = 9!
  v_intel := public.get_phase4_management_intelligence(CURRENT_DATE, CURRENT_DATE, NULL);
  SELECT (el->>'requested_unit_quantity')::integer INTO v_cbl_requested
  FROM jsonb_array_elements(v_intel->'most_requested_equipment') el
  WHERE el->>'sku_code' = 'P4-CBL';

  IF v_cbl_requested IS DISTINCT FROM 9 THEN
    RAISE EXCEPTION 'REVISION DOUBLE-COUNT FAILED: Expected P4-CBL requested_unit_quantity = 9 (rev1 excluded), got %.', v_cbl_requested;
  END IF;

  -- C) Serialized Asset Reallocation Exclusion & Serial Identifier Search:
  --    v_kit_b (KIT-P4-102 / UT-P4-102 / RTR-P4-102) has 1 historical Returned allocation (v_req_install)
  --    and 1 active Released allocation (v_req_realloc) -> only 1 open row belonging to v_req_realloc!
  FOREACH v_report_key IN ARRAY ARRAY['KIT-P4-102', 'UT-P4-102', 'RTR-P4-102']
  LOOP
    v_rep := public.get_phase4_report_data(
      'outstanding_overdue',
      jsonb_build_object('search', v_report_key, 'page_size', 50)
    );
    IF (v_rep->'pagination'->>'total_count')::integer IS DISTINCT FROM 1
       OR (v_rep->'summary'->>'total_outstanding_units')::integer IS DISTINCT FROM 1
       OR (v_rep->'rows'->0->>'request_ref') IS DISTINCT FROM v_req_realloc.request_ref THEN
      RAISE EXCEPTION 'REALLOCATION DOUBLE-COUNT FAILED for %: %', v_report_key, v_rep::text;
    END IF;
  END LOOP;

  -- D) Faulty & Maintenance Report accurately captures v_kit_a (Maintenance=1) and partitioned cable batch (Faulty=1)
  v_rep := public.get_phase4_report_data('faulty_maintenance', jsonb_build_object('search', 'KIT-P4-101', 'page_size', 50));
  IF (v_rep->'pagination'->>'total_count')::integer IS DISTINCT FROM 1
     OR (v_rep->'summary'->>'total_maintenance_units')::integer IS DISTINCT FROM 1
     OR (v_rep->'summary'->>'total_faulty_units')::integer IS DISTINCT FROM 0 THEN
    RAISE EXCEPTION 'FAULTY/MAINTENANCE SERIAL SEARCH FAILED for KIT-P4-101: %', v_rep::text;
  END IF;

  v_rep := public.get_phase4_report_data('faulty_maintenance', jsonb_build_object('search', 'P4', 'page_size', 50));
  IF (v_rep->'summary'->>'total_maintenance_units')::integer < 1
     OR (v_rep->'summary'->>'total_faulty_units')::integer < 1 THEN
    RAISE EXCEPTION 'FAULTY/MAINTENANCE REPORT FAILED: Missing Phase 4 maintenance/faulty units: %', v_rep::text;
  END IF;

  -- E) Movement report serial search & explicit created_at DESC sort
  v_rep := public.get_phase4_report_data(
    'equipment_movement',
    jsonb_build_object('search', 'KIT-P4-102', 'sort_by', 'created_at', 'sort_dir', 'desc', 'page_size', 50)
  );
  IF (v_rep->'pagination'->>'total_count')::integer < 4 THEN
    RAISE EXCEPTION 'MOVEMENT SERIAL SEARCH FAILED for KIT-P4-102: %', v_rep::text;
  END IF;

  -- --------------------------------------------------------------------------
  -- 6. Filters, Sorting, Pagination & Multi-Facet Audit Search Verification
  -- --------------------------------------------------------------------------
  -- Overdue-only filter includes v_req_overdue and excludes non-overdue v_req_realloc
  v_rep := public.get_phase4_report_data(
    'outstanding_overdue',
    jsonb_build_object('overdue_only', true, 'search', v_req_overdue.request_ref, 'page_size', 25)
  );
  IF (v_rep->'pagination'->>'total_count')::integer < 1
     OR (v_rep->'rows')::text NOT LIKE '%' || v_req_overdue.request_ref || '%' THEN
    RAISE EXCEPTION 'OVERDUE FILTER FAILED for overdue request %: %', v_req_overdue.request_ref, v_rep::text;
  END IF;

  v_rep := public.get_phase4_report_data(
    'outstanding_overdue',
    jsonb_build_object('overdue_only', true, 'search', v_req_realloc.request_ref, 'page_size', 25)
  );
  IF (v_rep->'pagination'->>'total_count')::integer IS DISTINCT FROM 0 THEN
    RAISE EXCEPTION 'OVERDUE FILTER FAILED: Non-overdue request % included: %', v_req_realloc.request_ref, v_rep::text;
  END IF;

  -- Department & Purpose filtering on requests_approvals
  v_rep := public.get_phase4_report_data(
    'requests_approvals',
    jsonb_build_object('department_id', v_dept_tech::text, 'purpose', 'New installation', 'search', v_req_install.request_ref)
  );
  IF (v_rep->'pagination'->>'total_count')::integer IS DISTINCT FROM 1 THEN
    RAISE EXCEPTION 'REQUESTS FILTER FAILED: Expected 1 matching install request, got %.', v_rep->'pagination'->>'total_count';
  END IF;

  -- Pagination & submitted_at / days_overdue sort checks
  v_rep := public.get_phase4_report_data(
    'requests_approvals',
    jsonb_build_object('page', 1, 'page_size', 2, 'sort_by', 'submitted_at', 'sort_dir', 'asc')
  );
  IF jsonb_array_length(v_rep->'rows') > 2 THEN
    RAISE EXCEPTION 'PAGINATION FAILED: Returned more rows than page_size=2.';
  END IF;

  v_rep := public.get_phase4_report_data(
    'outstanding_overdue',
    jsonb_build_object('page', 1, 'page_size', 5, 'sort_by', 'days_overdue', 'sort_dir', 'desc')
  );
  IF (v_rep->'pagination'->>'total_count')::integer < 1 THEN
    RAISE EXCEPTION 'OUTSTANDING OVERDUE SORT FAILED: %', v_rep::text;
  END IF;

  -- Multi-facet Audit Search: Employee + Role + Department + Action + Event Type + Record Ref + Date Range
  v_audit := public.search_audit_logs_phase4(
    jsonb_build_object(
      'employee', 'p4-sec@tconnect.local',
      'role', 'Security Officer',
      'department_id', v_dept_grw::text,
      'action', 'GATE_PASS_EXIT_VERIFIED',
      'event_type', 'Gate Passes & Security',
      'record_ref', v_gp_reopen.gate_pass_number,
      'date_from', CURRENT_DATE::text,
      'date_to', CURRENT_DATE::text
    )
  );
  SELECT jsonb_array_length(v_audit->'logs') INTO v_cnt;
  IF v_cnt IS DISTINCT FROM 1 THEN
    RAISE EXCEPTION 'AUDIT SEARCH FAILED: Expected 1 matching gate pass exit audit event for %, got % (%).',
      v_gp_reopen.gate_pass_number, v_cnt, v_audit::text;
  END IF;

  -- Audit privacy check: no unmasked IDs in audit search output
  IF v_audit::text LIKE '%99887766%' THEN
    RAISE EXCEPTION 'AUDIT PRIVACY FAILED: Unmasked national ID leaked in search_audit_logs_phase4!';
  END IF;

  -- Audit report (Report 10) matching filter
  v_rep := public.get_phase4_report_data(
    'employee_activity_audit',
    jsonb_build_object('event_type', 'Returns & Discrepancies', 'record_ref', v_ret_partial.return_ref)
  );
  IF (v_rep->'pagination'->>'total_count')::integer < 1 THEN
    RAISE EXCEPTION 'AUDIT REPORT FAILED: Expected return audit rows for %.', v_ret_partial.return_ref;
  END IF;

  -- Verify Finance & MD also access permitted intelligence + reports cleanly
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_finance_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_finance_id::text, true);
  PERFORM public.get_phase4_management_intelligence(CURRENT_DATE - 30, CURRENT_DATE, NULL);
  PERFORM public.get_phase4_report_data('inventory_stock', '{}'::jsonb);

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_md_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_md_id::text, true);
  PERFORM public.get_phase4_management_intelligence(NULL, NULL, NULL);
  PERFORM public.get_phase4_report_data('equipment_movement', '{}'::jsonb);

  RAISE NOTICE 'ALL PHASE 4 REPORTING, ANALYTICS, INTELLIGENCE, PRIVACY & AUDIT TESTS PASSED.';
END;
$$;

ROLLBACK;
