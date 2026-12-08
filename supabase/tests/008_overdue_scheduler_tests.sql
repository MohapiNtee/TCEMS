-- ============================================================================
-- TCEMS Phase 6B - Phase 3 lifecycle fixtures + scheduled reminder regression
-- PREREQUISITE: Apply migrations 001–013.
-- Equipment Returns, Security Entry Verification, Stock Receipt
-- Classification, Installation Close-out, Custody & Overdue Tracking SQL Tests
-- ============================================================================
-- PREREQUISITE: Run & commit supabase/migrations/005_equipment_returns_and_closeout.sql
-- BEFORE executing this test script so all newly added enum values are committed.
--
-- Executes inside a single rolled-back transaction (BEGIN; ... ROLLBACK;) so
-- zero test rows persist in your database.
--
-- For genuine multi-session row-lock concurrency testing (Session A vs Session B),
-- see the Two-Session Concurrency Test Procedures at the bottom of this file.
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

  v_cat_id uuid;
  v_type_kit_id uuid;
  v_type_qty_id uuid;
  v_kit_1 public.equipment_items;
  v_kit_2 public.equipment_items;
  v_kit_3 public.equipment_items;
  v_qty_cables public.equipment_items;
  v_qty_zero public.equipment_items;
  v_qty_cond public.equipment_items;

  v_req_trial public.equipment_requests;
  v_req_perm public.equipment_requests;
  v_req_perm_past_due public.equipment_requests;
  v_req_disc public.equipment_requests;
  v_req_realloc public.equipment_requests;
  v_req_zero public.equipment_requests;
  v_req_cond public.equipment_requests;

  v_gp_trial public.digital_gate_passes;
  v_gp_perm public.digital_gate_passes;
  v_gp_perm_past public.digital_gate_passes;
  v_gp_disc public.digital_gate_passes;
  v_gp_realloc public.digital_gate_passes;
  v_gp_zero public.digital_gate_passes;
  v_gp_cond public.digital_gate_passes;

  v_alloc_trial_kit uuid;
  v_alloc_trial_qty uuid;
  v_alloc_perm_kit uuid;
  v_alloc_perm_qty uuid;
  v_alloc_past_qty uuid;
  v_alloc_disc_kit uuid;
  v_alloc_realloc uuid;
  v_alloc_zero uuid;
  v_alloc_cond uuid;

  v_inst_1 public.equipment_installations;
  v_inst_pending public.equipment_installations;
  v_inst_past public.equipment_installations;
  v_ret_1 public.equipment_returns;
  v_ret_2 public.equipment_returns;
  v_ret_3 public.equipment_returns;
  v_ret_cancel public.equipment_returns;
  v_ret_disc_ser public.equipment_returns;
  v_ret_inst public.equipment_returns;
  v_ret_zero public.equipment_returns;
  v_ret_cond_disc public.equipment_returns;
  v_ret_cond_clean public.equipment_returns;

  v_ret1_item_kit uuid;
  v_ret1_item_qty uuid;
  v_ret2_item_qty uuid;
  v_ret3_item_qty uuid;
  v_ret_disc_item_kit uuid;
  v_ret_inst_item_kit uuid;
  v_ret_zero_item uuid;
  v_ret_cond_disc_item uuid;
  v_ret_cond_clean_item uuid;

  v_disc_qty_row public.return_discrepancies;
  v_disc_ser_row public.return_discrepancies;
  v_ret1_item_row public.equipment_return_items;
  v_alloc_check public.equipment_request_allocations;

  v_sec_res jsonb;
  v_passport jsonb;
  v_overview jsonb;
  v_ver_row public.return_security_verifications;
  v_check_kit1 public.equipment_items;
  v_check_kit2 public.equipment_items;
  v_check_kit3 public.equipment_items;
  v_check_qty public.equipment_items;
  v_check_qty_zero public.equipment_items;
  v_check_qty_cond public.equipment_items;
  v_child_avail public.equipment_items;
  v_child_maint public.equipment_items;
  v_child_faulty public.equipment_items;
  v_child_cond_good public.equipment_items;
  v_avail_parent_before integer;
  v_avail_parent_after integer;
  v_count integer;
  v_child_sum integer;
  v_sync_count integer;
  v_b_delivery uuid;
  v_b_token uuid;
  v_b_count integer;
  v_bad_conservation integer;
BEGIN
  -- --------------------------------------------------------------------------
  -- 0. Verify committed Phase 3 enum values & isolate T-Connect fixtures
  -- --------------------------------------------------------------------------
  PERFORM set_config('request.jwt.claims', '{}', true);
  PERFORM set_config('request.jwt.claim.sub', '', true);
  PERFORM set_config('request.jwt.claim.role', '', true);

  PERFORM 'EQUIPMENT_RETURN_INITIATED'::public.audit_action_type;
  PERFORM 'RETURN_SECURITY_VERIFIED'::public.audit_action_type;
  PERFORM 'RETURN_STOCK_CONFIRMED'::public.audit_action_type;
  PERFORM 'RETURN_DISCREPANCY_RECORDED'::public.audit_action_type;
  PERFORM 'EQUIPMENT_RETURN_CANCELLED'::public.audit_action_type;
  PERFORM 'RETURN_DISCREPANCY_RESOLVED'::public.audit_action_type;
  PERFORM 'EQUIPMENT_ACTIVATED'::public.audit_action_type;
  PERFORM 'EQUIPMENT_INSTALLED'::public.audit_action_type;
  PERFORM 'OVERDUE_RETURN_ALERTED'::public.audit_action_type;

  PERFORM 'EQUIPMENT_INSTALLED'::public.stock_movement_type;
  PERFORM 'RETURN_INITIATED'::public.stock_movement_type;
  PERFORM 'RETURN_CANCELLED'::public.stock_movement_type;
  PERFORM 'RETURN_SHORTFALL_REVERTED'::public.stock_movement_type;
  PERFORM 'RETURN_DISCREPANCY_HELD'::public.stock_movement_type;
  PERFORM 'RETURN_DISCREPANCY_RESOLVED'::public.stock_movement_type;
  PERFORM 'BATCH_PARTITIONED_OUT'::public.stock_movement_type;
  PERFORM 'BATCH_PARTITIONED_IN'::public.stock_movement_type;
  PERFORM 'STOCK_WRITTEN_OFF'::public.stock_movement_type;
  PERFORM 'RETURN_TO_AVAILABLE'::public.stock_movement_type;
  PERFORM 'RETURN_TO_FAULTY'::public.stock_movement_type;
  PERFORM 'RETURN_TO_MAINTENANCE'::public.stock_movement_type;

  PERFORM 'RETURN_INITIATED'::public.notification_type;
  PERFORM 'RETURN_SECURITY_VERIFIED'::public.notification_type;
  PERFORM 'RETURN_COMPLETED'::public.notification_type;
  PERFORM 'RETURN_DISCREPANCY'::public.notification_type;
  PERFORM 'RETURN_CANCELLED'::public.notification_type;
  PERFORM 'RETURN_DISCREPANCY_RESOLVED'::public.notification_type;
  PERFORM 'EQUIPMENT_INSTALLED'::public.notification_type;
  PERFORM 'EQUIPMENT_ACTIVATED'::public.notification_type;
  PERFORM 'RETURN_OVERDUE'::public.notification_type;
  PERFORM 'Cancelled'::public.equipment_return_status;

  -- Resolve or create active T-Connect departments (TECH, GRW, FIN, OPS, COM)
  SELECT id INTO v_dept_tech FROM public.departments WHERE code = 'TECH' AND is_active = true LIMIT 1;
  IF v_dept_tech IS NULL THEN
    INSERT INTO public.departments (code, name, description, cost_center, can_request_equipment, is_active)
    VALUES ('TECH-P3', 'Tech (Phase 3 Fixture)', 'Isolated active Tech fixture', 'CC-TECH-P3', true, true)
    RETURNING id INTO v_dept_tech;
  END IF;

  SELECT id INTO v_dept_grw FROM public.departments WHERE code = 'GRW' AND is_active = true LIMIT 1;
  IF v_dept_grw IS NULL THEN
    INSERT INTO public.departments (code, name, description, cost_center, can_request_equipment, is_active)
    VALUES ('GRW-P3', 'Growth (Phase 3 Fixture)', 'Isolated active Growth fixture', 'CC-GRW-P3', true, true)
    RETURNING id INTO v_dept_grw;
  END IF;

  SELECT id INTO v_dept_fin FROM public.departments WHERE code = 'FIN' AND is_active = true LIMIT 1;
  IF v_dept_fin IS NULL THEN
    INSERT INTO public.departments (code, name, description, cost_center, can_request_equipment, is_active)
    VALUES ('FIN-P3', 'Finance (Phase 3 Fixture)', 'Isolated active Finance fixture', 'CC-FIN-P3', true, true)
    RETURNING id INTO v_dept_fin;
  END IF;

  SELECT id INTO v_dept_ops FROM public.departments WHERE code = 'OPS' AND is_active = true LIMIT 1;
  IF v_dept_ops IS NULL THEN
    INSERT INTO public.departments (code, name, description, cost_center, can_request_equipment, is_active)
    VALUES ('OPS-P3', 'Operations (Phase 3 Fixture)', 'Isolated active Operations fixture', 'CC-OPS-P3', true, true)
    RETURNING id INTO v_dept_ops;
  END IF;

  SELECT id INTO v_dept_com FROM public.departments WHERE code = 'COM' AND is_active = true LIMIT 1;
  IF v_dept_com IS NULL THEN
    INSERT INTO public.departments (code, name, description, cost_center, can_request_equipment, is_active)
    VALUES ('COM-P3', 'Commercial (Phase 3 Fixture)', 'Isolated active Commercial fixture', 'CC-COM-P3', true, true)
    RETURNING id INTO v_dept_com;
  END IF;

  INSERT INTO auth.users (id, instance_id, aud, role, email, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
  VALUES
    (v_admin_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'p3-admin@tconnect.local', '{}'::jsonb, '{}'::jsonb, now(), now()),
    (v_tech_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'p3-tech@tconnect.local', '{}'::jsonb, '{}'::jsonb, now(), now()),
    (v_grw_req_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'p3-growth@tconnect.local', '{}'::jsonb, '{}'::jsonb, now(), now()),
    (v_tech_deact_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'p3-tech-off@tconnect.local', '{}'::jsonb, '{}'::jsonb, now(), now()),
    (v_stock_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'p3-stock@tconnect.local', '{}'::jsonb, '{}'::jsonb, now(), now()),
    (v_finance_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'p3-finance@tconnect.local', '{}'::jsonb, '{}'::jsonb, now(), now()),
    (v_md_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'p3-md@tconnect.local', '{}'::jsonb, '{}'::jsonb, now(), now()),
    (v_security_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'p3-sec@tconnect.local', '{}'::jsonb, '{}'::jsonb, now(), now());

  INSERT INTO public.employees (id, employee_code, email, full_name, job_title, role, department_id, status, phone)
  VALUES
    (v_admin_id, 'P3-ADM-1', 'p3-admin@tconnect.local', 'Phase3 Admin', 'Systems Admin', 'Administrator', v_dept_ops, 'active', '+254710000001'),
    (v_tech_id, 'P3-TCH-1', 'p3-tech@tconnect.local', 'Phase3 Technician', 'Lead Field Engineer', 'Technician', v_dept_tech, 'active', '+254710000002'),
    (v_grw_req_id, 'P3-GRW-1', 'p3-growth@tconnect.local', 'Phase3 Growth Lead', 'Solutions Lead', 'Requester', v_dept_grw, 'active', '+254710000003'),
    (v_tech_deact_id, 'P3-TCH-2', 'p3-tech-off@tconnect.local', 'Deactivated Field Tech', 'Field Engineer', 'Technician', v_dept_tech, 'deactivated', '+254710000004'),
    (v_stock_id, 'P3-STK-1', 'p3-stock@tconnect.local', 'Phase3 Stock Controller', 'Warehouse Controller', 'Stock Controller', v_dept_ops, 'active', '+254710000005'),
    (v_finance_id, 'P3-FIN-1', 'p3-finance@tconnect.local', 'Phase3 Finance Mgr', 'Finance Manager', 'Finance Manager', v_dept_fin, 'active', '+254710000006'),
    (v_md_id, 'P3-MD-1', 'p3-md@tconnect.local', 'Phase3 Managing Dir', 'Managing Director', 'Managing Director', v_dept_com, 'active', '+254710000007'),
    (v_security_id, 'P3-SEC-1', 'p3-sec@tconnect.local', 'Phase3 Security Officer', 'Gate Officer', 'Security Officer', v_dept_ops, 'active', '+254710000008');

  -- Seed Phase 2A inventory
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_stock_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_stock_id::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

  INSERT INTO public.equipment_categories (code, name, description)
  VALUES ('P3-CAT', 'Phase 3 Lifecycle Category', 'Test category for Phase 3')
  RETURNING id INTO v_cat_id;

  INSERT INTO public.equipment_types (
    category_id, sku_code, name, manufacturer, model, tracking_mode,
    requires_kit_serial, requires_ut_id, requires_router_serial
  ) VALUES
    (v_cat_id, 'P3-KIT', 'Starlink Business Gen3', 'SpaceX', 'UT-BUS-3', 'serialized', true, true, true),
    (v_cat_id, 'P3-CBL', 'Outdoor Cat6A 30m', 'Ubiquiti', 'U-C6A-30M', 'quantity', false, false, false);

  SELECT id INTO v_type_kit_id FROM public.equipment_types WHERE sku_code = 'P3-KIT';
  SELECT id INTO v_type_qty_id FROM public.equipment_types WHERE sku_code = 'P3-CBL';

  v_kit_1 := public.receive_equipment_stock(
    v_type_kit_id, 'New', 'Bay A1', CURRENT_DATE, 1, 'Available',
    'KIT-P3-201', 'UT-P3-201', 'RTR-P3-201', 'Phase 3 trial kit'
  );
  v_kit_2 := public.receive_equipment_stock(
    v_type_kit_id, 'New', 'Bay A2', CURRENT_DATE, 1, 'Available',
    'KIT-P3-202', 'UT-P3-202', 'RTR-P3-202', 'Phase 3 permanent install kit'
  );
  v_kit_3 := public.receive_equipment_stock(
    v_type_kit_id, 'New', 'Bay A3', CURRENT_DATE, 1, 'Available',
    'KIT-P3-203', 'UT-P3-203', 'RTR-P3-203', 'Phase 3 discrepancy resolution kit'
  );
  v_qty_cables := public.receive_equipment_stock(
    v_type_qty_id, 'New', 'Bin B4', CURRENT_DATE, 20, 'Available',
    NULL, NULL, NULL, 'Phase 3 cable batch'
  );

  -- Create & release 4 Phase 2B requests:
  -- 1) v_req_trial: Growth Requester, Trial/Demo, expected_return_date = CURRENT_DATE - 3 (OVERDUE), kit_1 + 6 cables
  -- 2) v_req_perm:  Tech, New installation, Contract (NO expected return date), kit_2 + 4 cables
  -- 3) v_req_perm_past_due: Tech, New installation, Contract with past date -> once fully installed, must NEVER trigger overdue!
  -- 4) v_req_disc:  Growth Requester, Rental, kit_3 (for serialized warehouse discrepancy hold & recovery test)
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_grw_req_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_grw_req_id::text, true);

  v_req_trial := public.create_equipment_request(
    'Coastline Logistics', 'Mombasa Terminal 2', 'TRL-301', 'Trial', 'Trial/Demo',
    CURRENT_DATE - 3, '7-day overdue trial fixture',
    jsonb_build_array(
      jsonb_build_object('equipment_type_id', v_type_kit_id, 'requested_quantity', 1),
      jsonb_build_object('equipment_type_id', v_type_qty_id, 'requested_quantity', 6)
    ),
    true
  );

  v_req_disc := public.create_equipment_request(
    'Kilifi Marine', 'Kilifi Creek Base', 'RNT-404', 'Rental', 'Trial/Demo',
    CURRENT_DATE + 14, 'Serialized discrepancy fixture',
    jsonb_build_array(
      jsonb_build_object('equipment_type_id', v_type_kit_id, 'requested_quantity', 1)
    ),
    true
  );

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_tech_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_tech_id::text, true);

  v_req_perm := public.create_equipment_request(
    'Highland Bank', 'Eldoret Branch', 'CTR-9001', 'Contract', 'New installation',
    NULL, 'Permanent contract deployment',
    jsonb_build_array(
      jsonb_build_object('equipment_type_id', v_type_kit_id, 'requested_quantity', 1),
      jsonb_build_object('equipment_type_id', v_type_qty_id, 'requested_quantity', 4)
    ),
    true
  );

  v_req_perm_past_due := public.create_equipment_request(
    'Rift Solar', 'Naivasha Plant', 'CTR-9002', 'Contract', 'New installation',
    CURRENT_DATE - 2, 'Permanent contract with target install date',
    jsonb_build_array(
      jsonb_build_object('equipment_type_id', v_type_qty_id, 'requested_quantity', 2)
    ),
    true
  );

  -- Stock verify all four
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_stock_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_stock_id::text, true);

  PERFORM public.stock_verify_equipment_request(
    v_req_trial.id,
    jsonb_build_array(
      jsonb_build_object('request_line_id', (SELECT id FROM public.equipment_request_lines WHERE request_id = v_req_trial.id AND equipment_type_id = v_type_kit_id), 'equipment_item_id', v_kit_1.id, 'allocated_quantity', 1, 'stock_record_verified', true),
      jsonb_build_object('request_line_id', (SELECT id FROM public.equipment_request_lines WHERE request_id = v_req_trial.id AND equipment_type_id = v_type_qty_id), 'equipment_item_id', v_qty_cables.id, 'allocated_quantity', 6, 'stock_record_verified', true)
    ),
    'Verified for trial dispatch'
  );

  PERFORM public.stock_verify_equipment_request(
    v_req_perm.id,
    jsonb_build_array(
      jsonb_build_object('request_line_id', (SELECT id FROM public.equipment_request_lines WHERE request_id = v_req_perm.id AND equipment_type_id = v_type_kit_id), 'equipment_item_id', v_kit_2.id, 'allocated_quantity', 1, 'stock_record_verified', true),
      jsonb_build_object('request_line_id', (SELECT id FROM public.equipment_request_lines WHERE request_id = v_req_perm.id AND equipment_type_id = v_type_qty_id), 'equipment_item_id', v_qty_cables.id, 'allocated_quantity', 4, 'stock_record_verified', true)
    ),
    'Verified for permanent install'
  );

  PERFORM public.stock_verify_equipment_request(
    v_req_perm_past_due.id,
    jsonb_build_array(
      jsonb_build_object('request_line_id', (SELECT id FROM public.equipment_request_lines WHERE request_id = v_req_perm_past_due.id AND equipment_type_id = v_type_qty_id), 'equipment_item_id', v_qty_cables.id, 'allocated_quantity', 2, 'stock_record_verified', true)
    ),
    'Verified for permanent install with target date'
  );

  PERFORM public.stock_verify_equipment_request(
    v_req_disc.id,
    jsonb_build_array(
      jsonb_build_object('request_line_id', (SELECT id FROM public.equipment_request_lines WHERE request_id = v_req_disc.id AND equipment_type_id = v_type_kit_id), 'equipment_item_id', v_kit_3.id, 'allocated_quantity', 1, 'stock_record_verified', true)
    ),
    'Verified for discrepancy test'
  );

  -- Finance approve all four
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_finance_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_finance_id::text, true);

  PERFORM public.finance_approve_equipment_request(v_req_trial.id, 'Finance approved');
  PERFORM public.finance_approve_equipment_request(v_req_perm.id, 'Finance approved');
  PERFORM public.finance_approve_equipment_request(v_req_perm_past_due.id, 'Finance approved');
  PERFORM public.finance_approve_equipment_request(v_req_disc.id, 'Finance approved');

  -- MD approve all four
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_md_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_md_id::text, true);

  PERFORM public.md_approve_equipment_request(v_req_trial.id, 'MD approved');
  PERFORM public.md_approve_equipment_request(v_req_perm.id, 'MD approved');
  PERFORM public.md_approve_equipment_request(v_req_perm_past_due.id, 'MD approved');
  PERFORM public.md_approve_equipment_request(v_req_disc.id, 'MD approved');

  -- Security Gate Exit verify all four -> tests trg_init_allocation_phase3_buckets & trg_sync_custody_on_gate_exit!
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_security_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_security_id::text, true);

  SELECT * INTO v_gp_trial FROM public.digital_gate_passes WHERE request_id = v_req_trial.id AND status = 'Active';
  SELECT * INTO v_gp_perm FROM public.digital_gate_passes WHERE request_id = v_req_perm.id AND status = 'Active';
  SELECT * INTO v_gp_perm_past FROM public.digital_gate_passes WHERE request_id = v_req_perm_past_due.id AND status = 'Active';
  SELECT * INTO v_gp_disc FROM public.digital_gate_passes WHERE request_id = v_req_disc.id AND status = 'Active';
  IF v_gp_trial IS NULL OR v_gp_perm IS NULL OR v_gp_perm_past IS NULL OR v_gp_disc IS NULL THEN
    RAISE EXCEPTION 'FIXTURE SETUP FAILED: Missing Active digital gate pass.';
  END IF;

  SELECT id INTO v_alloc_trial_kit FROM public.equipment_request_allocations WHERE request_id = v_req_trial.id AND equipment_item_id = v_kit_1.id;
  SELECT id INTO v_alloc_trial_qty FROM public.equipment_request_allocations WHERE request_id = v_req_trial.id AND equipment_item_id = v_qty_cables.id;
  SELECT id INTO v_alloc_perm_kit FROM public.equipment_request_allocations WHERE request_id = v_req_perm.id AND equipment_item_id = v_kit_2.id;
  SELECT id INTO v_alloc_perm_qty FROM public.equipment_request_allocations WHERE request_id = v_req_perm.id AND equipment_item_id = v_qty_cables.id;
  SELECT id INTO v_alloc_past_qty FROM public.equipment_request_allocations WHERE request_id = v_req_perm_past_due.id AND equipment_item_id = v_qty_cables.id;
  SELECT id INTO v_alloc_disc_kit FROM public.equipment_request_allocations WHERE request_id = v_req_disc.id AND equipment_item_id = v_kit_3.id;
  IF v_alloc_trial_kit IS NULL OR v_alloc_trial_qty IS NULL OR v_alloc_perm_kit IS NULL
     OR v_alloc_perm_qty IS NULL OR v_alloc_past_qty IS NULL OR v_alloc_disc_kit IS NULL THEN
    RAISE EXCEPTION 'FIXTURE SETUP FAILED: Missing allocation ID.';
  END IF;

  PERFORM public.verify_gate_pass_exit(
    v_gp_trial.id, 'Grace Wanjiku', 'NID-P3-111', 'KDA 111A',
    jsonb_build_array(
      jsonb_build_object('allocation_id', v_alloc_trial_kit, 'verified_quantity', 1, 'physical_verified', true, 'serial_verified', true),
      jsonb_build_object('allocation_id', v_alloc_trial_qty, 'verified_quantity', 6, 'physical_verified', true, 'serial_verified', true)
    ),
    true, true, 'Trial exit verified'
  );

  PERFORM public.verify_gate_pass_exit(
    v_gp_perm.id, 'Phase3 Technician', 'NID-P3-222', 'KDB 222B',
    jsonb_build_array(
      jsonb_build_object('allocation_id', v_alloc_perm_kit, 'verified_quantity', 1, 'physical_verified', true, 'serial_verified', true),
      jsonb_build_object('allocation_id', v_alloc_perm_qty, 'verified_quantity', 4, 'physical_verified', true, 'serial_verified', true)
    ),
    true, true, 'Contract exit verified'
  );

  PERFORM public.verify_gate_pass_exit(
    v_gp_perm_past.id, 'Phase3 Technician', 'NID-P3-222', 'KDB 222B',
    jsonb_build_array(
      jsonb_build_object('allocation_id', v_alloc_past_qty, 'verified_quantity', 2, 'physical_verified', true, 'serial_verified', true)
    ),
    true, true, 'Permanent past-target exit verified'
  );

  PERFORM public.verify_gate_pass_exit(
    v_gp_disc.id, 'Grace Wanjiku', 'NID-P3-111', 'KDA 111A',
    jsonb_build_array(
      jsonb_build_object('allocation_id', v_alloc_disc_kit, 'verified_quantity', 1, 'physical_verified', true, 'serial_verified', true)
    ),
    true, true, 'Discrepancy test exit verified'
  );

  -- Verify trigger initialized released_outstanding_qty AND live gate-exit custody metadata automatically!
  EXECUTE 'RESET ROLE';
  SELECT released_outstanding_qty INTO v_count FROM public.equipment_request_allocations WHERE id = v_alloc_trial_qty;
  IF v_count IS DISTINCT FROM 6 THEN
    RAISE EXCEPTION 'TRIGGER TEST FAILED: Expected released_outstanding_qty = 6 after gate exit, got %.', v_count;
  END IF;

  SELECT * INTO v_check_kit1 FROM public.equipment_items WHERE id = v_kit_1.id;
  IF v_check_kit1 IS NULL
     OR v_check_kit1.active_request_id IS DISTINCT FROM v_req_trial.id
     OR v_check_kit1.active_gate_pass_id IS DISTINCT FROM v_gp_trial.id
     OR v_check_kit1.deployment_location IS DISTINCT FROM 'Mombasa Terminal 2'
     OR v_check_kit1.current_custodian_type IS DISTINCT FROM 'Requester / Field Transit' THEN
    RAISE EXCEPTION 'CUSTODY TRIGGER FAILED: Gate exit did not sync live custody on v_kit_1 (% / % / %).',
      v_check_kit1.active_request_id, v_check_kit1.deployment_location, v_check_kit1.current_custodian_type;
  END IF;

  -- --------------------------------------------------------------------------
  -- 1. Direct Write Blocks, Missing Claims, and Deactivated Employee Isolation
  -- --------------------------------------------------------------------------
  EXECUTE 'SET LOCAL ROLE authenticated';

  BEGIN
    INSERT INTO public.equipment_returns (
      return_ref, request_id, request_ref, gate_pass_id, gate_pass_number,
      original_requester_id, original_requester_name, original_requester_code,
      department_id, department_code, department_name, client_or_recipient,
      deployment_site, initiated_by, initiated_by_code, initiated_by_name,
      initiated_by_role, return_reason, returner_name
    ) VALUES (
      'TC-RET-FAKE', v_req_trial.id, v_req_trial.request_ref, v_gp_trial.id, v_gp_trial.gate_pass_number,
      v_grw_req_id, 'X', 'X', v_dept_grw, 'GRW', 'Growth', 'X', 'X',
      v_grw_req_id, 'X', 'X', 'Requester', 'Bypass', 'Bypass'
    );
    RAISE EXCEPTION 'SECURITY TEST FAILED: Direct INSERT on equipment_returns succeeded!';
  EXCEPTION
    WHEN insufficient_privilege THEN NULL;
  END;

  BEGIN
    INSERT INTO public.equipment_installations (
      installation_ref, request_id, request_ref, gate_pass_id, gate_pass_number,
      client_or_recipient, actual_installation_location, installation_date,
      outcome, installer_id, installer_employee_code, installer_name,
      installer_designation, installer_confirmed
    ) VALUES (
      'TC-INST-FAKE', v_req_perm.id, v_req_perm.request_ref, v_gp_perm.id, v_gp_perm.gate_pass_number,
      'X', 'X', CURRENT_DATE, 'Completed & Activated',
      v_tech_id, 'X', 'X', 'X', true
    );
    RAISE EXCEPTION 'SECURITY TEST FAILED: Direct INSERT on equipment_installations succeeded!';
  EXCEPTION
    WHEN insufficient_privilege THEN NULL;
  END;

  -- Missing JWT claims rejected
  PERFORM set_config('request.jwt.claims', '{}', true);
  PERFORM set_config('request.jwt.claim.sub', '', true);
  PERFORM set_config('request.jwt.claim.role', '', true);

  BEGIN
    PERFORM public.initiate_equipment_return(
      v_req_trial.id, 'Trial finished', 'Grace', '', '',
      jsonb_build_array(jsonb_build_object('allocation_id', v_alloc_trial_kit, 'source_state', 'Released', 'returned_quantity', 1, 'reported_condition', 'Good'))
    );
    RAISE EXCEPTION 'SECURITY TEST FAILED: Missing JWT claims permitted return initiation!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%Authentication required%' THEN RAISE; END IF;
  END;

  -- Deactivated Technician blocked from initiating return or installing equipment
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_tech_deact_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_tech_deact_id::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

  BEGIN
    PERFORM public.record_equipment_installation(
      v_req_perm.id, CURRENT_DATE, CURRENT_DATE, 'Eldoret', 'Completed & Activated', '', true,
      jsonb_build_array(jsonb_build_object('allocation_id', v_alloc_perm_kit, 'installed_quantity', 1))
    );
    RAISE EXCEPTION 'SECURITY TEST FAILED: Deactivated technician recorded installation!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%active T-Connect employee profile required%' THEN RAISE; END IF;
  END;

  -- --------------------------------------------------------------------------
  -- 2. Installation Close-out: Technician-Only, Validation, Partial Install,
  --    Overlapping Install/Return Block & Permanent-Install Overdue Exemption
  -- --------------------------------------------------------------------------
  -- Non-Technician roles (Requester, Stock Controller, Finance, MD, Security) CANNOT install
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_grw_req_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_grw_req_id::text, true);

  BEGIN
    PERFORM public.record_equipment_installation(
      v_req_perm.id, CURRENT_DATE, CURRENT_DATE, 'Eldoret', 'Completed & Activated', '', true,
      jsonb_build_array(jsonb_build_object('allocation_id', v_alloc_perm_kit, 'installed_quantity', 1))
    );
    RAISE EXCEPTION 'SECURITY TEST FAILED: Requester recorded equipment installation!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%only authorized Technicians%' THEN RAISE; END IF;
  END;

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_stock_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_stock_id::text, true);
  BEGIN
    PERFORM public.record_equipment_installation(
      v_req_perm.id, CURRENT_DATE, CURRENT_DATE, 'Eldoret', 'Completed & Activated', '', true,
      jsonb_build_array(jsonb_build_object('allocation_id', v_alloc_perm_kit, 'installed_quantity', 1))
    );
    RAISE EXCEPTION 'SECURITY TEST FAILED: Stock Controller recorded installation!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%only authorized Technicians%' THEN RAISE; END IF;
  END;

  -- Authorized Technician checks future dates, outcome/activation consistency, and early activation date
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_tech_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_tech_id::text, true);

  BEGIN
    PERFORM public.record_equipment_installation(
      v_req_perm.id, CURRENT_DATE + 1, NULL, 'Eldoret Site B - Roof Mast', 'Installed - Pending Activation', '', true,
      jsonb_build_array(jsonb_build_object('allocation_id', v_alloc_perm_kit, 'installed_quantity', 1))
    );
    RAISE EXCEPTION 'VALIDATION TEST FAILED: future installation_date was accepted!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%Installation date cannot be in the future%' THEN RAISE; END IF;
  END;

  BEGIN
    PERFORM public.record_equipment_installation(
      v_req_perm.id, CURRENT_DATE, CURRENT_DATE + 1, 'Eldoret Site B - Roof Mast', 'Completed & Activated', '', true,
      jsonb_build_array(jsonb_build_object('allocation_id', v_alloc_perm_kit, 'installed_quantity', 1))
    );
    RAISE EXCEPTION 'VALIDATION TEST FAILED: future activation_date was accepted!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%Activation date cannot be in the future%' THEN RAISE; END IF;
  END;

  BEGIN
    PERFORM public.record_equipment_installation(
      v_req_perm.id, CURRENT_DATE, NULL, 'Eldoret Site B - Roof Mast', 'Completed & Activated', '', true,
      jsonb_build_array(jsonb_build_object('allocation_id', v_alloc_perm_kit, 'installed_quantity', 1))
    );
    RAISE EXCEPTION 'VALIDATION TEST FAILED: Completed & Activated without activation_date was accepted!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%Activation date is required%' THEN RAISE; END IF;
  END;

  BEGIN
    PERFORM public.record_equipment_installation(
      v_req_perm.id, CURRENT_DATE, CURRENT_DATE, 'Eldoret Site B - Roof Mast', 'Installed - Pending Activation', '', true,
      jsonb_build_array(jsonb_build_object('allocation_id', v_alloc_perm_kit, 'installed_quantity', 1))
    );
    RAISE EXCEPTION 'VALIDATION TEST FAILED: Installed - Pending Activation with activation_date was accepted!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%Activation date must be omitted%' THEN RAISE; END IF;
  END;

  BEGIN
    PERFORM public.record_equipment_installation(
      v_req_perm.id, CURRENT_DATE, CURRENT_DATE - 1, 'Eldoret Site B - Roof Mast', 'Completed & Activated', '', true,
      jsonb_build_array(jsonb_build_object('allocation_id', v_alloc_perm_kit, 'installed_quantity', 1))
    );
    RAISE EXCEPTION 'VALIDATION TEST FAILED: activation_date earlier than installation_date was accepted!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%Activation date cannot be earlier%' THEN RAISE; END IF;
  END;

  -- Partial installation on v_req_perm: kit_2 (1) + 2 of 4 cables (leaves 2 cables Released)
  v_inst_1 := public.record_equipment_installation(
    v_req_perm.id,
    CURRENT_DATE,
    CURRENT_DATE,
    'Eldoret Site B - Roof Mast',
    'Partially Commissioned',
    'Primary UT & router commissioned; 2 spare cables remaining uninstalled.',
    true,
    jsonb_build_array(
      jsonb_build_object('allocation_id', v_alloc_perm_kit, 'installed_quantity', 1, 'item_notes', 'Roof mount aligned'),
      jsonb_build_object('allocation_id', v_alloc_perm_qty, 'installed_quantity', 2, 'item_notes', '2 cables terminated')
    )
  );
  IF v_inst_1 IS NULL OR COALESCE(v_inst_1.installation_ref, '') NOT LIKE 'TC-INST-%' THEN
    RAISE EXCEPTION 'INSTALLATION TEST FAILED: Missing TC-INST-XXXXXX reference.';
  END IF;

  -- Pending activation installation on 1 of the remaining 2 Released cables, then confirm activation later
  v_inst_pending := public.record_equipment_installation(
    v_req_perm.id,
    CURRENT_DATE - 1,
    NULL,
    'Eldoret Site B - Roof Mast',
    'Installed - Pending Activation',
    'Cable mounted awaiting NOC link cutover.',
    true,
    jsonb_build_array(
      jsonb_build_object('allocation_id', v_alloc_perm_qty, 'installed_quantity', 1, 'item_notes', 'Drop cable terminated')
    )
  );
  IF v_inst_pending IS NULL
     OR v_inst_pending.outcome IS DISTINCT FROM 'Installed - Pending Activation'
     OR v_inst_pending.activation_date IS NOT NULL THEN
    RAISE EXCEPTION 'PENDING ACTIVATION FAILED: Expected pending outcome with NULL activation_date.';
  END IF;

  -- Non-Technician CANNOT confirm activation
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_grw_req_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_grw_req_id::text, true);
  BEGIN
    PERFORM public.confirm_installation_activation(v_inst_pending.id, CURRENT_DATE, 'Unauthorized activate');
    RAISE EXCEPTION 'SECURITY TEST FAILED: Requester confirmed installation activation!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%only authorized Technicians%' THEN RAISE; END IF;
  END;

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_tech_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_tech_id::text, true);

  -- Confirming activation with future date or date < installation_date MUST fail
  BEGIN
    PERFORM public.confirm_installation_activation(v_inst_pending.id, CURRENT_DATE + 1, 'Future date');
    RAISE EXCEPTION 'VALIDATION TEST FAILED: Future activation date accepted in confirm_installation_activation!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%Activation date cannot be in the future%' THEN RAISE; END IF;
  END;

  BEGIN
    PERFORM public.confirm_installation_activation(v_inst_pending.id, CURRENT_DATE - 2, 'Before install date');
    RAISE EXCEPTION 'VALIDATION TEST FAILED: Activation before installation_date accepted in confirm_installation_activation!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%Activation date cannot be earlier%' THEN RAISE; END IF;
  END;

  -- Authorized Technician confirms activation & preserves immutable baseline + 2 events
  v_inst_pending := public.confirm_installation_activation(v_inst_pending.id, CURRENT_DATE, 'NOC link activated');
  IF v_inst_pending IS NULL
     OR v_inst_pending.outcome IS DISTINCT FROM 'Completed & Activated'
     OR v_inst_pending.initial_outcome IS DISTINCT FROM 'Installed - Pending Activation'
     OR v_inst_pending.activation_date IS DISTINCT FROM CURRENT_DATE THEN
    RAISE EXCEPTION 'ACTIVATION CONFIRMATION FAILED: Expected Completed & Activated preserving initial_outcome.';
  END IF;

  -- Second activation attempt on already-activated record MUST fail
  BEGIN
    PERFORM public.confirm_installation_activation(v_inst_pending.id, CURRENT_DATE, 'Duplicate activation');
    RAISE EXCEPTION 'WORKFLOW TEST FAILED: Duplicate activation confirmation succeeded!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%not pending activation%' THEN RAISE; END IF;
  END;

  EXECUTE 'RESET ROLE';
  SELECT count(*) INTO v_count
  FROM public.equipment_installation_events
  WHERE installation_id = v_inst_pending.id;
  IF v_count IS DISTINCT FROM 2 THEN
    RAISE EXCEPTION 'INSTALLATION EVENTS FAILED: Expected 2 events (INSTALLATION_RECORDED + ACTIVATION_CONFIRMED), got %.', v_count;
  END IF;

  -- Direct UPDATE on equipment_installations MUST fail even for superuser/trigger check under authenticated role
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_tech_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_tech_id::text, true);

  -- Complete installation on v_req_perm_past_due (all 2 cables Installed -> Released outstanding = 0)
  v_inst_past := public.record_equipment_installation(
    v_req_perm_past_due.id,
    CURRENT_DATE,
    CURRENT_DATE,
    'Naivasha Solar Substation',
    'Completed & Activated',
    'Full permanent installation commissioned.',
    true,
    jsonb_build_array(
      jsonb_build_object('allocation_id', v_alloc_past_qty, 'installed_quantity', 2, 'item_notes', 'Permanent run')
    )
  );

  -- Overlapping installation quantity MUST fail (only 1 Released cable remains on v_req_perm)
  BEGIN
    PERFORM public.record_equipment_installation(
      v_req_perm.id, CURRENT_DATE, CURRENT_DATE, 'Eldoret Site B - Roof Mast', 'Completed & Activated', '', true,
      jsonb_build_array(jsonb_build_object('allocation_id', v_alloc_perm_qty, 'installed_quantity', 2))
    );
    RAISE EXCEPTION 'INTEGRITY TEST FAILED: Overlapping installation quantity exceeded Released balance!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%Overlapping installation/return quantity blocked%' THEN RAISE; END IF;
  END;

  -- Verify deployment_location vs warehouse current_location stayed distinct
  EXECUTE 'RESET ROLE';
  SELECT * INTO v_check_kit2 FROM public.equipment_items WHERE id = v_kit_2.id;
  IF v_check_kit2 IS NULL
     OR v_check_kit2.status IS DISTINCT FROM 'Installed'
     OR v_check_kit2.current_location IS DISTINCT FROM 'Bay A2'
     OR v_check_kit2.deployment_location IS DISTINCT FROM 'Eldoret Site B - Roof Mast' THEN
    RAISE EXCEPTION 'CUSTODY TEST FAILED: Expected Installed at Eldoret Site B (warehouse Bay A2), got status=%, loc=%, deploy=%.',
      v_check_kit2.status, v_check_kit2.current_location, v_check_kit2.deployment_location;
  END IF;

  -- --------------------------------------------------------------------------
  -- 2B. Return Cancellation Pre-Gate (Allowed for Initiator/Admin; Blocked Post-Gate)
  -- --------------------------------------------------------------------------
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_tech_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_tech_id::text, true);

  v_ret_cancel := public.initiate_equipment_return(
    v_req_perm.id,
    'Initiated in error before site handoff',
    'Phase3 Technician',
    '+254710000002',
    'Cancel test',
    jsonb_build_array(
      jsonb_build_object('allocation_id', v_alloc_perm_qty, 'source_state', 'Released', 'returned_quantity', 1, 'reported_condition', 'Good')
    )
  );

  -- Non-initiator (Finance) CANNOT cancel
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_finance_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_finance_id::text, true);
  BEGIN
    PERFORM public.cancel_equipment_return(v_ret_cancel.id, 'Unauthorized cancel');
    RAISE EXCEPTION 'SECURITY TEST FAILED: Non-initiator cancelled return!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%only the return initiator or an Administrator%' THEN RAISE; END IF;
  END;

  -- Initiator CANNOT cancel without meaningful reason
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_tech_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_tech_id::text, true);
  BEGIN
    PERFORM public.cancel_equipment_return(v_ret_cancel.id, '');
    RAISE EXCEPTION 'VALIDATION TEST FAILED: Return cancelled without reason!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%Cancellation reason is required%' THEN RAISE; END IF;
  END;

  v_ret_cancel := public.cancel_equipment_return(v_ret_cancel.id, 'Duplicate dispatch ticket created by mistake');
  IF v_ret_cancel IS NULL OR v_ret_cancel.status IS DISTINCT FROM 'Cancelled' THEN
    RAISE EXCEPTION 'CANCEL TEST FAILED: Expected status Cancelled, got %.', v_ret_cancel.status;
  END IF;

  EXECUTE 'RESET ROLE';
  SELECT released_outstanding_qty INTO v_count FROM public.equipment_request_allocations WHERE id = v_alloc_perm_qty;
  IF v_count IS DISTINCT FROM 1 THEN
    RAISE EXCEPTION 'CANCEL RESTORE FAILED: Expected released_outstanding_qty = 1 after return cancellation, got %.', v_count;
  END IF;

  -- --------------------------------------------------------------------------
  -- 3. Return Initiation Authorization, Partial Return, Duplicate & Over-Qty Block,
  --    and Verification That Finance & MD Do NOT Approve or Receive Early Notices
  -- --------------------------------------------------------------------------
  -- Finance Manager CANNOT initiate return on another employee's request
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_finance_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_finance_id::text, true);

  BEGIN
    PERFORM public.initiate_equipment_return(
      v_req_trial.id, 'Unauthorized return', 'Finance', '', '',
      jsonb_build_array(jsonb_build_object('allocation_id', v_alloc_trial_kit, 'source_state', 'Released', 'returned_quantity', 1, 'reported_condition', 'Good'))
    );
    RAISE EXCEPTION 'SECURITY TEST FAILED: Finance Manager initiated a return on another user request!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%only the original requester or an authorized Technician%' THEN RAISE; END IF;
  END;

  -- Original requester (Growth) initiates partial return on v_req_trial: kit_1 (1) + 4 of 6 cables
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_grw_req_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_grw_req_id::text, true);

  v_ret_1 := public.initiate_equipment_return(
    v_req_trial.id,
    'Trial period completed; returning kit and 4 used cables',
    'Grace Wanjiku',
    '+254710000003',
    'Outer carton slightly scuffed in transit',
    jsonb_build_array(
      jsonb_build_object('allocation_id', v_alloc_trial_kit, 'source_state', 'Released', 'returned_quantity', 1, 'reported_condition', 'Fair', 'item_remarks', 'Minor housing scratch'),
      jsonb_build_object('allocation_id', v_alloc_trial_qty, 'source_state', 'Released', 'returned_quantity', 4, 'reported_condition', 'Good', 'item_remarks', '4 cables coiled')
    )
  );
  IF v_ret_1 IS NULL
     OR COALESCE(v_ret_1.return_ref, '') NOT LIKE 'TC-RET-%'
     OR v_ret_1.status IS DISTINCT FROM 'Awaiting Security Entry' THEN
    RAISE EXCEPTION 'RETURN INITIATION FAILED: Unexpected ref/status % / %.', v_ret_1.return_ref, v_ret_1.status;
  END IF;

  -- Duplicate return on kit_1 (now Pending Return) MUST fail
  BEGIN
    PERFORM public.initiate_equipment_return(
      v_req_trial.id, 'Duplicate attempt', 'Grace Wanjiku', '', '',
      jsonb_build_array(jsonb_build_object('allocation_id', v_alloc_trial_kit, 'source_state', 'Released', 'returned_quantity', 1, 'reported_condition', 'Good'))
    );
    RAISE EXCEPTION 'DUPLICATE TEST FAILED: Duplicate return initiated on Pending Return asset!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%Duplicate or over-quantity return blocked%' THEN RAISE; END IF;
  END;

  -- Over-quantity return on remaining Released cables (only 2 remain) MUST fail
  BEGIN
    PERFORM public.initiate_equipment_return(
      v_req_trial.id, 'Over-quantity attempt', 'Grace Wanjiku', '', '',
      jsonb_build_array(jsonb_build_object('allocation_id', v_alloc_trial_qty, 'source_state', 'Released', 'returned_quantity', 3, 'reported_condition', 'Good'))
    );
    RAISE EXCEPTION 'OVER-QTY TEST FAILED: Return quantity exceeded remaining Released allocation!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%Duplicate or over-quantity return blocked%' THEN RAISE; END IF;
  END;

  -- Stock Controller CANNOT confirm receipt BEFORE Security Entry Verification
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_stock_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_stock_id::text, true);

  SELECT id INTO v_ret1_item_kit FROM public.equipment_return_items WHERE return_id = v_ret_1.id AND equipment_item_id = v_kit_1.id;
  SELECT id INTO v_ret1_item_qty FROM public.equipment_return_items WHERE return_id = v_ret_1.id AND equipment_item_id = v_qty_cables.id;
  IF v_ret1_item_kit IS NULL OR v_ret1_item_qty IS NULL THEN
    RAISE EXCEPTION 'RETURN ITEMS MISSING: Expected return item IDs for v_ret_1.';
  END IF;

  BEGIN
    PERFORM public.confirm_equipment_return_receipt(
      v_ret_1.id,
      jsonb_build_array(
        jsonb_build_object('return_item_id', v_ret1_item_kit, 'available_qty', 1, 'under_maintenance_qty', 0, 'faulty_qty', 0, 'actual_condition', 'Good', 'storage_location', 'Bay A1')
      ),
      'Premature stock confirmation'
    );
    RAISE EXCEPTION 'WORKFLOW TEST FAILED: Stock Controller confirmed return before Security Entry Verification!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%Sequential return workflow enforced%' THEN RAISE; END IF;
  END;

  -- Finance Manager & MD MUST NOT have received return notifications at Initiation stage
  EXECUTE 'RESET ROLE';
  SELECT count(*) INTO v_count
  FROM public.notifications
  WHERE return_id = v_ret_1.id
    AND recipient_id IN (v_finance_id, v_md_id);
  IF v_count IS DISTINCT FROM 0 THEN
    RAISE EXCEPTION 'NOTIFICATION RULE FAILED: Finance/MD notified before Security & Stock confirmation!';
  END IF;

  -- --------------------------------------------------------------------------
  -- 4. Security Entry Verification, Masked ID Privacy, Duplicate Block,
  --    Shortfall Revert (Pending Return -> Released), and No Early Finance/MD Access
  -- --------------------------------------------------------------------------
  EXECUTE 'SET LOCAL ROLE authenticated';

  -- Finance Manager & MD CANNOT verify return security or confirm return receipt
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_finance_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_finance_id::text, true);

  BEGIN
    PERFORM public.verify_equipment_return_security(
      v_ret_1.id, 'Grace Wanjiku', 'NID-RET-554433', 'KDC 333C',
      jsonb_build_array(
        jsonb_build_object('return_item_id', v_ret1_item_kit, 'received_quantity', 1, 'physical_verified', true, 'serial_verified', true),
        jsonb_build_object('return_item_id', v_ret1_item_qty, 'received_quantity', 3, 'physical_verified', true, 'serial_verified', true)
      ),
      true, 'Unauthorized Finance gate verify'
    );
    RAISE EXCEPTION 'SECURITY TEST FAILED: Finance Manager verified Security return entry!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%only Security Officers%' THEN RAISE; END IF;
  END;

  -- Security Officer verifies v_ret_1: first verify NULL / false / wrong-type JSON confirmation bypasses are rejected!
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_security_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_security_id::text, true);

  -- Missing physical_verified property
  BEGIN
    PERFORM public.verify_equipment_return_security(
      v_ret_1.id, 'Grace Wanjiku', 'NID-RET-554433', 'KDC 333C',
      jsonb_build_array(
        jsonb_build_object('return_item_id', v_ret1_item_kit, 'received_quantity', 1, 'serial_verified', true),
        jsonb_build_object('return_item_id', v_ret1_item_qty, 'received_quantity', 3, 'physical_verified', true)
      ),
      true, 'Missing physical_verified'
    );
    RAISE EXCEPTION 'SECURITY TEST FAILED: Missing physical_verified bypassed Security verification!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%Physical count verification confirmation%' THEN RAISE; END IF;
  END;

  -- Explicit NULL physical_verified or string "true"
  BEGIN
    PERFORM public.verify_equipment_return_security(
      v_ret_1.id, 'Grace Wanjiku', 'NID-RET-554433', 'KDC 333C',
      jsonb_build_array(
        jsonb_build_object('return_item_id', v_ret1_item_kit, 'received_quantity', 1, 'physical_verified', NULL, 'serial_verified', true),
        jsonb_build_object('return_item_id', v_ret1_item_qty, 'received_quantity', 3, 'physical_verified', true)
      ),
      true, 'Null physical_verified'
    );
    RAISE EXCEPTION 'SECURITY TEST FAILED: JSON null physical_verified bypassed Security verification!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%Physical count verification confirmation%' THEN RAISE; END IF;
  END;

  BEGIN
    PERFORM public.verify_equipment_return_security(
      v_ret_1.id, 'Grace Wanjiku', 'NID-RET-554433', 'KDC 333C',
      jsonb_build_array(
        jsonb_build_object('return_item_id', v_ret1_item_kit, 'received_quantity', 1, 'physical_verified', 'true', 'serial_verified', true),
        jsonb_build_object('return_item_id', v_ret1_item_qty, 'received_quantity', 3, 'physical_verified', true)
      ),
      true, 'Wrong type physical_verified'
    );
    RAISE EXCEPTION 'SECURITY TEST FAILED: String physical_verified bypassed Security verification!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%Physical count verification confirmation%' THEN RAISE; END IF;
  END;

  -- Missing / null / false serial_verified on serialized item
  BEGIN
    PERFORM public.verify_equipment_return_security(
      v_ret_1.id, 'Grace Wanjiku', 'NID-RET-554433', 'KDC 333C',
      jsonb_build_array(
        jsonb_build_object('return_item_id', v_ret1_item_kit, 'received_quantity', 1, 'physical_verified', true),
        jsonb_build_object('return_item_id', v_ret1_item_qty, 'received_quantity', 3, 'physical_verified', true)
      ),
      true, 'Missing serial_verified'
    );
    RAISE EXCEPTION 'SECURITY TEST FAILED: Missing serial_verified on serialized item succeeded!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%Serial number verification confirmation%' THEN RAISE; END IF;
  END;

  BEGIN
    PERFORM public.verify_equipment_return_security(
      v_ret_1.id, 'Grace Wanjiku', 'NID-RET-554433', 'KDC 333C',
      jsonb_build_array(
        jsonb_build_object('return_item_id', v_ret1_item_kit, 'received_quantity', 1, 'physical_verified', true, 'serial_verified', false),
        jsonb_build_object('return_item_id', v_ret1_item_qty, 'received_quantity', 3, 'physical_verified', true)
      ),
      true, 'False serial_verified'
    );
    RAISE EXCEPTION 'SECURITY TEST FAILED: False serial_verified on serialized item succeeded!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%Serial number verification confirmation%' THEN RAISE; END IF;
  END;

  v_sec_res := public.verify_equipment_return_security(
    v_ret_1.id,
    'Grace Wanjiku',
    'NID-RET-554433',
    'KDC 333C',
    jsonb_build_array(
      jsonb_build_object('return_item_id', v_ret1_item_kit, 'received_quantity', 1, 'physical_verified', true, 'serial_verified', true, 'notes', 'Serials matched', 'extra_leak', 'NID-RET-554433'),
      jsonb_build_object('return_item_id', v_ret1_item_qty, 'received_quantity', 3, 'physical_verified', true, 'serial_verified', true, 'notes', 'Only 3 coils on vehicle')
    ),
    true,
    '3 of 4 cables received at gate; 1 cable missing from consignment'
  );

  -- Cancellation MUST FAIL once Security Entry Verification has occurred (even for Administrator)
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_admin_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_admin_id::text, true);
  BEGIN
    PERFORM public.cancel_equipment_return(v_ret_1.id, 'Too late to cancel');
    RAISE EXCEPTION 'WORKFLOW TEST FAILED: Admin cancelled return after Security Entry Verification!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%cannot be cancelled after Security Entry Verification%' THEN RAISE; END IF;
  END;

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_security_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_security_id::text, true);

  -- Duplicate Security Entry Verification MUST fail
  BEGIN
    PERFORM public.verify_equipment_return_security(
      v_ret_1.id, 'Grace Wanjiku', 'NID-RET-554433', 'KDC 333C',
      jsonb_build_array(
        jsonb_build_object('return_item_id', v_ret1_item_kit, 'received_quantity', 1, 'physical_verified', true, 'serial_verified', true)
      ),
      true, 'Duplicate gate check'
    );
    RAISE EXCEPTION 'SECURITY TEST FAILED: Duplicate Security entry verification succeeded!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%Duplicate entry verification blocked%' THEN RAISE; END IF;
  END;

  -- Privacy checks: non-Security/non-Admin CANNOT read return_security_id_records
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_finance_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_finance_id::text, true);

  SELECT count(*) INTO v_count FROM public.return_security_id_records;
  IF v_count IS DISTINCT FROM 0 THEN
    RAISE EXCEPTION 'PRIVACY TEST FAILED: Finance Manager read restricted return_security_id_records!';
  END IF;

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_grw_req_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_grw_req_id::text, true);

  SELECT count(*) INTO v_count FROM public.return_security_id_records;
  IF v_count IS DISTINCT FROM 0 THEN
    RAISE EXCEPTION 'PRIVACY TEST FAILED: Requester read restricted return_security_id_records!';
  END IF;

  -- Security & Admin CAN read return_security_id_records
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_security_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_security_id::text, true);
  SELECT count(*) INTO v_count FROM public.return_security_id_records WHERE return_id = v_ret_1.id AND returner_id_number = 'NID-RET-554433';
  IF v_count IS DISTINCT FROM 1 THEN
    RAISE EXCEPTION 'SECURITY TEST FAILED: Security Officer could not read return_security_id_records.';
  END IF;

  EXECUTE 'RESET ROLE';
  SELECT * INTO v_ver_row FROM public.return_security_verifications WHERE return_id = v_ret_1.id;
  IF v_ver_row IS NULL
     OR v_ver_row.returner_id_number IS NULL
     OR v_ver_row.returner_id_number = 'NID-RET-554433'
     OR COALESCE(v_ver_row.verified_items::text, '') LIKE '%NID-RET-554433%' THEN
    RAISE EXCEPTION 'PRIVACY TEST FAILED: return_security_verifications exposed full returner ID or missing verification row!';
  END IF;

  SELECT count(*) INTO v_count
  FROM public.audit_logs
  WHERE summary LIKE '%554433%'
     OR COALESCE(previous_values::text, '') LIKE '%554433%'
     OR COALESCE(new_values::text, '') LIKE '%554433%';
  IF v_count IS DISTINCT FROM 0 THEN
    RAISE EXCEPTION 'PRIVACY TEST FAILED: Full returner ID leaked into audit_logs!';
  END IF;

  SELECT count(*) INTO v_count
  FROM public.notifications
  WHERE return_id = v_ret_1.id AND recipient_id IN (v_finance_id, v_md_id);
  IF v_count IS DISTINCT FROM 0 THEN
    RAISE EXCEPTION 'NOTIFICATION RULE FAILED: Finance/MD notified before Stock Controller receipt confirmation!';
  END IF;

  -- Verify shortfall reverted 1 cable back to Released (released_outstanding_qty = 3, pending_return_released_qty = 3)
  SELECT released_outstanding_qty INTO v_count FROM public.equipment_request_allocations WHERE id = v_alloc_trial_qty;
  IF v_count IS DISTINCT FROM 3 THEN
    RAISE EXCEPTION 'SHORTFALL REVERT FAILED: Expected released_outstanding_qty = 3 after gate shortfall, got %.', v_count;
  END IF;

  -- --------------------------------------------------------------------------
  -- 5. Overdue Return Alerts & Permanent-Install Exemption (Before Final Return)
  -- --------------------------------------------------------------------------
  -- Deterministic settings inside this rolled-back fixture transaction.
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claims', json_build_object('sub',v_admin_id::text,'role','authenticated')::text,true);
  PERFORM set_config('request.jwt.claim.sub',v_admin_id::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM public.update_system_settings_phase5(jsonb_build_object(
    'system_timezone','UTC','overdue_reminder_enabled',true,'overdue_reminder_frequency_hours',24,
    'overdue_escalation_days',7,'email_notifications_enabled',true,'slack_notifications_enabled',true,
    'notification_event_preferences',jsonb_build_object('RETURN_OVERDUE',jsonb_build_object('in_app',true,'email',true,'slack',true))));
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_stock_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_stock_id::text, true);

  v_sync_count := public.sync_overdue_return_notifications();
  IF v_sync_count IS NULL OR v_sync_count < 1 THEN
    RAISE EXCEPTION 'OVERDUE TEST FAILED: Expected overdue alert for past-due Trial/Demo request.';
  END IF;

  -- Second sync must be deduplicated (0 new alerts)
  v_sync_count := public.sync_overdue_return_notifications();
  IF v_sync_count IS DISTINCT FROM 0 THEN
    RAISE EXCEPTION 'OVERDUE DEDUP FAILED: Expected 0 duplicate alerts on second sync, got %.', v_sync_count;
  END IF;

  -- Permanent completed installation v_req_perm_past_due MUST NEVER be flagged overdue
  EXECUTE 'RESET ROLE';
  SELECT count(*) INTO v_count FROM public.return_overdue_alerts WHERE request_id = v_req_perm_past_due.id;
  IF v_count IS DISTINCT FROM 0 THEN
    RAISE EXCEPTION 'OVERDUE RULE FAILED: Completed permanent installation was wrongly flagged overdue!';
  END IF;

  SELECT count(*) INTO v_count FROM public.return_overdue_alerts WHERE request_id = v_req_trial.id;
  IF v_count IS DISTINCT FROM 1 THEN
    RAISE EXCEPTION 'OVERDUE TEST FAILED: Expected 1 overdue alert row for v_req_trial.';
  END IF;

  -- Phase 6B additional assertions: first reminder and transactional outbox.
  IF NOT EXISTS (SELECT 1 FROM tcems_private.overdue_reminder_state WHERE request_id=v_req_trial.id AND reminder_seq=1 AND escalated_at IS NULL) THEN
    RAISE EXCEPTION '6B first reminder or escalation threshold incorrect';
  END IF;
  IF EXISTS (SELECT 1 FROM tcems_private.overdue_reminder_state WHERE request_id=v_req_perm_past_due.id) THEN
    RAISE EXCEPTION '6B permanent installation incorrectly scheduled';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.notifications WHERE request_id=v_req_trial.id AND recipient_id=v_grw_req_id AND type='RETURN_OVERDUE') THEN
    RAISE EXCEPTION '6B requester in-app notification missing';
  END IF;
  SELECT count(*) INTO v_b_count FROM public.notification_deliveries WHERE request_id=v_req_trial.id AND dedupe_key LIKE 'phase6:overdue:%';
  IF v_b_count < 2 THEN RAISE EXCEPTION '6B transactional email/Slack outbox missing'; END IF;
  IF EXISTS (SELECT 1 FROM public.notification_deliveries WHERE request_id=v_req_trial.id AND payload->>'overdueStage'='escalation') THEN
    RAISE EXCEPTION '6B escalation issued before threshold';
  END IF;
  IF has_function_privilege('authenticated','public.run_overdue_scheduler_phase6()','EXECUTE') OR
     has_function_privilege('anon','public.run_overdue_scheduler_phase6()','EXECUTE') OR
     has_function_privilege('authenticated','public.overdue_delivery_still_valid_phase6(uuid,uuid)','EXECUTE') THEN
    RAISE EXCEPTION '6B scheduler service RPC exposed';
  END IF;
  -- Advance only the fixture schedule's last reminder time, not the clock or equipment.
  UPDATE tcems_private.overdue_reminder_state SET last_reminder_at=clock_timestamp()-interval '25 hours' WHERE request_id=v_req_trial.id;
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claims',json_build_object('sub',v_admin_id::text,'role','authenticated')::text,true);
  PERFORM set_config('request.jwt.claim.sub',v_admin_id::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM public.update_system_settings_phase5(jsonb_build_object('overdue_reminder_enabled',false));
  EXECUTE 'RESET ROLE';
  EXECUTE 'SET LOCAL ROLE service_role';
  PERFORM set_config('request.jwt.claims','{"role":"service_role"}',true);
  PERFORM set_config('request.jwt.claim.sub','',true);
  PERFORM set_config('request.jwt.claim.role','service_role',true);
  IF public.run_overdue_scheduler_phase6() IS DISTINCT FROM 0 THEN RAISE EXCEPTION '6B disabled scheduler generated cycles'; END IF;
  EXECUTE 'RESET ROLE';
  IF NOT EXISTS (SELECT 1 FROM tcems_private.overdue_reminder_state WHERE request_id=v_req_trial.id AND reminder_seq=1 AND escalated_at IS NULL) THEN
    RAISE EXCEPTION '6B disabled scheduler mutated schedule';
  END IF;
  -- Re-enable and lower the threshold so the 3-day overdue fixture escalates now.
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claims',json_build_object('sub',v_admin_id::text,'role','authenticated')::text,true);
  PERFORM set_config('request.jwt.claim.sub',v_admin_id::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM public.update_system_settings_phase5(jsonb_build_object('overdue_reminder_enabled',true,'overdue_escalation_days',2,
    'notification_event_preferences',jsonb_build_object('RETURN_OVERDUE',jsonb_build_object('in_app',true,'email',false,'slack',true))));
  EXECUTE 'RESET ROLE';
  EXECUTE 'SET LOCAL ROLE service_role';
  PERFORM set_config('request.jwt.claims','{"role":"service_role"}',true);
  PERFORM set_config('request.jwt.claim.sub','',true);
  PERFORM set_config('request.jwt.claim.role','service_role',true);
  IF public.run_overdue_scheduler_phase6() < 2 THEN RAISE EXCEPTION '6B scheduled reminder and escalation missing'; END IF;
  IF public.run_overdue_scheduler_phase6() IS DISTINCT FROM 0 THEN RAISE EXCEPTION '6B duplicate cycle'; END IF;
  EXECUTE 'RESET ROLE';
  IF NOT EXISTS (SELECT 1 FROM tcems_private.overdue_reminder_state WHERE request_id=v_req_trial.id AND reminder_seq=2 AND escalated_at IS NOT NULL) THEN
    RAISE EXCEPTION '6B recurrence/escalation state incorrect';
  END IF;
  IF EXISTS (SELECT 1 FROM public.notification_deliveries WHERE request_id=v_req_trial.id AND channel='email' AND (payload->>'overdueStage'='escalation' OR dedupe_key LIKE '%:reminder:2:email:%')) THEN
    RAISE EXCEPTION '6B disabled email channel queued a message';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.notifications WHERE request_id=v_req_trial.id AND recipient_id=v_md_id AND type='RETURN_OVERDUE' AND title LIKE 'Management escalation:%') THEN
    RAISE EXCEPTION '6B management escalation notification missing';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.audit_logs WHERE action='OVERDUE_RETURN_ALERTED' AND actor_id IS NULL AND actor_role='System' AND new_values->>'request_ref'=v_req_trial.request_ref) THEN
    RAISE EXCEPTION '6B scheduled system audit missing';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM tcems_private.overdue_scheduler_health WHERE id=1 AND last_run_source='scheduled' AND last_cycle_count=0 AND enabled_at_last_run) THEN
    RAISE EXCEPTION '6B scheduler heartbeat missing';
  END IF;
  SELECT id INTO v_b_delivery FROM public.notification_deliveries WHERE request_id=v_req_trial.id AND channel='slack' AND payload->>'overdueStage'='escalation' LIMIT 1;
  IF v_b_delivery IS NULL THEN RAISE EXCEPTION '6B Slack escalation outbox missing'; END IF;
  EXECUTE 'SET LOCAL ROLE service_role';
  SELECT claim_token INTO v_b_token FROM public.claim_notification_delivery_phase6(v_b_delivery);
  IF v_b_token IS NULL OR public.overdue_delivery_still_valid_phase6(v_b_delivery,v_b_token) IS DISTINCT FROM true OR
     public.overdue_delivery_still_valid_phase6(v_b_delivery,gen_random_uuid()) IS DISTINCT FROM false THEN
    RAISE EXCEPTION '6B claim eligibility or stale-token check failed';
  END IF;
  EXECUTE 'RESET ROLE';
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  -- Keep the claimed fixture for a final stale-delivery assertion after complete return.

  -- --------------------------------------------------------------------------
  -- 6. Stock Controller Confirmation: Damaged Guard, Per-Classification Conditions
  --    & Storage Locations, Parent Batch Integrity & Serialized Reallocation
  -- --------------------------------------------------------------------------
  EXECUTE 'SET LOCAL ROLE authenticated';

  -- Finance Manager & MD CANNOT confirm/approve returns
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_md_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_md_id::text, true);
  BEGIN
    PERFORM public.confirm_equipment_return_receipt(
      v_ret_1.id,
      jsonb_build_array(
        jsonb_build_object('return_item_id', v_ret1_item_kit, 'available_qty', 0, 'under_maintenance_qty', 1, 'faulty_qty', 0, 'actual_condition', 'Damaged', 'storage_location', 'Quarantine'),
        jsonb_build_object('return_item_id', v_ret1_item_qty, 'available_qty', 3, 'under_maintenance_qty', 0, 'faulty_qty', 0, 'actual_condition', 'Good', 'storage_location', 'Bin B4')
      ),
      'MD attempt'
    );
    RAISE EXCEPTION 'SECURITY TEST FAILED: Managing Director confirmed a return receipt!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%only Stock Controllers%' THEN RAISE; END IF;
  END;

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_stock_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_stock_id::text, true);

  -- Damaged equipment CANNOT be restored to Available (even via per-bucket available_condition override)
  BEGIN
    PERFORM public.confirm_equipment_return_receipt(
      v_ret_1.id,
      jsonb_build_array(
        jsonb_build_object('return_item_id', v_ret1_item_kit, 'available_qty', 1, 'under_maintenance_qty', 0, 'faulty_qty', 0, 'actual_condition', 'Damaged', 'storage_location', 'Bay A1'),
        jsonb_build_object('return_item_id', v_ret1_item_qty, 'available_qty', 3, 'under_maintenance_qty', 0, 'faulty_qty', 0, 'actual_condition', 'Good', 'storage_location', 'Bin B4')
      ),
      'Trying to put damaged kit into Available'
    );
    RAISE EXCEPTION 'CONDITION GUARD FAILED: Damaged equipment was allowed into Available stock!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%Damaged equipment blocked%' THEN RAISE; END IF;
  END;

  BEGIN
    PERFORM public.confirm_equipment_return_receipt(
      v_ret_1.id,
      jsonb_build_array(
        jsonb_build_object('return_item_id', v_ret1_item_kit, 'available_qty', 0, 'under_maintenance_qty', 1, 'faulty_qty', 0, 'maintenance_condition', 'Damaged', 'maintenance_location', 'Maint Bay M1'),
        jsonb_build_object('return_item_id', v_ret1_item_qty, 'available_qty', 1, 'under_maintenance_qty', 1, 'faulty_qty', 1, 'available_condition', 'Damaged', 'available_location', 'Rack A1', 'maintenance_condition', 'Fair', 'maintenance_location', 'Maint Bay M2', 'faulty_condition', 'Damaged', 'faulty_location', 'Quarantine Q9')
      ),
      'Trying to hide Damaged in available_condition'
    );
    RAISE EXCEPTION 'CONDITION GUARD FAILED: Damaged available_condition bypassed Damaged equipment block!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%Damaged equipment blocked%' THEN RAISE; END IF;
  END;

  -- Valid Stock Controller confirmation with SEPARATE conditions & storage locations per bucket:
  -- 1 Available (New @ Rack A1), 1 Under Maintenance (Fair @ Maint Bay M2), 1 Faulty (Damaged @ Quarantine Q9)
  v_ret_1 := public.confirm_equipment_return_receipt(
    v_ret_1.id,
    jsonb_build_array(
      jsonb_build_object(
        'return_item_id', v_ret1_item_kit,
        'available_qty', 0, 'under_maintenance_qty', 1, 'faulty_qty', 0,
        'maintenance_condition', 'Damaged', 'maintenance_location', 'Maintenance Bay M1',
        'discrepancy_notes', 'Power port bent; sent to maintenance', 'inspection_notes', 'Requires port replacement'
      ),
      jsonb_build_object(
        'return_item_id', v_ret1_item_qty,
        'available_qty', 1, 'under_maintenance_qty', 1, 'faulty_qty', 1,
        'available_condition', 'New', 'available_location', 'Rack A1',
        'maintenance_condition', 'Fair', 'maintenance_location', 'Maint Bay M2',
        'faulty_condition', 'Damaged', 'faulty_location', 'Quarantine Q9',
        'discrepancy_notes', '', 'inspection_notes', '1 mint cable to Rack A1, 1 nicked jacket to Maint Bay M2, 1 severed to Quarantine Q9'
      )
    ),
    'Inspected and segregated mixed return batch with per-bucket locations and conditions.'
  );

  IF v_ret_1 IS NULL
     OR v_ret_1.status IS DISTINCT FROM 'Completed with Discrepancy'
     OR v_ret_1.has_discrepancy IS DISTINCT FROM true
     OR COALESCE(v_ret_1.discrepancy_summary, '') NOT LIKE '%shortfall%' THEN
    RAISE EXCEPTION 'RETURN COMPLETION FAILED: Expected Completed with Discrepancy (quantity shortfall) for v_ret_1, got status=% / summary=%.', v_ret_1.status, v_ret_1.discrepancy_summary;
  END IF;

  -- Verify Finance Manager & MD ARE NOW notified AFTER Stock Controller confirmation!
  EXECUTE 'RESET ROLE';
  SELECT count(*) INTO v_count
  FROM public.notifications
  WHERE return_id = v_ret_1.id
    AND recipient_id IN (v_finance_id, v_md_id)
    AND type = 'RETURN_DISCREPANCY';
  IF v_count IS DISTINCT FROM 2 THEN
    RAISE EXCEPTION 'NOTIFICATION TEST FAILED: Expected both Finance Manager and MD notified after completed return (got %).', v_count;
  END IF;

  SELECT * INTO v_check_kit1 FROM public.equipment_items WHERE id = v_kit_1.id;
  IF v_check_kit1 IS NULL
     OR v_check_kit1.status IS DISTINCT FROM 'Under Maintenance'
     OR v_check_kit1.current_location IS DISTINCT FROM 'Maintenance Bay M1'
     OR v_check_kit1.condition IS DISTINCT FROM 'Damaged'
     OR v_check_kit1.deployment_location IS NOT NULL THEN
    RAISE EXCEPTION 'RETURN STATE FAILED (kit_1): Expected Under Maintenance (Damaged) at Maintenance Bay M1 with cleared deployment_location, got % / % / % / %.',
      v_check_kit1.status, v_check_kit1.condition, v_check_kit1.current_location, v_check_kit1.deployment_location;
  END IF;

  -- Verify per-bucket return line columns were persisted accurately
  SELECT * INTO v_ret1_item_row FROM public.equipment_return_items WHERE id = v_ret1_item_qty;
  IF v_ret1_item_row IS NULL
     OR v_ret1_item_row.available_condition IS DISTINCT FROM 'New'
     OR v_ret1_item_row.available_storage_location IS DISTINCT FROM 'Rack A1'
     OR v_ret1_item_row.maintenance_condition IS DISTINCT FROM 'Fair'
     OR v_ret1_item_row.maintenance_storage_location IS DISTINCT FROM 'Maint Bay M2'
     OR v_ret1_item_row.faulty_condition IS DISTINCT FROM 'Damaged'
     OR v_ret1_item_row.faulty_storage_location IS DISTINCT FROM 'Quarantine Q9' THEN
    RAISE EXCEPTION 'BUCKET PERSISTENCE FAILED: Per-classification conditions/locations did not persist on equipment_return_items!';
  END IF;

  -- Verify batch partitioning integrity on v_qty_cables:
  -- Parent batch MUST preserve its original condition ('New') and warehouse storage ('Bin B4') with 17 remaining units,
  -- while 3 separate child partitions hold Available(New/Rack A1), Under Maintenance(Fair/Maint Bay M2), and Faulty(Damaged/Quarantine Q9)!
  SELECT * INTO v_check_qty FROM public.equipment_items WHERE id = v_qty_cables.id;
  IF v_check_qty IS NULL
     OR v_check_qty.condition IS DISTINCT FROM 'New'
     OR v_check_qty.current_location IS DISTINCT FROM 'Bin B4'
     OR v_check_qty.quantity IS DISTINCT FROM 17 THEN
    RAISE EXCEPTION 'BATCH PARTITION FAILED: Parent batch mutated or quantity wrong (cond=%, loc=%, qty=%).',
      v_check_qty.condition, v_check_qty.current_location, v_check_qty.quantity;
  END IF;

  SELECT * INTO v_child_avail FROM public.equipment_items WHERE parent_batch_item_id = v_qty_cables.id AND status = 'Available';
  SELECT * INTO v_child_maint FROM public.equipment_items WHERE parent_batch_item_id = v_qty_cables.id AND status = 'Under Maintenance';
  SELECT * INTO v_child_faulty FROM public.equipment_items WHERE parent_batch_item_id = v_qty_cables.id AND status = 'Faulty';
  IF v_child_avail IS NULL OR v_child_avail.quantity IS DISTINCT FROM 1 OR v_child_avail.condition IS DISTINCT FROM 'New' OR v_child_avail.current_location IS DISTINCT FROM 'Rack A1' THEN
    RAISE EXCEPTION 'CHILD PARTITION FAILED (Available): Expected 1 New unit at Rack A1.';
  END IF;
  IF v_child_maint IS NULL OR v_child_maint.quantity IS DISTINCT FROM 1 OR v_child_maint.condition IS DISTINCT FROM 'Fair' OR v_child_maint.current_location IS DISTINCT FROM 'Maint Bay M2' THEN
    RAISE EXCEPTION 'CHILD PARTITION FAILED (Under Maintenance): Expected 1 Fair unit at Maint Bay M2.';
  END IF;
  IF v_child_faulty IS NULL OR v_child_faulty.quantity IS DISTINCT FROM 1 OR v_child_faulty.condition IS DISTINCT FROM 'Damaged' OR v_child_faulty.current_location IS DISTINCT FROM 'Quarantine Q9' THEN
    RAISE EXCEPTION 'CHILD PARTITION FAILED (Faulty): Expected 1 Damaged unit at Quarantine Q9.';
  END IF;

  -- --------------------------------------------------------------------------
  -- 6B. Warehouse Return Discrepancy Hold (Security Count > Warehouse Count),
  --     Permanent Write-Off Disabled Enforcement & Physical Recovery
  -- --------------------------------------------------------------------------
  EXECUTE 'SET LOCAL ROLE authenticated';

  -- Serialized discrepancy on v_req_disc (v_kit_3): Security receives 1, Stock confirms 0 -> Held in Pending Return!
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_grw_req_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_grw_req_id::text, true);
  v_ret_disc_ser := public.initiate_equipment_return(
    v_req_disc.id, 'Rental ended', 'Grace Wanjiku', '+254710000003', 'Returning kit_3',
    jsonb_build_array(jsonb_build_object('allocation_id', v_alloc_disc_kit, 'source_state', 'Released', 'returned_quantity', 1, 'reported_condition', 'Good'))
  );
  SELECT id INTO v_ret_disc_item_kit FROM public.equipment_return_items WHERE return_id = v_ret_disc_ser.id;
  IF v_ret_disc_item_kit IS NULL THEN
    RAISE EXCEPTION 'DISCREPANCY SETUP FAILED: Missing v_ret_disc_item_kit.';
  END IF;

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_security_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_security_id::text, true);
  PERFORM public.verify_equipment_return_security(
    v_ret_disc_ser.id, 'Grace Wanjiku', 'NID-P3-111', 'KDA 111A',
    jsonb_build_array(jsonb_build_object('return_item_id', v_ret_disc_item_kit, 'received_quantity', 1, 'physical_verified', true, 'serial_verified', true)),
    true, 'Gate verified kit_3'
  );

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_stock_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_stock_id::text, true);
  v_ret_disc_ser := public.confirm_equipment_return_receipt(
    v_ret_disc_ser.id,
    jsonb_build_array(
      jsonb_build_object(
        'return_item_id', v_ret_disc_item_kit,
        'available_qty', 0, 'under_maintenance_qty', 0, 'faulty_qty', 0,
        'actual_condition', 'Good', 'storage_location', 'Discrepancy Hold',
        'discrepancy_notes', 'Received at gate but missing during warehouse cage intake'
      )
    ),
    'Warehouse count shortfall hold test'
  );

  IF v_ret_disc_ser IS NULL
     OR v_ret_disc_ser.status IS DISTINCT FROM 'Completed with Discrepancy'
     OR v_ret_disc_ser.has_discrepancy IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'DISCREPANCY STATUS FAILED: Expected Completed with Discrepancy for v_ret_disc_ser, got %.', v_ret_disc_ser.status;
  END IF;

  -- Verify v_kit_3 stays in Pending Return (NEVER reverted to Released) and allocation discrepancy_pending_qty = 1
  EXECUTE 'RESET ROLE';
  SELECT * INTO v_check_kit3 FROM public.equipment_items WHERE id = v_kit_3.id;
  IF v_check_kit3 IS NULL OR v_check_kit3.status IS DISTINCT FROM 'Pending Return' THEN
    RAISE EXCEPTION 'DISCREPANCY HOLD FAILED: Expected kit_3 to stay in Pending Return, got %.', v_check_kit3.status;
  END IF;
  SELECT discrepancy_pending_qty INTO v_count FROM public.equipment_request_allocations WHERE id = v_alloc_disc_kit;
  IF v_count IS DISTINCT FROM 1 THEN
    RAISE EXCEPTION 'DISCREPANCY HOLD FAILED: Expected discrepancy_pending_qty = 1, got %.', v_count;
  END IF;
  SELECT * INTO v_disc_ser_row FROM public.return_discrepancies WHERE return_id = v_ret_disc_ser.id;
  IF v_disc_ser_row IS NULL OR v_disc_ser_row.status IS DISTINCT FROM 'Open' OR v_disc_ser_row.discrepancy_quantity IS DISTINCT FROM 1 THEN
    RAISE EXCEPTION 'DISCREPANCY RECORD FAILED: Expected Open discrepancy row for kit_3.';
  END IF;

  -- Verify held kit_3 CANNOT be re-returned or re-allocated while Open discrepancy exists
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_grw_req_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_grw_req_id::text, true);
  BEGIN
    PERFORM public.initiate_equipment_return(
      v_req_disc.id, 'Attempt duplicate return during hold', 'Grace Wanjiku', '', '',
      jsonb_build_array(jsonb_build_object('allocation_id', v_alloc_disc_kit, 'source_state', 'Released', 'returned_quantity', 1, 'reported_condition', 'Good'))
    );
    RAISE EXCEPTION 'DISCREPANCY GUARD FAILED: Held Pending Return item allowed duplicate return initiation!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%Duplicate or over-quantity return blocked%' THEN RAISE; END IF;
  END;

  -- Finance Manager CANNOT resolve return discrepancy
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_finance_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_finance_id::text, true);
  BEGIN
    PERFORM public.resolve_return_discrepancy(v_disc_ser_row.id, 'Recovered to Available', 'Unauthorized resolve', 'Good', 'Bay A3');
    RAISE EXCEPTION 'SECURITY TEST FAILED: Finance Manager resolved return discrepancy!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%only Stock Controllers or Administrators%' THEN RAISE; END IF;
  END;

  -- Stock Controller recovers v_kit_3 to Available (Bay A3), freeing allocation_status -> 'Returned'!
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_stock_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_stock_id::text, true);
  v_disc_ser_row := public.resolve_return_discrepancy(
    v_disc_ser_row.id, 'Recovered to Available', 'Located in secondary receiving cage', 'Good', 'Bay A3'
  );
  IF v_disc_ser_row IS NULL OR v_disc_ser_row.status IS DISTINCT FROM 'Resolved' THEN
    RAISE EXCEPTION 'DISCREPANCY RESOLVE FAILED: Expected Resolved status.';
  END IF;

  EXECUTE 'RESET ROLE';
  SELECT * INTO v_check_kit3 FROM public.equipment_items WHERE id = v_kit_3.id;
  IF v_check_kit3 IS NULL
     OR v_check_kit3.status IS DISTINCT FROM 'Available'
     OR v_check_kit3.current_location IS DISTINCT FROM 'Bay A3'
     OR v_check_kit3.deployment_location IS NOT NULL THEN
    RAISE EXCEPTION 'DISCREPANCY RECOVERY FAILED: Expected kit_3 Available at Bay A3 with cleared deployment_location, got % / % / %.',
      v_check_kit3.status, v_check_kit3.current_location, v_check_kit3.deployment_location;
  END IF;

  -- Quantity warehouse shortfall on 2 of the 3 remaining Released cables of v_req_trial:
  -- Verify Permanent Write-Off is DISABLED (item stays Open in Pending Return until physically recovered!)
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_grw_req_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_grw_req_id::text, true);
  v_ret_2 := public.initiate_equipment_return(
    v_req_trial.id, 'Final trial cable return', 'Grace Wanjiku', '+254710000003', '2 cables',
    jsonb_build_array(jsonb_build_object('allocation_id', v_alloc_trial_qty, 'source_state', 'Released', 'returned_quantity', 2, 'reported_condition', 'Good'))
  );
  SELECT id INTO v_ret2_item_qty FROM public.equipment_return_items WHERE return_id = v_ret_2.id;
  IF v_ret2_item_qty IS NULL THEN
    RAISE EXCEPTION 'RETURN ITEM MISSING: Expected v_ret2_item_qty.';
  END IF;

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_security_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_security_id::text, true);
  PERFORM public.verify_equipment_return_security(
    v_ret_2.id, 'Grace Wanjiku', 'NID-P3-111', 'KDA 111A',
    jsonb_build_array(jsonb_build_object('return_item_id', v_ret2_item_qty, 'received_quantity', 2, 'physical_verified', true, 'serial_verified', true)),
    true, '2 cables at gate'
  );

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_stock_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_stock_id::text, true);
  v_ret_2 := public.confirm_equipment_return_receipt(
    v_ret_2.id,
    jsonb_build_array(
      jsonb_build_object(
        'return_item_id', v_ret2_item_qty,
        'available_qty', 1, 'under_maintenance_qty', 0, 'faulty_qty', 0,
        'actual_condition', 'New', 'storage_location', 'Bin B4',
        'discrepancy_notes', '1 of 2 gate-received cables missing prior to binning'
      )
    ),
    '1 confirmed, 1 held in discrepancy'
  );

  IF v_ret_2 IS NULL
     OR v_ret_2.status IS DISTINCT FROM 'Completed with Discrepancy'
     OR v_ret_2.has_discrepancy IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'QUANTITY DISCREPANCY STATUS FAILED: Expected Completed with Discrepancy for v_ret_2, got %.', v_ret_2.status;
  END IF;

  SELECT * INTO v_disc_qty_row FROM public.return_discrepancies WHERE return_id = v_ret_2.id;
  IF v_disc_qty_row IS NULL OR v_disc_qty_row.status IS DISTINCT FROM 'Open' OR v_disc_qty_row.discrepancy_quantity IS DISTINCT FROM 1 THEN
    RAISE EXCEPTION 'DISCREPANCY RECORD FAILED: Expected Open quantity discrepancy row for v_ret_2.';
  END IF;

  -- Negative Test 1: resolve_return_discrepancy MUST reject 'Confirmed Lost / Written Off'
  BEGIN
    PERFORM public.resolve_return_discrepancy(
      v_disc_qty_row.id, 'Confirmed Lost / Written Off', 'Attempt unauthorized permanent write-off'
    );
    RAISE EXCEPTION 'WRITE-OFF POLICY FAILED: Confirmed Lost / Written Off was permitted by resolve_return_discrepancy!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%Permanent equipment write-off is disabled%' THEN RAISE; END IF;
  END;

  -- Confirm discrepancy remains Open in Pending Return reconciliation with zero write-off
  EXECUTE 'RESET ROLE';
  SELECT * INTO v_disc_qty_row FROM public.return_discrepancies WHERE id = v_disc_qty_row.id;
  IF v_disc_qty_row.status IS DISTINCT FROM 'Open' OR v_disc_qty_row.resolved_written_off_qty IS DISTINCT FROM 0 THEN
    RAISE EXCEPTION 'WRITE-OFF GUARD FAILED: Discrepancy mutated after rejected write-off attempt!';
  END IF;
  SELECT pending_return_quantity, available_quantity INTO v_count, v_avail_parent_before
  FROM public.equipment_items WHERE id = v_qty_cables.id;
  IF v_count IS DISTINCT FROM 1 THEN
    RAISE EXCEPTION 'WRITE-OFF GUARD FAILED: Expected 1 unit held in Pending Return on v_qty_cables, got %.', v_count;
  END IF;

  -- Negative Test 2: private write-off helper & CHECK constraints block write-offs directly
  BEGIN
    PERFORM tcems_private.write_off_quantity_pending_return(v_qty_cables.id, 1, 'Direct helper bypass', v_admin_id);
    RAISE EXCEPTION 'WRITE-OFF POLICY FAILED: write_off_quantity_pending_return executed!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%Permanent equipment write-off is disabled%' THEN RAISE; END IF;
  END;

  PERFORM tcems_private.enter_workflow_rpc('test_no_writeoff_constraint');
  BEGIN
    UPDATE public.return_discrepancies
    SET resolution_disposition = 'Confirmed Lost / Written Off', resolved_written_off_qty = 1
    WHERE id = v_disc_qty_row.id;
    RAISE EXCEPTION 'CONSTRAINT TEST FAILED: return_discrepancies allowed Confirmed Lost / Written Off!';
  EXCEPTION
    WHEN check_violation THEN NULL;
  END;
  PERFORM tcems_private.exit_workflow_rpc();

  -- Resolve missing cable cleanly once physically located & returned to parent Bin B4 (Recovered to Available)
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_stock_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_stock_id::text, true);
  v_disc_qty_row := public.resolve_return_discrepancy(
    v_disc_qty_row.id, 'Recovered to Available', 'Cable recovered from receiving dock and returned to Bin B4', 'New', 'Bin B4'
  );
  IF v_disc_qty_row IS NULL
     OR v_disc_qty_row.status IS DISTINCT FROM 'Resolved'
     OR v_disc_qty_row.resolved_available_qty IS DISTINCT FROM 1
     OR v_disc_qty_row.resolved_written_off_qty IS DISTINCT FROM 0 THEN
    RAISE EXCEPTION 'DISCREPANCY RECOVERY FAILED: Expected Resolved (1 Available, 0 Written Off).';
  END IF;

  EXECUTE 'RESET ROLE';
  SELECT pending_return_quantity, available_quantity INTO v_count, v_avail_parent_after
  FROM public.equipment_items WHERE id = v_qty_cables.id;
  IF v_count IS DISTINCT FROM 0 OR v_avail_parent_after IS DISTINCT FROM (v_avail_parent_before + 1) THEN
    RAISE EXCEPTION 'PARENT REINTEGRATION FAILED: Expected pending_return=0 and available incremented by 1 (% -> %).', v_avail_parent_before, v_avail_parent_after;
  END IF;

  -- Original allocation = 6 cables. Return 1 confirmed 3 (1 shortfall reverted), Return 2 confirmed 1 + 1 discrepancy recovered = 5 returned.
  -- Therefore 1 cable MUST remain Released (released_outstanding_qty = 1) and allocation_status MUST stay 'Released'!
  SELECT * INTO v_alloc_check FROM public.equipment_request_allocations WHERE id = v_alloc_trial_qty;
  IF v_alloc_check.id IS NULL
     OR v_alloc_check.released_outstanding_qty IS DISTINCT FROM 1
     OR v_alloc_check.discrepancy_pending_qty IS DISTINCT FROM 0
     OR v_alloc_check.returned_total_qty IS DISTINCT FROM 5
     OR v_alloc_check.allocation_status IS DISTINCT FROM 'Released'
     OR (
       v_alloc_check.released_outstanding_qty
       + v_alloc_check.installed_active_qty
       + v_alloc_check.pending_return_released_qty
       + v_alloc_check.pending_return_installed_qty
       + v_alloc_check.discrepancy_pending_qty
       + v_alloc_check.returned_total_qty
     ) IS DISTINCT FROM v_alloc_check.allocated_quantity THEN
    RAISE EXCEPTION 'ALLOCATION BALANCE FAILED after discrepancy recovery: expected released=1, returned=5, status=Released (got released=%, disc=%, returned=%, status=%).',
      v_alloc_check.released_outstanding_qty, v_alloc_check.discrepancy_pending_qty, v_alloc_check.returned_total_qty, v_alloc_check.allocation_status;
  END IF;

  -- Now complete the return of the final 1 outstanding cable before verifying allocation closure ('Returned')
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_grw_req_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_grw_req_id::text, true);

  v_ret_3 := public.initiate_equipment_return(
    v_req_trial.id, 'Final 1 outstanding trial cable return', 'Grace Wanjiku', '+254710000003', 'Final cable returned',
    jsonb_build_array(jsonb_build_object('allocation_id', v_alloc_trial_qty, 'source_state', 'Released', 'returned_quantity', 1, 'reported_condition', 'New'))
  );
  SELECT id INTO v_ret3_item_qty FROM public.equipment_return_items WHERE return_id = v_ret_3.id;
  IF v_ret3_item_qty IS NULL THEN
    RAISE EXCEPTION 'RETURN ITEM MISSING: Expected v_ret3_item_qty.';
  END IF;

  EXECUTE 'RESET ROLE';
  SELECT * INTO v_alloc_check FROM public.equipment_request_allocations WHERE id = v_alloc_trial_qty;
  IF v_alloc_check.released_outstanding_qty IS DISTINCT FROM 0
     OR v_alloc_check.pending_return_released_qty IS DISTINCT FROM 1
     OR v_alloc_check.returned_total_qty IS DISTINCT FROM 5
     OR v_alloc_check.allocation_status IS DISTINCT FROM 'Released' THEN
    RAISE EXCEPTION 'MID-RETURN BALANCE FAILED: Expected released=0, pending_return=1, returned=5, status=Released.';
  END IF;

  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_security_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_security_id::text, true);
  PERFORM public.verify_equipment_return_security(
    v_ret_3.id, 'Grace Wanjiku', 'NID-P3-111', 'KDA 111A',
    jsonb_build_array(jsonb_build_object('return_item_id', v_ret3_item_qty, 'received_quantity', 1, 'physical_verified', true, 'serial_verified', true)),
    true, 'Final 1 cable received at gate'
  );

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_stock_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_stock_id::text, true);
  v_ret_3 := public.confirm_equipment_return_receipt(
    v_ret_3.id,
    jsonb_build_array(
      jsonb_build_object(
        'return_item_id', v_ret3_item_qty,
        'available_qty', 1, 'under_maintenance_qty', 0, 'faulty_qty', 0,
        'available_condition', 'New', 'available_location', 'Bin B4'
      )
    ),
    'Final 1 cable confirmed and restored to Bin B4'
  );
  IF v_ret_3 IS NULL
     OR v_ret_3.status IS DISTINCT FROM 'Completed'
     OR v_ret_3.has_discrepancy IS DISTINCT FROM false
     OR COALESCE(v_ret_3.discrepancy_summary, '') IS DISTINCT FROM '' THEN
    RAISE EXCEPTION 'FINAL CABLE RETURN FAILED: Expected clean Completed status for v_ret_3 (isolated from prior v_ret_1/v_ret_2 discrepancies), got status=% / has_discrepancy=% / summary=%.',
      v_ret_3.status, v_ret_3.has_discrepancy, v_ret_3.discrepancy_summary;
  END IF;

  EXECUTE 'RESET ROLE';
  SELECT count(*) INTO v_count FROM public.return_discrepancies WHERE return_id = v_ret_3.id;
  IF v_count IS DISTINCT FROM 0 THEN
    RAISE EXCEPTION 'FINAL CABLE RETURN FAILED: Expected 0 return_discrepancies for clean return v_ret_3, got %.', v_count;
  END IF;
  SELECT * INTO v_check_qty FROM public.equipment_items WHERE id = v_qty_cables.id;
  IF v_check_qty.id IS NULL
     OR v_check_qty.pending_return_quantity IS DISTINCT FROM 0
     OR v_check_qty.available_quantity IS DISTINCT FROM (v_avail_parent_after + 1)
     OR v_check_qty.quantity IS DISTINCT FROM (
       v_check_qty.available_quantity + v_check_qty.reserved_quantity + v_check_qty.released_quantity
       + v_check_qty.installed_quantity + v_check_qty.pending_return_quantity
       + v_check_qty.under_maintenance_quantity + v_check_qty.faulty_quantity
     ) THEN
    RAISE EXCEPTION 'FINAL PARENT REINTEGRATION FAILED on v_qty_cables (avail=%, pending=%, qty=%).',
      v_check_qty.available_quantity, v_check_qty.pending_return_quantity, v_check_qty.quantity;
  END IF;

  SELECT * INTO v_alloc_check FROM public.equipment_request_allocations WHERE id = v_alloc_trial_qty;
  IF v_alloc_check.id IS NULL
     OR v_alloc_check.allocation_status IS DISTINCT FROM 'Returned'
     OR v_alloc_check.released_outstanding_qty IS DISTINCT FROM 0
     OR v_alloc_check.pending_return_released_qty IS DISTINCT FROM 0
     OR v_alloc_check.discrepancy_pending_qty IS DISTINCT FROM 0
     OR v_alloc_check.returned_total_qty IS DISTINCT FROM 6
     OR (
       v_alloc_check.released_outstanding_qty
       + v_alloc_check.installed_active_qty
       + v_alloc_check.pending_return_released_qty
       + v_alloc_check.pending_return_installed_qty
       + v_alloc_check.discrepancy_pending_qty
       + v_alloc_check.returned_total_qty
     ) IS DISTINCT FROM v_alloc_check.allocated_quantity THEN
    RAISE EXCEPTION 'ALLOCATION CLOSE FAILED: Expected v_alloc_trial_qty allocation_status = Returned and returned_total_qty = 6 after final cable return (got status=%, returned=%).',
      v_alloc_check.allocation_status, v_alloc_check.returned_total_qty;
  END IF;

  -- Return & recover INSTALLED kit_2 from v_req_perm via Technician, confirm as Available,
  -- verify equipment_installations history is preserved AND passport separates warehouse from historical deployment!
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_tech_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_tech_id::text, true);

  v_ret_inst := public.initiate_equipment_return(
    v_req_perm.id,
    'Hardware upgrade swap recovery from Eldoret Site B',
    'Phase3 Technician',
    '+254710000002',
    'Decommissioned cleanly after site upgrade',
    jsonb_build_array(
      jsonb_build_object('allocation_id', v_alloc_perm_kit, 'source_state', 'Installed', 'returned_quantity', 1, 'reported_condition', 'Good', 'item_remarks', 'Fully functional')
    )
  );
  SELECT id INTO v_ret_inst_item_kit FROM public.equipment_return_items WHERE return_id = v_ret_inst.id;
  IF v_ret_inst_item_kit IS NULL THEN
    RAISE EXCEPTION 'RETURN ITEM MISSING: Expected v_ret_inst_item_kit.';
  END IF;

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_security_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_security_id::text, true);
  PERFORM public.verify_equipment_return_security(
    v_ret_inst.id, 'Phase3 Technician', 'NID-P3-222', 'KDB 222B',
    jsonb_build_array(jsonb_build_object('return_item_id', v_ret_inst_item_kit, 'received_quantity', 1, 'physical_verified', true, 'serial_verified', true)),
    true, 'Installed unit recovered cleanly'
  );

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_stock_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_stock_id::text, true);
  v_ret_inst := public.confirm_equipment_return_receipt(
    v_ret_inst.id,
    jsonb_build_array(
      jsonb_build_object('return_item_id', v_ret_inst_item_kit, 'available_qty', 1, 'under_maintenance_qty', 0, 'faulty_qty', 0, 'actual_condition', 'Good', 'storage_location', 'Bay A2')
    ),
    'Tested and restored to Bay A2'
  );
  IF v_ret_inst IS NULL
     OR v_ret_inst.status IS DISTINCT FROM 'Completed'
     OR v_ret_inst.has_discrepancy IS DISTINCT FROM false
     OR COALESCE(v_ret_inst.discrepancy_summary, '') IS DISTINCT FROM '' THEN
    RAISE EXCEPTION 'CLEAN INSTALLED RETURN FAILED: Expected Completed status with no discrepancy on v_ret_inst, got % / %.',
      v_ret_inst.status, v_ret_inst.discrepancy_summary;
  END IF;

  -- Verify allocation_status = 'Returned' freed uq_active_serialized_allocation while preserving installation & gate pass history!
  EXECUTE 'RESET ROLE';
  SELECT count(*) INTO v_count FROM public.equipment_installations WHERE id = v_inst_1.id;
  IF v_count IS DISTINCT FROM 1 THEN
    RAISE EXCEPTION 'HISTORY PRESERVATION FAILED: equipment_installations history disappeared after recovery return!';
  END IF;

  IF (SELECT allocation_status FROM public.equipment_request_allocations WHERE id = v_alloc_perm_kit) IS DISTINCT FROM 'Returned' THEN
    RAISE EXCEPTION 'ALLOCATION RELEASE FAILED: Expected kit_2 allocation_status = Returned.';
  END IF;

  -- Check kit_2 passport BEFORE re-allocation: Available warehouse item MUST NOT show historical Eldoret site as active deployment!
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_stock_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_stock_id::text, true);

  v_passport := public.get_equipment_passport_details(v_kit_2.id);
  IF v_passport IS NULL
     OR NULLIF(v_passport->'custody'->>'deployment_location', '') IS NOT NULL
     OR NULLIF(v_passport->'custody'->>'current_deployment_location', '') IS NOT NULL
     OR (v_passport->'custody'->>'warehouse_storage_location') IS DISTINCT FROM 'Bay A2' THEN
    RAISE EXCEPTION 'PASSPORT CUSTODY LEAK: Available warehouse kit_2 showed stale deployment_location (%).', v_passport->'custody'::text;
  END IF;

  -- Now re-allocate kit_2 in a brand-new Phase 2B request and drive it through Finance -> MD -> Second Gate Pass -> Exit Release!
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_grw_req_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_grw_req_id::text, true);

  v_req_realloc := public.create_equipment_request(
    'Lakeview Resort', 'Kisumu Pier', 'CTR-9950', 'Rental', 'Trial/Demo',
    CURRENT_DATE + 10, 'Re-allocating recovered kit_2',
    jsonb_build_array(jsonb_build_object('equipment_type_id', v_type_kit_id, 'requested_quantity', 1)),
    true
  );

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_stock_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_stock_id::text, true);

  v_req_realloc := public.stock_verify_equipment_request(
    v_req_realloc.id,
    jsonb_build_array(
      jsonb_build_object(
        'request_line_id', (SELECT id FROM public.equipment_request_lines WHERE request_id = v_req_realloc.id AND approval_revision = 1 LIMIT 1),
        'equipment_item_id', v_kit_2.id,
        'allocated_quantity', 1,
        'stock_record_verified', true
      )
    ),
    'Re-allocated recovered serialized kit_2'
  );
  IF v_req_realloc IS NULL OR v_req_realloc.status IS DISTINCT FROM 'Pending Finance Approval' THEN
    RAISE EXCEPTION 'REALLOCATION FAILED: Recovered Available serialized kit could not be reserved on new request.';
  END IF;

  -- Verify Reserved kit_2 shows intended_destination = 'Kisumu Pier' while active deployment_location remains NULL!
  v_passport := public.get_equipment_passport_details(v_kit_2.id);
  IF v_passport IS NULL
     OR COALESCE(jsonb_array_length(v_passport->'installations'), 0) < 1
     OR COALESCE(jsonb_array_length(v_passport->'returns'), 0) < 1
     OR COALESCE(jsonb_array_length(v_passport->'allocations'), 0) < 2
     OR (v_passport->'custody'->>'intended_destination') IS DISTINCT FROM 'Kisumu Pier'
     OR NULLIF(v_passport->'custody'->>'deployment_location', '') IS NOT NULL THEN
    RAISE EXCEPTION 'PASSPORT TEST FAILED on Reserved kit_2: %', v_passport->'custody'::text;
  END IF;

  -- Complete full Phase 2B approval + Gate Exit on reallocated v_kit_2
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_finance_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_finance_id::text, true);
  PERFORM public.finance_approve_equipment_request(v_req_realloc.id, 'Finance approved reallocation');

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_md_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_md_id::text, true);
  PERFORM public.md_approve_equipment_request(v_req_realloc.id, 'MD approved reallocation');

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_security_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_security_id::text, true);
  SELECT * INTO v_gp_realloc FROM public.digital_gate_passes WHERE request_id = v_req_realloc.id AND status = 'Active';
  SELECT id INTO v_alloc_realloc FROM public.equipment_request_allocations WHERE request_id = v_req_realloc.id AND equipment_item_id = v_kit_2.id;
  IF v_gp_realloc IS NULL OR v_alloc_realloc IS NULL THEN
    RAISE EXCEPTION 'REALLOCATION GATE PASS MISSING: Expected second Active gate pass and allocation for kit_2.';
  END IF;

  PERFORM public.verify_gate_pass_exit(
    v_gp_realloc.id, 'Lakeview Courier', 'NID-P3-888', 'KDD 888D',
    jsonb_build_array(
      jsonb_build_object('allocation_id', v_alloc_realloc, 'verified_quantity', 1, 'physical_verified', true, 'serial_verified', true)
    ),
    true, true, 'Reallocated kit_2 released at gate'
  );

  -- Verify BOTH historical Returned allocation AND active Released allocation coexist on kit_2!
  EXECUTE 'RESET ROLE';
  SELECT * INTO v_check_kit2 FROM public.equipment_items WHERE id = v_kit_2.id;
  IF v_check_kit2 IS NULL
     OR v_check_kit2.status IS DISTINCT FROM 'Released'
     OR v_check_kit2.active_request_id IS DISTINCT FROM v_req_realloc.id
     OR v_check_kit2.deployment_location IS DISTINCT FROM 'Kisumu Pier' THEN
    RAISE EXCEPTION 'REALLOCATION RELEASE FAILED: kit_2 custody did not switch to Kisumu Pier (% / % / %).',
      v_check_kit2.status, v_check_kit2.active_request_id, v_check_kit2.deployment_location;
  END IF;
  SELECT count(*) INTO v_count
  FROM public.equipment_request_allocations
  WHERE equipment_item_id = v_kit_2.id AND allocation_status = 'Returned';
  IF v_count IS DISTINCT FROM 1 THEN
    RAISE EXCEPTION 'HISTORICAL ALLOCATION LOST: Expected 1 Returned allocation preserved for kit_2, got %.', v_count;
  END IF;
  SELECT count(*) INTO v_count
  FROM public.equipment_request_allocations
  WHERE equipment_item_id = v_kit_2.id AND allocation_status = 'Released';
  IF v_count IS DISTINCT FROM 1 THEN
    RAISE EXCEPTION 'ACTIVE REALLOCATION MISSING: Expected 1 Released allocation for kit_2, got %.', v_count;
  END IF;

  -- Verify multi-site active_field_custodies and partitioned_batches on quantity cable batch
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_stock_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_stock_id::text, true);

  v_passport := public.get_equipment_passport_details(v_qty_cables.id);
  IF v_passport IS NULL
     OR COALESCE(jsonb_array_length(v_passport->'partitioned_batches'), 0) < 3
     OR COALESCE(jsonb_array_length(v_passport->'custody'->'active_field_custodies'), 0) < 2 THEN
    RAISE EXCEPTION 'PASSPORT QUANTITY CUSTODY FAILED: Expected >=3 partitioned_batches and >=2 active_field_custodies: %', v_passport->'custody'::text;
  END IF;

  -- --------------------------------------------------------------------------
  -- 6C. Zero-Quantity Parent Batch Full Partitioning Compatibility
  --     (All units partitioned out -> parent quantity = 0, constraints & stock RPCs valid)
  -- --------------------------------------------------------------------------
  v_qty_zero := public.receive_equipment_stock(
    v_type_qty_id, 'New', 'Bin Z1', CURRENT_DATE, 5, 'Available',
    NULL, NULL, NULL, 'Zero-quantity parent batch regression fixture'
  );

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_grw_req_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_grw_req_id::text, true);
  v_req_zero := public.create_equipment_request(
    'Delta Field Test', 'Nakuru Yard', 'TRL-Z01', 'Trial', 'Trial/Demo',
    CURRENT_DATE + 5, 'Full batch partition zero-parent test',
    jsonb_build_array(jsonb_build_object('equipment_type_id', v_type_qty_id, 'requested_quantity', 5)),
    true
  );

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_stock_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_stock_id::text, true);
  PERFORM public.stock_verify_equipment_request(
    v_req_zero.id,
    jsonb_build_array(
      jsonb_build_object(
        'request_line_id', (SELECT id FROM public.equipment_request_lines WHERE request_id = v_req_zero.id AND approval_revision = 1 LIMIT 1),
        'equipment_item_id', v_qty_zero.id,
        'allocated_quantity', 5,
        'stock_record_verified', true
      )
    ),
    'Allocated all 5 units from Bin Z1'
  );

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_finance_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_finance_id::text, true);
  PERFORM public.finance_approve_equipment_request(v_req_zero.id, 'Approved');

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_md_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_md_id::text, true);
  PERFORM public.md_approve_equipment_request(v_req_zero.id, 'Approved');

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_security_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_security_id::text, true);
  SELECT * INTO v_gp_zero FROM public.digital_gate_passes WHERE request_id = v_req_zero.id AND status = 'Active';
  SELECT id INTO v_alloc_zero FROM public.equipment_request_allocations WHERE request_id = v_req_zero.id AND equipment_item_id = v_qty_zero.id;
  IF v_gp_zero IS NULL OR v_alloc_zero IS NULL THEN
    RAISE EXCEPTION 'ZERO-BATCH SETUP FAILED: Missing gate pass or allocation for v_qty_zero.';
  END IF;

  PERFORM public.verify_gate_pass_exit(
    v_gp_zero.id, 'Grace Wanjiku', 'NID-P3-111', 'KDA 111A',
    jsonb_build_array(jsonb_build_object('allocation_id', v_alloc_zero, 'verified_quantity', 5, 'physical_verified', true, 'serial_verified', true)),
    true, true, 'All 5 units released'
  );

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_grw_req_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_grw_req_id::text, true);
  v_ret_zero := public.initiate_equipment_return(
    v_req_zero.id, 'All 5 damaged/maintenance', 'Grace Wanjiku', '+254710000003', 'Returning all 5 units',
    jsonb_build_array(jsonb_build_object('allocation_id', v_alloc_zero, 'source_state', 'Released', 'returned_quantity', 5, 'reported_condition', 'Fair'))
  );
  SELECT id INTO v_ret_zero_item FROM public.equipment_return_items WHERE return_id = v_ret_zero.id;
  IF v_ret_zero_item IS NULL THEN
    RAISE EXCEPTION 'ZERO-BATCH SETUP FAILED: Missing v_ret_zero_item.';
  END IF;

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_security_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_security_id::text, true);
  PERFORM public.verify_equipment_return_security(
    v_ret_zero.id, 'Grace Wanjiku', 'NID-P3-111', 'KDA 111A',
    jsonb_build_array(jsonb_build_object('return_item_id', v_ret_zero_item, 'received_quantity', 5, 'physical_verified', true, 'serial_verified', true)),
    true, '5 units received'
  );

  -- Partition 100% of units out: 2 Under Maintenance (Fair @ Maint Z2) + 3 Faulty (Damaged @ Quarantine Z3) -> Parent hits quantity = 0!
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_stock_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_stock_id::text, true);
  v_ret_zero := public.confirm_equipment_return_receipt(
    v_ret_zero.id,
    jsonb_build_array(
      jsonb_build_object(
        'return_item_id', v_ret_zero_item,
        'available_qty', 0, 'under_maintenance_qty', 2, 'faulty_qty', 3,
        'maintenance_condition', 'Fair', 'maintenance_location', 'Maint Z2',
        'faulty_condition', 'Damaged', 'faulty_location', 'Quarantine Z3'
      )
    ),
    'Full batch partitioned out leaving 0-qty parent batch'
  );

  EXECUTE 'RESET ROLE';
  SELECT * INTO v_check_qty_zero FROM public.equipment_items WHERE id = v_qty_zero.id;
  IF v_check_qty_zero IS NULL
     OR v_check_qty_zero.quantity IS DISTINCT FROM 0
     OR v_check_qty_zero.status IS DISTINCT FROM 'Available'
     OR v_check_qty_zero.condition IS DISTINCT FROM 'New'
     OR v_check_qty_zero.current_location IS DISTINCT FROM 'Bin Z1'
     OR v_check_qty_zero.pending_return_quantity IS DISTINCT FROM 0 THEN
    RAISE EXCEPTION 'ZERO-QTY PARENT FAILED: Expected quantity=0 Available/New at Bin Z1, got qty=%, status=%, loc=%.',
      v_check_qty_zero.quantity, v_check_qty_zero.status, v_check_qty_zero.current_location;
  END IF;

  SELECT COALESCE(SUM(quantity), 0) INTO v_child_sum
  FROM public.equipment_items
  WHERE parent_batch_item_id = v_qty_zero.id;
  IF v_child_sum IS DISTINCT FROM 5 THEN
    RAISE EXCEPTION 'ZERO-QTY CHILD SUM FAILED: Expected 5 units across child batches, got %.', v_child_sum;
  END IF;

  -- Confirm 0-qty parent batch is excluded from faultyAndMaintenanceItems and can safely accept restocking via increase_equipment_stock!
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_stock_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_stock_id::text, true);

  v_overview := public.get_outstanding_equipment_overview();
  IF v_overview IS NULL OR COALESCE(jsonb_array_length(v_overview->'faultyAndMaintenanceItems'), 0) < 5 THEN
    RAISE EXCEPTION 'OUTSTANDING OVERVIEW FAILED: Expected kit_1 and partitioned Faulty/Maintenance cable batches in faultyAndMaintenanceItems.';
  END IF;
  IF EXISTS (
    SELECT 1
    FROM jsonb_array_elements(v_overview->'faultyAndMaintenanceItems') fmi
    WHERE (fmi->>'id')::uuid = v_qty_zero.id
  ) THEN
    RAISE EXCEPTION 'ZERO-QTY OVERVIEW LEAK: Zero-quantity parent batch appeared in faultyAndMaintenanceItems!';
  END IF;

  -- Restocking a zero-quantity parent batch works cleanly with Phase 2A inventory RPC!
  v_check_qty_zero := public.increase_equipment_stock(v_qty_zero.id, 4, 'Replenished zero-quantity parent batch Bin Z1');
  IF v_check_qty_zero IS NULL OR v_check_qty_zero.quantity IS DISTINCT FROM 4 OR v_check_qty_zero.available_quantity IS DISTINCT FROM 4 THEN
    RAISE EXCEPTION 'ZERO-QTY RESTOCK FAILED: increase_equipment_stock on 0-qty parent returned unexpected quantity.';
  END IF;

  -- --------------------------------------------------------------------------
  -- 6D. Return Completion Status Regression Tests:
  --     (a) Condition-Only Discrepancy (exact quantities, no discrepancy_notes)
  --     (b) Subsequent Clean Return on SAME Allocation with Omitted Optional JSON
  --         Properties (proves historical discrepancy isolation & NULL safety)
  -- --------------------------------------------------------------------------
  v_qty_cond := public.receive_equipment_stock(
    v_type_qty_id, 'New', 'Bin C1', CURRENT_DATE, 2, 'Available',
    NULL, NULL, NULL, 'Condition discrepancy & historical isolation fixture'
  );

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_grw_req_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_grw_req_id::text, true);
  v_req_cond := public.create_equipment_request(
    'Mara Survey Co', 'Narok Field Camp', 'RNT-COND-01', 'Rental', 'Trial/Demo',
    CURRENT_DATE + 7, 'Condition discrepancy regression fixture',
    jsonb_build_array(jsonb_build_object('equipment_type_id', v_type_qty_id, 'requested_quantity', 2)),
    true
  );

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_stock_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_stock_id::text, true);
  PERFORM public.stock_verify_equipment_request(
    v_req_cond.id,
    jsonb_build_array(
      jsonb_build_object(
        'request_line_id', (SELECT id FROM public.equipment_request_lines WHERE request_id = v_req_cond.id AND approval_revision = 1 LIMIT 1),
        'equipment_item_id', v_qty_cond.id,
        'allocated_quantity', 2,
        'stock_record_verified', true
      )
    ),
    'Allocated 2 units from Bin C1'
  );

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_finance_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_finance_id::text, true);
  PERFORM public.finance_approve_equipment_request(v_req_cond.id, 'Approved');

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_md_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_md_id::text, true);
  PERFORM public.md_approve_equipment_request(v_req_cond.id, 'Approved');

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_security_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_security_id::text, true);
  SELECT * INTO v_gp_cond FROM public.digital_gate_passes WHERE request_id = v_req_cond.id AND status = 'Active';
  SELECT id INTO v_alloc_cond FROM public.equipment_request_allocations WHERE request_id = v_req_cond.id AND equipment_item_id = v_qty_cond.id;
  IF v_gp_cond IS NULL OR v_alloc_cond IS NULL THEN
    RAISE EXCEPTION 'CONDITION TEST SETUP FAILED: Missing gate pass or allocation for v_qty_cond.';
  END IF;

  PERFORM public.verify_gate_pass_exit(
    v_gp_cond.id, 'Grace Wanjiku', 'NID-P3-111', 'KDA 111A',
    jsonb_build_array(jsonb_build_object('allocation_id', v_alloc_cond, 'verified_quantity', 2, 'physical_verified', true, 'serial_verified', true)),
    true, true, '2 units released for condition test'
  );

  -- (a) Return 1 of 2 with reported_condition = 'New' vs inspected available_condition = 'Good'
  --     Exact quantity match (initiated=1, security=1, confirmed=1), no discrepancy_notes -> Completed with Discrepancy
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_grw_req_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_grw_req_id::text, true);
  v_ret_cond_disc := public.initiate_equipment_return(
    v_req_cond.id, 'Partial return 1 with condition downgrade', 'Grace Wanjiku', '+254710000003', '',
    jsonb_build_array(jsonb_build_object('allocation_id', v_alloc_cond, 'source_state', 'Released', 'returned_quantity', 1, 'reported_condition', 'New'))
  );
  SELECT id INTO v_ret_cond_disc_item FROM public.equipment_return_items WHERE return_id = v_ret_cond_disc.id;
  IF v_ret_cond_disc_item IS NULL THEN
    RAISE EXCEPTION 'CONDITION TEST SETUP FAILED: Missing v_ret_cond_disc_item.';
  END IF;

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_security_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_security_id::text, true);
  PERFORM public.verify_equipment_return_security(
    v_ret_cond_disc.id, 'Grace Wanjiku', 'NID-P3-111', 'KDA 111A',
    jsonb_build_array(jsonb_build_object('return_item_id', v_ret_cond_disc_item, 'received_quantity', 1, 'physical_verified', true, 'serial_verified', true)),
    true, '1 unit received at gate'
  );

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_stock_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_stock_id::text, true);
  v_ret_cond_disc := public.confirm_equipment_return_receipt(
    v_ret_cond_disc.id,
    jsonb_build_array(
      jsonb_build_object(
        'return_item_id', v_ret_cond_disc_item,
        'available_qty', 1, 'under_maintenance_qty', 0, 'faulty_qty', 0,
        'available_condition', 'Good', 'available_location', 'Bin C1'
      )
    ),
    NULL
  );
  IF v_ret_cond_disc IS NULL
     OR v_ret_cond_disc.status IS DISTINCT FROM 'Completed with Discrepancy'
     OR v_ret_cond_disc.has_discrepancy IS DISTINCT FROM true
     OR COALESCE(v_ret_cond_disc.discrepancy_summary, '') NOT LIKE '%Available condition mismatch (reported New, inspected Good)%' THEN
    RAISE EXCEPTION 'CONDITION DISCREPANCY FAILED: Expected Completed with Discrepancy for reported New vs inspected Good, got status=% / summary=%.',
      v_ret_cond_disc.status, v_ret_cond_disc.discrepancy_summary;
  END IF;

  EXECUTE 'RESET ROLE';
  SELECT count(*) INTO v_count FROM public.return_discrepancies WHERE return_id = v_ret_cond_disc.id;
  IF v_count IS DISTINCT FROM 0 THEN
    RAISE EXCEPTION 'CONDITION DISCREPANCY FAILED: Condition mismatch without shortfall should not create Open quantity hold row (got %).', v_count;
  END IF;

  -- (b) Return remaining 1 unit on SAME allocation v_alloc_cond cleanly (New -> New @ Bin C1),
  --     omitting optional JSON fields -> MUST complete as 'Completed' (no historical discrepancy bleed!)
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_grw_req_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_grw_req_id::text, true);
  v_ret_cond_clean := public.initiate_equipment_return(
    v_req_cond.id, 'Remaining unit clean return', 'Grace Wanjiku', '+254710000003', '',
    jsonb_build_array(jsonb_build_object('allocation_id', v_alloc_cond, 'source_state', 'Released', 'returned_quantity', 1, 'reported_condition', 'New'))
  );
  SELECT id INTO v_ret_cond_clean_item FROM public.equipment_return_items WHERE return_id = v_ret_cond_clean.id;
  IF v_ret_cond_clean_item IS NULL THEN
    RAISE EXCEPTION 'ISOLATION TEST SETUP FAILED: Missing v_ret_cond_clean_item.';
  END IF;

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_security_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_security_id::text, true);
  PERFORM public.verify_equipment_return_security(
    v_ret_cond_clean.id, 'Grace Wanjiku', 'NID-P3-111', 'KDA 111A',
    jsonb_build_array(jsonb_build_object('return_item_id', v_ret_cond_clean_item, 'received_quantity', 1, 'physical_verified', true, 'serial_verified', true)),
    true, 'Final unit received at gate'
  );

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_stock_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_stock_id::text, true);
  v_ret_cond_clean := public.confirm_equipment_return_receipt(
    v_ret_cond_clean.id,
    jsonb_build_array(
      jsonb_build_object(
        'return_item_id', v_ret_cond_clean_item,
        'available_qty', 1, 'under_maintenance_qty', 0, 'faulty_qty', 0,
        'available_condition', 'New', 'available_location', 'Bin C1'
      )
    ),
    NULL
  );
  IF v_ret_cond_clean IS NULL
     OR v_ret_cond_clean.status IS DISTINCT FROM 'Completed'
     OR v_ret_cond_clean.has_discrepancy IS DISTINCT FROM false
     OR COALESCE(v_ret_cond_clean.discrepancy_summary, '') IS DISTINCT FROM '' THEN
    RAISE EXCEPTION 'HISTORICAL DISCREPANCY ISOLATION FAILED: Expected clean Completed for v_ret_cond_clean, got status=% / has_discrepancy=% / summary=%.',
      v_ret_cond_clean.status, v_ret_cond_clean.has_discrepancy, v_ret_cond_clean.discrepancy_summary;
  END IF;

  EXECUTE 'RESET ROLE';
  SELECT * INTO v_alloc_check FROM public.equipment_request_allocations WHERE id = v_alloc_cond;
  IF v_alloc_check.id IS NULL
     OR v_alloc_check.allocation_status IS DISTINCT FROM 'Returned'
     OR v_alloc_check.returned_total_qty IS DISTINCT FROM 2 THEN
    RAISE EXCEPTION 'CONDITION FIXTURE CLOSE FAILED: Expected v_alloc_cond Returned with 2 returned units, got % / %.',
      v_alloc_check.allocation_status, v_alloc_check.returned_total_qty;
  END IF;
  SELECT * INTO v_check_qty_cond FROM public.equipment_items WHERE id = v_qty_cond.id;
  SELECT * INTO v_child_cond_good FROM public.equipment_items WHERE parent_batch_item_id = v_qty_cond.id AND condition = 'Good';
  IF v_check_qty_cond IS NULL
     OR v_check_qty_cond.quantity IS DISTINCT FROM 1
     OR v_check_qty_cond.available_quantity IS DISTINCT FROM 1
     OR v_child_cond_good IS NULL
     OR v_child_cond_good.quantity IS DISTINCT FROM 1 THEN
    RAISE EXCEPTION 'CONDITION FIXTURE BATCH SPLIT FAILED: Expected 1 New unit in parent and 1 Good unit in child batch.';
  END IF;

  -- --------------------------------------------------------------------------
  -- 7. Strict 7-Bucket Quantity Conservation & Allocation Conservation Checks
  -- --------------------------------------------------------------------------
  EXECUTE 'RESET ROLE';
  SELECT count(*) INTO v_bad_conservation
  FROM public.equipment_items
  WHERE quantity <> (
    available_quantity + reserved_quantity + released_quantity
    + installed_quantity + pending_return_quantity + under_maintenance_quantity + faulty_quantity
  );
  IF v_bad_conservation IS DISTINCT FROM 0 THEN
    RAISE EXCEPTION 'INVARIANT FAILED: % equipment_items rows violated 7-bucket conservation!', v_bad_conservation;
  END IF;

  -- Negative check: chk_allocation_quantity_conservation blocks out-of-balance allocation counters
  PERFORM tcems_private.enter_workflow_rpc('test_conservation_negative');
  BEGIN
    UPDATE public.equipment_request_allocations
    SET released_outstanding_qty = released_outstanding_qty + 5
    WHERE id = v_alloc_perm_qty;
    RAISE EXCEPTION 'CONSTRAINT TEST FAILED: chk_allocation_quantity_conservation did not reject unbalanced update!';
  EXCEPTION
    WHEN check_violation THEN NULL;
  END;
  PERFORM tcems_private.exit_workflow_rpc();

  EXECUTE 'RESET ROLE';
  EXECUTE 'SET LOCAL ROLE service_role';
  IF public.overdue_delivery_still_valid_phase6(v_b_delivery,v_b_token) IS DISTINCT FROM false THEN
    RAISE EXCEPTION '6B obsolete reminder still eligible after completed return';
  END IF;
  EXECUTE 'RESET ROLE';
  RAISE NOTICE 'PHASE 6B SCHEDULER ASSERTIONS PASSED';
  RAISE NOTICE 'ALL PHASE 3 SECURITY, RETURN WORKFLOW, INSTALLATION CLOSE-OUT, DISCREPANCY, CANCELLATION, PRIVACY, CUSTODY & CONSERVATION TESTS PASSED.';
END;
$$;

ROLLBACK;

-- ============================================================================
-- SEPARATE TWO-SESSION CONCURRENCY TEST PROCEDURES (psql / Dual SQL Sessions)
-- ============================================================================
-- PROCEDURE 1: Concurrent Return Initiation on Same Released Allocation
-- ----------------------------------------------------------------------------
-- Given one Released serialized allocation <alloc_X_uuid> belonging to request <req_X_uuid>:
-- [Session A] (Requester or Technician):
--   BEGIN;
--   SET LOCAL ROLE authenticated;
--   SELECT set_config('request.jwt.claims', json_build_object('sub', '<requester_uuid>', 'role', 'authenticated')::text, true);
--   SELECT set_config('request.jwt.claim.sub', '<requester_uuid>', true);
--   SELECT public.initiate_equipment_return('<req_X_uuid>', 'End of trial', 'Returner A', '', '',
--     jsonb_build_array(jsonb_build_object('allocation_id', '<alloc_X_uuid>', 'source_state', 'Released', 'returned_quantity', 1, 'reported_condition', 'Good')));
--   -- PAUSE HERE BEFORE COMMIT!
-- [Session B] (Technician):
--   BEGIN;
--   SET LOCAL ROLE authenticated;
--   SELECT set_config('request.jwt.claims', json_build_object('sub', '<tech_uuid>', 'role', 'authenticated')::text, true);
--   SELECT set_config('request.jwt.claim.sub', '<tech_uuid>', true);
--   SELECT public.initiate_equipment_return('<req_X_uuid>', 'Duplicate return', 'Returner B', '', '',
--     jsonb_build_array(jsonb_build_object('allocation_id', '<alloc_X_uuid>', 'source_state', 'Released', 'returned_quantity', 1, 'reported_condition', 'Good')));
--   -- BLOCKS on equipment_requests / equipment_request_allocations FOR UPDATE until Session A commits,
--   -- then FAILS with "Duplicate or over-quantity return blocked". Run ROLLBACK; in Session B.
--
-- PROCEDURE 2: Concurrent Installation Close-out vs Return Initiation Race
-- ----------------------------------------------------------------------------
-- [Session A] (Technician): Calls record_equipment_installation('<req_X_uuid>', ...) allocating all remaining Released units; pauses before COMMIT.
-- [Session B] (Requester): Calls initiate_equipment_return('<req_X_uuid>', ..., source_state='Released').
--   -- BLOCKS on equipment_requests FOR UPDATE lock until Session A commits,
--   -- then FAILS with "Duplicate or over-quantity return blocked" because released_outstanding_qty is now 0!
--
-- PROCEDURE 3: Concurrent Security Entry Verification & Stock Confirmation
-- ----------------------------------------------------------------------------
-- Two Security Officers calling verify_equipment_return_security('<ret_X_uuid>', ...) serialize on equipment_returns FOR UPDATE;
-- the second unblocks after Session A commits and fails with "Duplicate entry verification blocked".
-- Two Stock Controllers calling confirm_equipment_return_receipt('<ret_X_uuid>', ...) serialize identically and the second
-- fails with "Sequential return workflow enforced".
-- ============================================================================
