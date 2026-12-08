-- ============================================================================
-- TCEMS Phase 2A - Inventory Management SQL Security & Functional Tests
-- ============================================================================
-- Run inside Supabase SQL Editor (wrapped in a rolled-back transaction so
-- zero test rows persist in your database).
-- Covers:
--   1. Admin config-only vs Stock Controller custody separation.
--   2. Direct table INSERT/UPDATE/DELETE bypasses on equipment_items blocked.
--   3. Per-type serial identifier requirements (Kit Serial, UT ID, Router Serial).
--   4. Case-insensitive duplicate serial blocking.
--   5. Quantity-based receipt, stock increase, negative-stock rejection, and
--      partial allocation / partial operational breakdown without altering batch status.
--   6. Manual transition blocking into/out of Reserved, Released, Installed, Pending Return.
--   7. Inactive category & inactive equipment type rejection on receive & increase.
--   8. Blocking equipment_type tracking_mode change once stock exists.
--   9. Atomic bulk import rollback on error & valid bulk import.
--  10. Finance Manager read-only oversight & Requester least-privilege availability.
-- ============================================================================

BEGIN;

DO $$
DECLARE
  v_admin_id uuid := gen_random_uuid();
  v_stock_id uuid := gen_random_uuid();
  v_finance_id uuid := gen_random_uuid();
  v_requester_id uuid := gen_random_uuid();
  v_dept_wh uuid;
  v_dept_fin uuid;
  v_dept_ops uuid;
  v_cat_id uuid;
  v_inactive_cat_id uuid;
  v_type_kit_id uuid;
  v_type_rtr_id uuid;
  v_type_qty_id uuid;
  v_type_unused_id uuid;
  v_type_in_inactive_cat_id uuid;
  v_ser_item public.equipment_items;
  v_rtr_item public.equipment_items;
  v_qty_item public.equipment_items;
  v_row_count integer;
  v_bulk_result jsonb;
BEGIN
  SELECT id INTO v_dept_wh FROM public.departments WHERE code = 'WH-LOG' LIMIT 1;
  SELECT id INTO v_dept_fin FROM public.departments WHERE code = 'FIN-PRC' LIMIT 1;
  SELECT id INTO v_dept_ops FROM public.departments WHERE code = 'NET-OPS' LIMIT 1;

  IF v_dept_wh IS NULL OR v_dept_fin IS NULL OR v_dept_ops IS NULL THEN
    RAISE EXCEPTION 'Precondition failed: seeded departments must exist.';
  END IF;

  INSERT INTO auth.users (id, instance_id, aud, role, email, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
  VALUES
    (v_admin_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'inv-admin@tconnect.local', '{}'::jsonb, '{}'::jsonb, now(), now()),
    (v_stock_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'inv-stock@tconnect.local', '{}'::jsonb, '{}'::jsonb, now(), now()),
    (v_finance_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'inv-finance@tconnect.local', '{}'::jsonb, '{}'::jsonb, now(), now()),
    (v_requester_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'inv-req@tconnect.local', '{}'::jsonb, '{}'::jsonb, now(), now());

  INSERT INTO public.employees (id, employee_code, email, full_name, job_title, role, department_id, status)
  VALUES
    (v_admin_id, 'INV-ADM-1', 'inv-admin@tconnect.local', 'Inv Admin', 'Systems Administrator', 'Administrator', v_dept_wh, 'active'),
    (v_stock_id, 'INV-STK-1', 'inv-stock@tconnect.local', 'Inv Stock', 'Warehouse Lead', 'Stock Controller', v_dept_wh, 'active'),
    (v_finance_id, 'INV-FIN-1', 'inv-finance@tconnect.local', 'Inv Finance', 'Finance Controller', 'Finance Manager', v_dept_fin, 'active'),
    (v_requester_id, 'INV-REQ-1', 'inv-req@tconnect.local', 'Inv Requester', 'Field Analyst', 'Requester', v_dept_ops, 'active');

  -- --------------------------------------------------------------------------
  -- 1. Administrator can configure categories & equipment types,
  --    must declare required serial identifiers for serialized types,
  --    and CANNOT directly receive/modify physical stock
  -- --------------------------------------------------------------------------
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_admin_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_admin_id::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

  INSERT INTO public.equipment_categories (code, name, description)
  VALUES ('TST-SAT', 'Test Satellite Terminals', 'Test category')
  RETURNING id INTO v_cat_id;

  INSERT INTO public.equipment_categories (code, name, description)
  VALUES ('TST-INA', 'Test Deactivatable Category', 'Will be deactivated')
  RETURNING id INTO v_inactive_cat_id;

  -- Serialized type with zero required serial flags MUST fail
  BEGIN
    INSERT INTO public.equipment_types (category_id, sku_code, name, manufacturer, model, tracking_mode, requires_kit_serial, requires_ut_id, requires_router_serial)
    VALUES (v_cat_id, 'TST-BAD-00', 'Invalid Serial Config', 'Acme', 'M0', 'serialized', false, false, false);
    RAISE EXCEPTION 'CONFIG TEST FAILED: Serialized type created with no required identifier!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM LIKE 'CONFIG TEST FAILED%' THEN RAISE; END IF;
  END;

  INSERT INTO public.equipment_types (
    category_id, sku_code, name, manufacturer, model, tracking_mode,
    requires_kit_serial, requires_ut_id, requires_router_serial, description
  ) VALUES
    (v_cat_id, 'TST-SLK-01', 'Test Starlink Enterprise Kit', 'SpaceX', 'UT-ENT-V2', 'serialized', true, true, true, 'Requires Kit, UT & Router serials'),
    (v_cat_id, 'TST-RTR-01', 'Test Enterprise Router', 'Cisco', 'ISR-1100', 'serialized', false, false, true, 'Requires Router Serial only'),
    (v_cat_id, 'TST-CBL-01', 'Test Cat6A Patch 10m', 'Ubiquiti', 'U-C6A-10M', 'quantity', false, false, false, 'Quantity accessory'),
    (v_cat_id, 'TST-NEW-01', 'Test Unused Type Before Stock', 'Ubiquiti', 'U-TEST-1', 'quantity', false, false, false, 'Unused type'),
    (v_inactive_cat_id, 'TST-INA-01', 'Test Accessory In Deactivated Category', 'Generic', 'G-1', 'quantity', false, false, false, 'Category will deactivate');

  SELECT id INTO v_type_kit_id FROM public.equipment_types WHERE sku_code = 'TST-SLK-01';
  SELECT id INTO v_type_rtr_id FROM public.equipment_types WHERE sku_code = 'TST-RTR-01';
  SELECT id INTO v_type_qty_id FROM public.equipment_types WHERE sku_code = 'TST-CBL-01';
  SELECT id INTO v_type_unused_id FROM public.equipment_types WHERE sku_code = 'TST-NEW-01';
  SELECT id INTO v_type_in_inactive_cat_id FROM public.equipment_types WHERE sku_code = 'TST-INA-01';

  -- Tracking mode CAN change while zero stock exists
  UPDATE public.equipment_types
  SET tracking_mode = 'serialized', requires_router_serial = true
  WHERE id = v_type_unused_id;

  -- Administrator CANNOT receive stock
  BEGIN
    PERFORM public.receive_equipment_stock(v_type_rtr_id, 'New', 'HQ Warehouse', CURRENT_DATE, 1, 'Available', NULL, NULL, 'RTR-ADM-1', '');
    RAISE EXCEPTION 'SECURITY TEST FAILED: Administrator received stock instead of Stock Controller!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%Stock Controllers%' THEN RAISE; END IF;
  END;

  -- --------------------------------------------------------------------------
  -- 2. Stock Controller receives stock via RPCs; direct table writes blocked
  -- --------------------------------------------------------------------------
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_stock_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_stock_id::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

  -- Direct INSERT onto public.equipment_items MUST fail even for Stock Controller
  BEGIN
    INSERT INTO public.equipment_items (
      asset_id, equipment_type_id, category_id, equipment_name, manufacturer, model,
      tracking_mode, router_serial_number, current_location, quantity, status
    ) VALUES (
      'TC-BYPASS-1', v_type_rtr_id, v_cat_id, 'Bypass', 'Cisco', 'ISR-1100',
      'serialized', 'RTR-BYPASS-1', 'HQ', 1, 'Available'
    );
    RAISE EXCEPTION 'SECURITY TEST FAILED: Direct INSERT onto equipment_items bypassed RPC!';
  EXCEPTION
    WHEN insufficient_privilege THEN NULL;
    WHEN OTHERS THEN
      IF SQLERRM LIKE 'SECURITY TEST FAILED%' THEN RAISE; END IF;
  END;

  -- Per-type serial requirement: TST-RTR-01 requires router_serial_number (entering only kit_serial MUST fail)
  BEGIN
    PERFORM public.receive_equipment_stock(
      v_type_rtr_id, 'New', 'HQ Rack R1', CURRENT_DATE, 1, 'Available',
      'KIT-WRONG-FIELD', NULL, NULL, 'Missing required router serial'
    );
    RAISE EXCEPTION 'INTEGRITY TEST FAILED: Router received without required Router Serial Number!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%requires a Router Serial Number%' THEN RAISE; END IF;
  END;

  -- Valid serialized receipts
  v_ser_item := public.receive_equipment_stock(
    v_type_kit_id, 'New', 'HQ Rack A1', CURRENT_DATE, 1, 'Available',
    'KIT-TST-1001', 'UT-TST-1001', 'RTR-TST-1001', 'Initial commissioning lot'
  );
  IF v_ser_item.asset_id NOT LIKE 'TC-AST-%' OR v_ser_item.available_quantity <> 1 THEN
    RAISE EXCEPTION 'FUNCTIONAL TEST FAILED: Expected TC-AST-* asset ID and available_quantity = 1.';
  END IF;

  v_rtr_item := public.receive_equipment_stock(
    v_type_rtr_id, 'New', 'HQ Rack R1', CURRENT_DATE, 1, 'Available',
    NULL, NULL, 'RTR-ONLY-2001', 'Router unit'
  );

  -- Direct UPDATE onto public.equipment_items MUST fail even for Stock Controller
  BEGIN
    UPDATE public.equipment_items SET current_location = 'Sneaky Bypass' WHERE id = v_ser_item.id;
    RAISE EXCEPTION 'SECURITY TEST FAILED: Direct UPDATE on equipment_items bypassed RPC!';
  EXCEPTION
    WHEN insufficient_privilege THEN NULL;
    WHEN OTHERS THEN
      IF SQLERRM LIKE 'SECURITY TEST FAILED%' THEN RAISE; END IF;
  END;

  -- Spoofing GUC attempt MUST fail as well
  PERFORM set_config('tcems.inventory_rpc_active', 'true', true);
  BEGIN
    UPDATE public.equipment_items SET current_location = 'GUC Spoof' WHERE id = v_ser_item.id;
    RAISE EXCEPTION 'SECURITY TEST FAILED: Direct UPDATE succeeded with spoofed GUC!';
  EXCEPTION
    WHEN insufficient_privilege THEN NULL;
    WHEN OTHERS THEN
      IF SQLERRM LIKE 'SECURITY TEST FAILED%' THEN RAISE; END IF;
  END;

  -- Duplicate serial number MUST fail (case-insensitive)
  BEGIN
    PERFORM public.receive_equipment_stock(
      v_type_kit_id, 'New', 'HQ Rack A1', CURRENT_DATE, 1, 'Available',
      'kit-tst-1001', 'UT-TST-9999', 'RTR-TST-9999', 'Duplicate serial check'
    );
    RAISE EXCEPTION 'INTEGRITY TEST FAILED: Duplicate case-insensitive kit serial was accepted!';
  EXCEPTION
    WHEN unique_violation THEN NULL;
  END;

  -- Tracking mode CANNOT change once stock exists for TST-SLK-01
  BEGIN
    UPDATE public.equipment_types SET tracking_mode = 'quantity' WHERE id = v_type_kit_id;
    RAISE EXCEPTION 'INTEGRITY TEST FAILED: tracking_mode changed despite existing stock!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%stock records already exist%' THEN RAISE; END IF;
  END;

  -- Manual transition to Reserved / Released / Installed / Pending Return MUST fail
  BEGIN
    PERFORM public.update_equipment_item_state(v_ser_item.id, 'Reserved', NULL, 'Staging Bay 2', NULL, 'Manual reserve bypass');
    RAISE EXCEPTION 'WORKFLOW TEST FAILED: Manual transition to Reserved succeeded outside workflow!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%prohibited outside authorized request%' THEN RAISE; END IF;
  END;

  BEGIN
    PERFORM public.receive_equipment_stock(
      v_type_rtr_id, 'New', 'HQ Rack R2', CURRENT_DATE, 1, 'Released',
      NULL, NULL, 'RTR-REL-BYPASS', 'Direct Released receipt attempt'
    );
    RAISE EXCEPTION 'WORKFLOW TEST FAILED: Received stock directly as Released!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%workflow status Released%' THEN RAISE; END IF;
  END;

  -- Manual operational transitions (Available -> Under Maintenance -> Available) SUCCEED
  v_ser_item := public.update_equipment_item_state(v_ser_item.id, 'Under Maintenance', NULL, 'Tech Bench 1', NULL, 'Firmware check');
  IF v_ser_item.under_maintenance_quantity <> 1 OR v_ser_item.available_quantity <> 0 THEN
    RAISE EXCEPTION 'FUNCTIONAL TEST FAILED: Expected under_maintenance_quantity = 1 after status change.';
  END IF;
  v_ser_item := public.update_equipment_item_state(v_ser_item.id, 'Available', NULL, 'HQ Rack A1', NULL, 'Passed bench QA');

  -- --------------------------------------------------------------------------
  -- 3. Quantity-based accessories: receipt, increase, negative block,
  --    partial operational split & partial workflow allocation
  -- --------------------------------------------------------------------------
  v_qty_item := public.receive_equipment_stock(
    v_type_qty_id, 'New', 'Bin B-04', CURRENT_DATE, 25, 'Available',
    NULL, NULL, NULL, 'Initial cable pack'
  );
  v_qty_item := public.increase_equipment_stock(v_qty_item.id, 15, 'Bin B-04', 'Replenishment PO-88');
  IF v_qty_item.quantity <> 40 OR v_qty_item.available_quantity <> 40 THEN
    RAISE EXCEPTION 'FUNCTIONAL TEST FAILED: Expected total/available 40 after +15 increase, got % / %.', v_qty_item.quantity, v_qty_item.available_quantity;
  END IF;

  -- Negative or zero stock increase MUST fail
  BEGIN
    PERFORM public.increase_equipment_stock(v_qty_item.id, -5, 'Bin B-04', 'Negative check');
    RAISE EXCEPTION 'INTEGRITY TEST FAILED: Negative stock increase succeeded!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%positive integer%' THEN RAISE; END IF;
  END;

  -- Stock Controller moves 4 units out of 40 to Faulty without altering batch Available status
  v_qty_item := public.adjust_quantity_batch_breakdown(v_qty_item.id, 'Available', 'Faulty', 4, NULL, '4 damaged connectors');
  IF v_qty_item.status <> 'Available' OR v_qty_item.available_quantity <> 36 OR v_qty_item.faulty_quantity <> 4 OR v_qty_item.quantity <> 40 THEN
    RAISE EXCEPTION 'PARTIAL SPLIT TEST FAILED: Unexpected breakdown (%/%/% status=%).',
      v_qty_item.available_quantity, v_qty_item.faulty_quantity, v_qty_item.quantity, v_qty_item.status;
  END IF;

  -- Authenticated user CANNOT call private workflow partial allocation helper directly
  BEGIN
    PERFORM tcems_private.transition_quantity_stock_allocation(v_qty_item.id, 'Available', 'Reserved', 10, NULL, 'Unauthorized manual reserve', v_stock_id);
    RAISE EXCEPTION 'SECURITY TEST FAILED: Authenticated user called private workflow allocation helper!';
  EXCEPTION
    WHEN insufficient_privilege THEN NULL;
    WHEN OTHERS THEN
      IF SQLERRM LIKE 'SECURITY TEST FAILED%' THEN RAISE; END IF;
  END;

  -- Simulate authorized future workflow reserving 10 of 36 available units (batch status stays Available!)
  EXECUTE 'RESET ROLE';
  v_qty_item := tcems_private.transition_quantity_stock_allocation(
    v_qty_item.id, 'Available', 'Reserved', 10, NULL, 'Future workflow reservation #REQ-1', v_stock_id
  );
  IF v_qty_item.status <> 'Available' OR v_qty_item.available_quantity <> 26 OR v_qty_item.reserved_quantity <> 10 OR v_qty_item.quantity <> 40 THEN
    RAISE EXCEPTION 'PARTIAL ALLOCATION TEST FAILED: Expected Avail=26, Res=10, Faulty=4, Status=Available.';
  END IF;

  -- Switch back to Stock Controller: whole-batch status change blocked while 10 units are allocated,
  -- while increase_equipment_stock (+14) cleanly raises available_quantity to 40 and total to 54
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_stock_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_stock_id::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

  BEGIN
    PERFORM public.update_equipment_item_state(v_qty_item.id, 'Faulty', NULL, NULL, NULL, 'Whole batch overwrite attempt');
    RAISE EXCEPTION 'ALLOCATION GUARD TEST FAILED: Overwrote allocated quantity batch status!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%allocated unit%' THEN RAISE; END IF;
  END;

  v_qty_item := public.increase_equipment_stock(v_qty_item.id, 14, 'Bin B-04', 'Additional restock');
  IF v_qty_item.available_quantity <> 40 OR v_qty_item.quantity <> 54 THEN
    RAISE EXCEPTION 'RESTOCK TEST FAILED: Expected available=40, total=54 after restock, got %/%', v_qty_item.available_quantity, v_qty_item.quantity;
  END IF;

  -- --------------------------------------------------------------------------
  -- 4. Inactive Category & Inactive Equipment Type Guards
  -- --------------------------------------------------------------------------
  v_ser_item := public.receive_equipment_stock(
    v_type_in_inactive_cat_id, 'New', 'Bin I-01', CURRENT_DATE, 5, 'Available', NULL, NULL, NULL, 'Before deactivation'
  );

  -- Deactivate parent category as Stock Controller
  UPDATE public.equipment_categories SET is_active = false WHERE id = v_inactive_cat_id;

  -- Receiving under inactive category MUST fail
  BEGIN
    PERFORM public.receive_equipment_stock(
      v_type_in_inactive_cat_id, 'New', 'Bin I-01', CURRENT_DATE, 5, 'Available', NULL, NULL, NULL, 'Under inactive category'
    );
    RAISE EXCEPTION 'LIFECYCLE TEST FAILED: Received stock under an inactive category!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%inactive equipment category%' THEN RAISE; END IF;
  END;

  -- Increasing stock under inactive category MUST fail
  BEGIN
    PERFORM public.increase_equipment_stock(v_ser_item.id, 3, 'Bin I-01', 'Increase under inactive category');
    RAISE EXCEPTION 'LIFECYCLE TEST FAILED: Increased stock under an inactive category!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%inactive equipment category%' THEN RAISE; END IF;
  END;

  -- Deactivate equipment type directly and check increase fails
  UPDATE public.equipment_categories SET is_active = true WHERE id = v_inactive_cat_id;
  UPDATE public.equipment_types SET is_active = false WHERE id = v_type_in_inactive_cat_id;

  BEGIN
    PERFORM public.increase_equipment_stock(v_ser_item.id, 3, 'Bin I-01', 'Increase under inactive type');
    RAISE EXCEPTION 'LIFECYCLE TEST FAILED: Increased stock under an inactive equipment type!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%inactive equipment type%' THEN RAISE; END IF;
  END;

  -- --------------------------------------------------------------------------
  -- 5. Atomic Bulk Import rollback check & valid import
  -- --------------------------------------------------------------------------
  BEGIN
    PERFORM public.bulk_import_inventory(
      'rollback-test.csv',
      jsonb_build_array(
        jsonb_build_object(
          'equipment_type_id', v_type_kit_id,
          'condition', 'New',
          'current_location', 'HQ Bay 9',
          'quantity', 1,
          'status', 'Available',
          'kit_serial_number', 'KIT-ATOMIC-SHOULD-ROLLBACK',
          'ut_id', 'UT-ATOMIC-1',
          'router_serial_number', 'RTR-ATOMIC-1'
        ),
        jsonb_build_object(
          'equipment_type_id', v_type_kit_id,
          'condition', 'New',
          'current_location', 'HQ Bay 9',
          'quantity', 1,
          'status', 'Available',
          'kit_serial_number', 'KIT-TST-1001',
          'ut_id', 'UT-ATOMIC-2',
          'router_serial_number', 'RTR-ATOMIC-2'
        )
      )
    );
    RAISE EXCEPTION 'ATOMICITY TEST FAILED: Bulk import with duplicate row did not fail!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%Import aborted%' THEN RAISE; END IF;
  END;

  SELECT count(*) INTO v_row_count FROM public.equipment_items WHERE kit_serial_number = 'KIT-ATOMIC-SHOULD-ROLLBACK';
  IF v_row_count <> 0 THEN
    RAISE EXCEPTION 'ATOMICITY TEST FAILED: Row 1 persisted despite bulk import failure!';
  END IF;

  v_bulk_result := public.bulk_import_inventory(
    'valid-batch.xlsx',
    jsonb_build_array(
      jsonb_build_object(
        'equipment_type_id', v_type_kit_id,
        'condition', 'New',
        'current_location', 'HQ Bay 9',
        'quantity', 1,
        'status', 'Available',
        'kit_serial_number', 'KIT-BULK-2001',
        'ut_id', 'UT-BULK-2001',
        'router_serial_number', 'RTR-BULK-2001'
      )
    )
  );
  IF (v_bulk_result->>'imported_count')::integer <> 1 THEN
    RAISE EXCEPTION 'BULK IMPORT TEST FAILED: Expected 1 imported item.';
  END IF;

  -- Faulty serialized item for oversight visibility test
  PERFORM public.receive_equipment_stock(
    v_type_kit_id, 'Damaged', 'Quarantine Shelf', CURRENT_DATE, 1, 'Faulty',
    'KIT-FLT-9001', 'UT-FLT-9001', 'RTR-FLT-9001', 'Dead power injector'
  );

  -- --------------------------------------------------------------------------
  -- 6. Finance Manager read-only oversight (can read Faulty, cannot write)
  -- --------------------------------------------------------------------------
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_finance_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_finance_id::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

  SELECT count(*) INTO v_row_count FROM public.equipment_items WHERE kit_serial_number = 'KIT-FLT-9001';
  IF v_row_count <> 1 THEN
    RAISE EXCEPTION 'OVERSIGHT TEST FAILED: Finance Manager could not read full inventory oversight.';
  END IF;

  BEGIN
    PERFORM public.increase_equipment_stock(v_qty_item.id, 10, 'Bin B-04', 'Unauthorized Finance write');
    RAISE EXCEPTION 'SECURITY TEST FAILED: Finance Manager modified stock!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%Stock Controllers%' THEN RAISE; END IF;
  END;

  -- --------------------------------------------------------------------------
  -- 7. Standard active employee (Requester) sees requestable availability ONLY
  --    and sees accurate available_quantity (40) excluding reserved/faulty units
  -- --------------------------------------------------------------------------
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_requester_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_requester_id::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

  SELECT count(*) INTO v_row_count FROM public.equipment_items;
  IF v_row_count <> 0 THEN
    RAISE EXCEPTION 'LEAST-PRIVILEGE TEST FAILED: Requester could query internal equipment_items directly!';
  END IF;

  SELECT count(*) INTO v_row_count FROM public.stock_movements;
  IF v_row_count <> 0 THEN
    RAISE EXCEPTION 'LEAST-PRIVILEGE TEST FAILED: Requester could read internal stock_movements!';
  END IF;

  SELECT available_quantity INTO v_row_count
  FROM public.requestable_equipment_availability
  WHERE equipment_type_id = v_type_qty_id;
  IF v_row_count <> 40 THEN
    RAISE EXCEPTION 'AVAILABILITY TEST FAILED: Expected 40 available cables visible to Requester (54 total - 10 reserved - 4 faulty), got %.', v_row_count;
  END IF;

  BEGIN
    INSERT INTO public.equipment_categories (code, name) VALUES ('TST-ROG', 'Rogue Category');
    RAISE EXCEPTION 'SECURITY TEST FAILED: Requester created an equipment category!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM LIKE 'SECURITY TEST FAILED%' THEN RAISE; END IF;
  END;

  EXECUTE 'RESET ROLE';
  RAISE NOTICE 'ALL HARDENED PHASE 2A INVENTORY SECURITY & FUNCTIONAL TESTS PASSED.';
END;
$$;

ROLLBACK;
