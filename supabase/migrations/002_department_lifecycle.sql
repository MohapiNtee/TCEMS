-- ============================================================================
-- T-Connect Equipment Management System (TCEMS)
-- Incremental Migration 002: Department Deactivation & Reactivation Lifecycle
-- ============================================================================
-- Compatible with databases provisioned by 001_tcems_phase1_schema.sql.
-- Preserves all existing departments, employees, RLS policies, grants, and
-- immutable audit records. Uses the existing `public.departments.is_active` field.
-- ============================================================================

-- 1. Safely extend audit_action_type enum outside any transaction/DO block
ALTER TYPE public.audit_action_type ADD VALUE IF NOT EXISTS 'DEPARTMENT_DEACTIVATED';
ALTER TYPE public.audit_action_type ADD VALUE IF NOT EXISTS 'DEPARTMENT_REACTIVATED';

-- 2. Exclude inactive departments from equipment request eligibility
CREATE OR REPLACE FUNCTION tcems_private.can_request_equipment()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.employees e
    JOIN public.departments d ON d.id = e.department_id
    WHERE e.id = auth.uid()
      AND e.status = 'active'
      AND d.is_active = true
      AND d.can_request_equipment = true
  );
$$;

REVOKE ALL ON FUNCTION tcems_private.can_request_equipment() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION tcems_private.can_request_equipment() TO authenticated, service_role;

-- 3. Enforce Administrator-only department writes and block deactivation
--    while any employees remain assigned to the department.
CREATE OR REPLACE FUNCTION tcems_private.enforce_department_write_guard()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_caller_uid uuid;
  v_jwt_role text;
  v_active_role text;
  v_session_user text;
  v_is_authenticated_admin boolean;
  v_is_service_role boolean;
  v_is_dashboard_operator boolean;
  v_is_privileged_context boolean;
  v_assigned_count integer;
BEGIN
  v_caller_uid := auth.uid();
  v_jwt_role := auth.role();
  v_active_role := NULLIF(current_setting('role', true), 'none');
  v_session_user := session_user;

  v_is_authenticated_admin := (
    v_active_role = 'authenticated'
    AND v_jwt_role = 'authenticated'
    AND v_caller_uid IS NOT NULL
    AND tcems_private.is_admin()
  );

  v_is_service_role := (
    v_active_role = 'service_role'
    AND v_jwt_role = 'service_role'
  );

  v_is_dashboard_operator := (
    v_session_user IN ('postgres', 'supabase_admin')
    AND COALESCE(v_active_role, v_session_user) IN ('postgres', 'supabase_admin')
    AND NULLIF(v_jwt_role, '') IS NULL
    AND v_caller_uid IS NULL
  );

  v_is_privileged_context := (
    v_is_authenticated_admin
    OR v_is_service_role
    OR v_is_dashboard_operator
  );

  IF NOT v_is_privileged_context THEN
    RAISE EXCEPTION 'Permission denied: only Administrators can manage departments.';
  END IF;

  NEW.can_request_equipment := true;

  IF TG_OP = 'UPDATE' THEN
    IF NEW.id IS DISTINCT FROM OLD.id OR NEW.created_at IS DISTINCT FROM OLD.created_at THEN
      RAISE EXCEPTION 'Protected department metadata (id, created_at) cannot be modified.';
    END IF;

    IF OLD.is_active = true AND NEW.is_active = false THEN
      SELECT count(*)::integer INTO v_assigned_count
      FROM public.employees
      WHERE department_id = OLD.id;

      IF v_assigned_count > 0 THEN
        RAISE EXCEPTION 'Cannot deactivate department "%" (%) while % assigned employee(s) remain linked. Reassign all employees first.',
          OLD.name, OLD.code, v_assigned_count;
      END IF;
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION tcems_private.enforce_department_write_guard() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_department_write_guard ON public.departments;
CREATE TRIGGER trg_department_write_guard
  BEFORE INSERT OR UPDATE ON public.departments
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.enforce_department_write_guard();

-- 4. Exclude inactive departments from new employee registration and reassignment
CREATE OR REPLACE FUNCTION tcems_private.enforce_employee_write_guard()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_caller_uid uuid;
  v_jwt_role text;
  v_active_role text;
  v_session_user text;
  v_is_authenticated_admin boolean;
  v_is_service_role boolean;
  v_is_dashboard_operator boolean;
  v_is_privileged_context boolean;
BEGIN
  v_caller_uid := auth.uid();
  v_jwt_role := auth.role();
  v_active_role := NULLIF(current_setting('role', true), 'none');
  v_session_user := session_user;

  -- 1. Authenticated active Administrator verified against database-stored role & status
  v_is_authenticated_admin := (
    v_active_role = 'authenticated'
    AND v_jwt_role = 'authenticated'
    AND v_caller_uid IS NOT NULL
    AND tcems_private.is_admin()
  );

  -- 2. Trusted server-side service_role JWT & PostgreSQL role context
  v_is_service_role := (
    v_active_role = 'service_role'
    AND v_jwt_role = 'service_role'
  );

  -- 3. Direct Supabase Dashboard SQL Editor / migration session (no API/JWT role active)
  v_is_dashboard_operator := (
    v_session_user IN ('postgres', 'supabase_admin')
    AND COALESCE(v_active_role, v_session_user) IN ('postgres', 'supabase_admin')
    AND NULLIF(v_jwt_role, '') IS NULL
    AND v_caller_uid IS NULL
  );

  v_is_privileged_context := (
    v_is_authenticated_admin
    OR v_is_service_role
    OR v_is_dashboard_operator
  );

  IF TG_OP = 'INSERT' THEN
    IF NOT v_is_privileged_context THEN
      RAISE EXCEPTION 'Permission denied: only Administrators can register employees.';
    END IF;
    IF NOT EXISTS (
      SELECT 1 FROM public.departments d WHERE d.id = NEW.department_id AND d.is_active = true
    ) THEN
      RAISE EXCEPTION 'Cannot assign new employee to an inactive department.';
    END IF;
    NEW.created_by := COALESCE(NEW.created_by, v_caller_uid);
    IF NEW.status = 'deactivated' THEN
      NEW.deactivated_at := COALESCE(NEW.deactivated_at, now());
      NEW.deactivated_by := COALESCE(NEW.deactivated_by, v_caller_uid);
    ELSE
      NEW.deactivated_at := NULL;
      NEW.deactivated_by := NULL;
    END IF;
    RETURN NEW;
  END IF;

  IF TG_OP = 'UPDATE' THEN
    -- Immutable identity primary key & creation lineage cannot change even for admins
    IF NEW.id IS DISTINCT FROM OLD.id
       OR NEW.created_at IS DISTINCT FROM OLD.created_at
       OR NEW.created_by IS DISTINCT FROM OLD.created_by THEN
      RAISE EXCEPTION 'Protected identity metadata (id, created_at, created_by) cannot be modified.';
    END IF;

    IF v_is_privileged_context THEN
      -- Exclude inactive departments from employee reassignment
      IF NEW.department_id IS DISTINCT FROM OLD.department_id THEN
        IF NOT EXISTS (
          SELECT 1 FROM public.departments d WHERE d.id = NEW.department_id AND d.is_active = true
        ) THEN
          RAISE EXCEPTION 'Cannot reassign employee to an inactive department.';
        END IF;
      END IF;

      -- Prevent demoting or deactivating the last active Administrator
      IF OLD.role = 'Administrator' AND OLD.status = 'active'
         AND (NEW.role <> 'Administrator' OR NEW.status <> 'active') THEN
        IF NOT EXISTS (
          SELECT 1
          FROM public.employees
          WHERE role = 'Administrator'
            AND status = 'active'
            AND id <> OLD.id
        ) THEN
          RAISE EXCEPTION 'Cannot demote or deactivate the last active Administrator account.';
        END IF;
      END IF;

      -- Maintain consistent deactivation metadata
      IF NEW.status IS DISTINCT FROM OLD.status THEN
        IF NEW.status = 'deactivated' THEN
          NEW.deactivated_at := COALESCE(NEW.deactivated_at, now());
          NEW.deactivated_by := COALESCE(NEW.deactivated_by, v_caller_uid);
        ELSE
          NEW.deactivated_at := NULL;
          NEW.deactivated_by := NULL;
        END IF;
      END IF;

      RETURN NEW;
    END IF;

    -- Active non-administrators updating their own row can ONLY modify phone and last_sign_in_at
    IF v_active_role = 'authenticated'
       AND v_jwt_role = 'authenticated'
       AND v_caller_uid IS NOT NULL
       AND v_caller_uid = OLD.id
       AND OLD.status = 'active' THEN
      IF NEW.employee_code IS DISTINCT FROM OLD.employee_code
         OR NEW.email IS DISTINCT FROM OLD.email
         OR NEW.full_name IS DISTINCT FROM OLD.full_name
         OR NEW.job_title IS DISTINCT FROM OLD.job_title
         OR NEW.role IS DISTINCT FROM OLD.role
         OR NEW.department_id IS DISTINCT FROM OLD.department_id
         OR NEW.status IS DISTINCT FROM OLD.status
         OR NEW.deactivated_at IS DISTINCT FROM OLD.deactivated_at
         OR NEW.deactivated_by IS DISTINCT FROM OLD.deactivated_by THEN
        RAISE EXCEPTION 'Permission denied: protected employee fields can only be modified by an Administrator.';
      END IF;
      RETURN NEW;
    END IF;

    RAISE EXCEPTION 'Permission denied.';
  END IF;

  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION tcems_private.enforce_employee_write_guard() FROM PUBLIC, anon, authenticated;

-- 5. Record dedicated DEPARTMENT_DEACTIVATED and DEPARTMENT_REACTIVATED audit entries
CREATE OR REPLACE FUNCTION tcems_private.audit_department_changes()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_actor_id uuid;
  v_actor_email text;
  v_actor_role text;
BEGIN
  v_actor_id := auth.uid();
  IF v_actor_id IS NOT NULL THEN
    SELECT email, role::text
    INTO v_actor_email, v_actor_role
    FROM public.employees
    WHERE id = v_actor_id;
  END IF;

  v_actor_email := COALESCE(v_actor_email, 'system@tconnect.internal');
  v_actor_role := COALESCE(v_actor_role, 'Supabase Dashboard / System');

  IF TG_OP = 'INSERT' THEN
    INSERT INTO public.audit_logs (
      actor_id, actor_email, actor_role, target_department_id,
      action, summary, new_values
    ) VALUES (
      v_actor_id, v_actor_email, v_actor_role, NEW.id,
      'DEPARTMENT_CREATED',
      format('Created department %s (%s) with equipment request eligibility enabled.', NEW.name, NEW.code),
      jsonb_build_object('code', NEW.code, 'name', NEW.name, 'cost_center', NEW.cost_center, 'can_request_equipment', NEW.can_request_equipment, 'is_active', NEW.is_active)
    );
    RETURN NEW;
  END IF;

  IF TG_OP = 'UPDATE' THEN
    IF NEW.is_active IS DISTINCT FROM OLD.is_active THEN
      INSERT INTO public.audit_logs (
        actor_id, actor_email, actor_role, target_department_id,
        action, summary, previous_values, new_values
      ) VALUES (
        v_actor_id,
        v_actor_email,
        v_actor_role,
        NEW.id,
        CASE WHEN NEW.is_active = false THEN 'DEPARTMENT_DEACTIVATED'::public.audit_action_type ELSE 'DEPARTMENT_REACTIVATED'::public.audit_action_type END,
        format('%s department %s (%s).', CASE WHEN NEW.is_active = false THEN 'Deactivated' ELSE 'Reactivated' END, NEW.name, NEW.code),
        jsonb_build_object('code', OLD.code, 'name', OLD.name, 'is_active', OLD.is_active),
        jsonb_build_object('code', NEW.code, 'name', NEW.name, 'is_active', NEW.is_active)
      );
    END IF;

    IF NEW.code IS DISTINCT FROM OLD.code
       OR NEW.name IS DISTINCT FROM OLD.name
       OR NEW.cost_center IS DISTINCT FROM OLD.cost_center
       OR NEW.description IS DISTINCT FROM OLD.description THEN
      INSERT INTO public.audit_logs (
        actor_id, actor_email, actor_role, target_department_id,
        action, summary, previous_values, new_values
      ) VALUES (
        v_actor_id, v_actor_email, v_actor_role, NEW.id,
        'DEPARTMENT_UPDATED',
        format('Updated department %s (%s).', NEW.name, NEW.code),
        jsonb_build_object('code', OLD.code, 'name', OLD.name, 'cost_center', OLD.cost_center, 'is_active', OLD.is_active),
        jsonb_build_object('code', NEW.code, 'name', NEW.name, 'cost_center', NEW.cost_center, 'is_active', NEW.is_active)
      );
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION tcems_private.audit_department_changes() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_audit_department_changes ON public.departments;
CREATE TRIGGER trg_audit_department_changes
  AFTER INSERT OR UPDATE ON public.departments
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.audit_department_changes();
