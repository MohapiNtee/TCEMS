-- ============================================================================
-- TCEMS Phase 1 - SQL Security & Privilege-Escalation Verification Tests
-- ============================================================================
-- Run inside Supabase SQL Editor (executes inside a rolled-back transaction
-- so no test records persist in your database).
-- ============================================================================

BEGIN;

DO $$
DECLARE
  v_admin_id uuid := gen_random_uuid();
  v_requester_id uuid := gen_random_uuid();
  v_deactivated_id uuid := gen_random_uuid();
  v_rogue_id uuid := gen_random_uuid();
  v_dept_it uuid;
  v_dept_ops uuid;
  v_row_count int;
  v_audit_count int;
  v_other_admins int;
BEGIN
  -- 1. Locate seeded departments
  SELECT id INTO v_dept_it FROM public.departments WHERE code = 'IT-SYS' LIMIT 1;
  SELECT id INTO v_dept_ops FROM public.departments WHERE code = 'NET-OPS' LIMIT 1;
  IF v_dept_it IS NULL OR v_dept_ops IS NULL THEN
    RAISE EXCEPTION 'Precondition failed: seeded departments IT-SYS and NET-OPS must exist.';
  END IF;

  -- 2. Provision temporary auth.users fixtures (rolled back at end of test)
  INSERT INTO auth.users (id, instance_id, aud, role, email, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
  VALUES
    (v_admin_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'test-admin@tconnect.local', '{}'::jsonb, '{}'::jsonb, now(), now()),
    (v_requester_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'test-requester@tconnect.local', '{}'::jsonb, '{}'::jsonb, now(), now()),
    (v_deactivated_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'test-deactivated@tconnect.local', '{}'::jsonb, '{}'::jsonb, now(), now()),
    (v_rogue_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'test-rogue@tconnect.local', '{}'::jsonb, '{}'::jsonb, now(), now());

  -- 3. Provision test employees as dashboard operator
  INSERT INTO public.employees (id, employee_code, email, full_name, job_title, role, department_id, status)
  VALUES
    (v_admin_id, 'TST-ADM-1', 'test-admin@tconnect.local', 'Test Admin', 'Systems Administrator', 'Administrator', v_dept_it, 'active'),
    (v_requester_id, 'TST-REQ-1', 'test-requester@tconnect.local', 'Test Requester', 'Operations Analyst', 'Requester', v_dept_it, 'active'),
    (v_deactivated_id, 'TST-DEC-1', 'test-deactivated@tconnect.local', 'Test Deactivated', 'Former Contractor', 'Requester', v_dept_it, 'deactivated');

  -- --------------------------------------------------------------------------
  -- Switch into ordinary authenticated employee context (Requester)
  -- --------------------------------------------------------------------------
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_requester_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_requester_id::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

  -- TEST 1: Ordinary employee CANNOT promote themselves to Administrator
  BEGIN
    UPDATE public.employees
    SET role = 'Administrator'
    WHERE id = v_requester_id;
    RAISE EXCEPTION 'SECURITY TEST FAILED: Requester was able to promote themselves to Administrator!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%protected employee fields%' THEN
        RAISE;
      END IF;
  END;

  -- TEST 2: Ordinary employee CANNOT change their department
  BEGIN
    UPDATE public.employees
    SET department_id = v_dept_ops
    WHERE id = v_requester_id;
    RAISE EXCEPTION 'SECURITY TEST FAILED: Requester was able to change their department!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%protected employee fields%' THEN
        RAISE;
      END IF;
  END;

  -- TEST 3: Ordinary employee CANNOT change their own account status
  BEGIN
    UPDATE public.employees
    SET status = 'deactivated'
    WHERE id = v_requester_id;
    RAISE EXCEPTION 'SECURITY TEST FAILED: Requester was able to alter their own account status!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%protected employee fields%' THEN
        RAISE;
      END IF;
  END;

  -- TEST 4: Ordinary employee CANNOT insert a new employee record (even as Requester or Admin)
  BEGIN
    INSERT INTO public.employees (id, employee_code, email, full_name, job_title, role, department_id, status)
    VALUES (v_rogue_id, 'TST-ROG-1', 'test-rogue@tconnect.local', 'Rogue User', 'Self Added', 'Administrator', v_dept_it, 'active');
    RAISE EXCEPTION 'SECURITY TEST FAILED: Non-admin authenticated user inserted an employee row!';
  EXCEPTION
    WHEN insufficient_privilege OR OTHERS THEN
      IF SQLERRM LIKE 'SECURITY TEST FAILED%' THEN
        RAISE;
      END IF;
  END;

  -- TEST 5: Ordinary employee CANNOT modify another employee's row
  UPDATE public.employees
  SET role = 'Security Officer'
  WHERE id = v_admin_id;
  GET DIAGNOSTICS v_row_count = ROW_COUNT;
  IF v_row_count <> 0 THEN
    RAISE EXCEPTION 'SECURITY TEST FAILED: Requester modified another employee row!';
  END IF;

  -- TEST 6: Ordinary employee CAN update allowed non-privileged fields (phone / last_sign_in_at)
  UPDATE public.employees
  SET phone = '+1-555-0142', last_sign_in_at = now()
  WHERE id = v_requester_id;
  GET DIAGNOSTICS v_row_count = ROW_COUNT;
  IF v_row_count <> 1 THEN
    RAISE EXCEPTION 'FUNCTIONAL TEST FAILED: Active employee could not update allowed self-service fields.';
  END IF;

  -- TEST 7: Least-privilege read isolation on public.employees vs public.employee_directory
  SELECT count(*) INTO v_row_count FROM public.employees;
  IF v_row_count <> 1 THEN
    RAISE EXCEPTION 'LEAST-PRIVILEGE TEST FAILED: Ordinary employee saw % rows in public.employees (expected 1).', v_row_count;
  END IF;

  SELECT count(*) INTO v_row_count FROM public.employee_directory;
  IF v_row_count < 2 THEN
    RAISE EXCEPTION 'DIRECTORY TEST FAILED: Active employee should see active colleagues in public.employee_directory.';
  END IF;

  -- TEST 8: Equipment request eligibility holds for ordinary active employees
  IF NOT tcems_private.can_request_equipment() THEN
    RAISE EXCEPTION 'FUNCTIONAL TEST FAILED: Active employee should be eligible to request equipment.';
  END IF;

  -- TEST 9: Ordinary authenticated user CANNOT invoke bootstrap_first_administrator
  BEGIN
    PERFORM tcems_private.bootstrap_first_administrator(v_rogue_id, 'TST-ROG-2', 'Rogue Bootstrap');
    RAISE EXCEPTION 'SECURITY TEST FAILED: Authenticated user invoked bootstrap_first_administrator!';
  EXCEPTION
    WHEN insufficient_privilege OR OTHERS THEN
      IF SQLERRM LIKE 'SECURITY TEST FAILED%' THEN
        RAISE;
      END IF;
  END;

  -- --------------------------------------------------------------------------
  -- Switch into deactivated employee context
  -- --------------------------------------------------------------------------
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_deactivated_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_deactivated_id::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

  -- TEST 10: Deactivated account CANNOT reactivate itself
  UPDATE public.employees
  SET status = 'active'
  WHERE id = v_deactivated_id;
  GET DIAGNOSTICS v_row_count = ROW_COUNT;
  IF v_row_count <> 0 THEN
    RAISE EXCEPTION 'SECURITY TEST FAILED: Deactivated account reactivated itself!';
  END IF;

  -- TEST 11: Deactivated account CANNOT request equipment
  IF tcems_private.can_request_equipment() THEN
    RAISE EXCEPTION 'SECURITY TEST FAILED: Deactivated account reported eligible to request equipment!';
  END IF;

  -- --------------------------------------------------------------------------
  -- Switch into authenticated Administrator context
  -- --------------------------------------------------------------------------
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_admin_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_admin_id::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

  -- TEST 12: Active Administrator CAN change another employee's role & audit log is created
  UPDATE public.employees
  SET role = 'Technician'
  WHERE id = v_requester_id;
  GET DIAGNOSTICS v_row_count = ROW_COUNT;
  IF v_row_count <> 1 THEN
    RAISE EXCEPTION 'ADMIN TEST FAILED: Administrator could not update employee role.';
  END IF;

  SELECT count(*) INTO v_audit_count
  FROM public.audit_logs
  WHERE target_employee_id = v_requester_id
    AND action = 'ROLE_CHANGED'
    AND actor_id = v_admin_id;
  IF v_audit_count <> 1 THEN
    RAISE EXCEPTION 'AUDIT TEST FAILED: Expected automatic ROLE_CHANGED audit log for admin action.';
  END IF;

  -- TEST 13: Last active Administrator CANNOT be demoted or deactivated
  SELECT count(*) INTO v_other_admins
  FROM public.employees
  WHERE role = 'Administrator'
    AND status = 'active'
    AND id <> v_admin_id;

  IF v_other_admins = 0 THEN
    BEGIN
      UPDATE public.employees
      SET role = 'Requester'
      WHERE id = v_admin_id;
      RAISE EXCEPTION 'ADMIN GUARD TEST FAILED: Last active Administrator was demoted!';
    EXCEPTION
      WHEN OTHERS THEN
        IF SQLERRM NOT LIKE '%last active Administrator%' THEN
          RAISE;
        END IF;
    END;
  ELSE
    RAISE NOTICE 'TEST 13 NOTE: Skipped last-admin guard assertion because % pre-existing active Administrator(s) exist.', v_other_admins;
  END IF;

  -- TEST 14: Ordinary employee CANNOT deactivate a department
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_requester_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_requester_id::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

  UPDATE public.departments SET is_active = false WHERE id = v_dept_ops;
  GET DIAGNOSTICS v_row_count = ROW_COUNT;
  IF v_row_count <> 0 THEN
    RAISE EXCEPTION 'SECURITY TEST FAILED: Non-admin employee was able to deactivate a department!';
  END IF;

  -- Switch back to Administrator for department lifecycle tests
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_admin_id::text, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_admin_id::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

  -- TEST 15: Administrator CANNOT deactivate a department that has assigned employees
  BEGIN
    UPDATE public.departments SET is_active = false WHERE id = v_dept_it;
    RAISE EXCEPTION 'BUSINESS RULE TEST FAILED: Department with assigned employees was deactivated!';
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLERRM NOT LIKE '%assigned employee%' THEN
        RAISE;
      END IF;
  END;

  -- TEST 16: Administrator CAN deactivate an empty department and audit log is recorded
  DECLARE
    v_temp_dept_id uuid;
  BEGIN
    INSERT INTO public.departments (code, name, cost_center, description, can_request_equipment, is_active)
    VALUES ('TST-DPT', 'Temporary Test Dept', 'CC-9999', 'Lifecycle test unit', true, true)
    RETURNING id INTO v_temp_dept_id;

    UPDATE public.departments SET is_active = false WHERE id = v_temp_dept_id;

    SELECT count(*) INTO v_audit_count
    FROM public.audit_logs
    WHERE target_department_id = v_temp_dept_id
      AND action = 'DEPARTMENT_DEACTIVATED'
      AND actor_id = v_admin_id;
    IF v_audit_count <> 1 THEN
      RAISE EXCEPTION 'AUDIT TEST FAILED: Expected DEPARTMENT_DEACTIVATED audit log.';
    END IF;

    -- TEST 17: Cannot assign an employee to an inactive department
    BEGIN
      INSERT INTO public.employees (id, employee_code, email, full_name, job_title, role, department_id, status)
      VALUES (v_rogue_id, 'TST-ROG-3', 'test-rogue@tconnect.local', 'Inactive Dept Assign', 'Analyst', 'Requester', v_temp_dept_id, 'active');
      RAISE EXCEPTION 'BUSINESS RULE TEST FAILED: Assigned new employee to inactive department!';
    EXCEPTION
      WHEN OTHERS THEN
        IF SQLERRM NOT LIKE '%inactive department%' THEN
          RAISE;
        END IF;
    END;

    -- TEST 18: Administrator CAN reactivate an inactive department and audit log is recorded
    UPDATE public.departments SET is_active = true WHERE id = v_temp_dept_id;

    SELECT count(*) INTO v_audit_count
    FROM public.audit_logs
    WHERE target_department_id = v_temp_dept_id
      AND action = 'DEPARTMENT_REACTIVATED'
      AND actor_id = v_admin_id;
    IF v_audit_count <> 1 THEN
      RAISE EXCEPTION 'AUDIT TEST FAILED: Expected DEPARTMENT_REACTIVATED audit log.';
    END IF;
  END;

  EXECUTE 'RESET ROLE';
  RAISE NOTICE 'ALL 18 TCEMS PHASE 1 SECURITY & RBAC TESTS PASSED.';
END;
$$;

ROLLBACK;
