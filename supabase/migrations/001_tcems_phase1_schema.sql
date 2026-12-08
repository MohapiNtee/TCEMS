-- ============================================================================
-- T-Connect Equipment Management System (TCEMS) - Phase 1 Hardened Schema & RLS
-- ============================================================================
-- Run this migration in your Supabase SQL Editor or via Supabase CLI:
--   supabase db push
-- ============================================================================

CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- 1. Private Internal Schema for Privileged Helpers & Triggers
--    Not exposed by PostgREST; execution and schema usage strictly controlled.
CREATE SCHEMA IF NOT EXISTS tcems_private;
REVOKE ALL ON SCHEMA tcems_private FROM PUBLIC;
REVOKE ALL ON SCHEMA tcems_private FROM anon, authenticated;

-- 2. Domain Enums
DO $$ BEGIN
  CREATE TYPE public.tcems_role AS ENUM (
    'Administrator',
    'Requester',
    'Technician',
    'Stock Controller',
    'Finance Manager',
    'Managing Director',
    'Security Officer'
  );
EXCEPTION
  WHEN duplicate_object THEN NULL;
END $$;

DO $$ BEGIN
  CREATE TYPE public.account_status AS ENUM (
    'active',
    'deactivated'
  );
EXCEPTION
  WHEN duplicate_object THEN NULL;
END $$;

DO $$ BEGIN
  CREATE TYPE public.audit_action_type AS ENUM (
    'EMPLOYEE_REGISTERED',
    'ROLE_CHANGED',
    'DEPARTMENT_CHANGED',
    'ACCOUNT_ACTIVATED',
    'ACCOUNT_DEACTIVATED',
    'PROFILE_UPDATED',
    'DEPARTMENT_CREATED',
    'DEPARTMENT_UPDATED',
    'DEPARTMENT_DEACTIVATED',
    'DEPARTMENT_REACTIVATED',
    'PASSWORD_RESET_REQUESTED',
    'PASSWORD_UPDATED',
    'LOGIN_BLOCKED_DEACTIVATED'
  );
EXCEPTION
  WHEN duplicate_object THEN NULL;
END $$;

ALTER TYPE public.audit_action_type ADD VALUE IF NOT EXISTS 'DEPARTMENT_DEACTIVATED';
ALTER TYPE public.audit_action_type ADD VALUE IF NOT EXISTS 'DEPARTMENT_REACTIVATED';

-- 3. Departments Table (All departments are strictly permitted to request equipment)
CREATE TABLE IF NOT EXISTS public.departments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  code text NOT NULL UNIQUE,
  name text NOT NULL UNIQUE,
  description text NOT NULL DEFAULT '',
  cost_center text NOT NULL,
  can_request_equipment boolean NOT NULL DEFAULT true CHECK (can_request_equipment = true),
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

-- 4. Employees Table (1:1 with Supabase auth.users)
CREATE TABLE IF NOT EXISTS public.employees (
  id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  employee_code text NOT NULL UNIQUE,
  email text NOT NULL UNIQUE,
  full_name text NOT NULL,
  job_title text NOT NULL,
  role public.tcems_role NOT NULL DEFAULT 'Requester',
  department_id uuid NOT NULL REFERENCES public.departments(id) ON DELETE RESTRICT,
  status public.account_status NOT NULL DEFAULT 'active',
  phone text DEFAULT '',
  created_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  deactivated_at timestamptz,
  deactivated_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  last_sign_in_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_employees_department ON public.employees(department_id);
CREATE INDEX IF NOT EXISTS idx_employees_role ON public.employees(role);
CREATE INDEX IF NOT EXISTS idx_employees_status ON public.employees(status);

-- 5. Immutable Audit Logs Table
CREATE TABLE IF NOT EXISTS public.audit_logs (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  actor_id uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  actor_email text NOT NULL,
  actor_role text NOT NULL,
  target_employee_id uuid REFERENCES public.employees(id) ON DELETE SET NULL,
  target_email text,
  target_department_id uuid REFERENCES public.departments(id) ON DELETE SET NULL,
  action public.audit_action_type NOT NULL,
  summary text NOT NULL,
  previous_values jsonb,
  new_values jsonb,
  ip_address text,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_audit_logs_created_at ON public.audit_logs(created_at DESC);
CREATE INDEX IF NOT EXISTS idx_audit_logs_action ON public.audit_logs(action);
CREATE INDEX IF NOT EXISTS idx_audit_logs_target_employee ON public.audit_logs(target_employee_id);

-- 6. Private SECURITY DEFINER Helper Functions (pinned search_path, zero-arg caller binding)
--    Clean up legacy public helper functions if upgrading from an earlier draft.
DROP POLICY IF EXISTS "Active employees can read departments" ON public.departments;
DROP POLICY IF EXISTS "Administrators can insert departments" ON public.departments;
DROP POLICY IF EXISTS "Administrators can update departments" ON public.departments;
DROP POLICY IF EXISTS "Active employees can read own profile" ON public.employees;
DROP POLICY IF EXISTS "Privileged roles can read all employees" ON public.employees;
DROP POLICY IF EXISTS "Active employees can read active colleagues" ON public.employees;
DROP POLICY IF EXISTS "Administrators can insert employees" ON public.employees;
DROP POLICY IF EXISTS "Administrators or self can update employees" ON public.employees;
DROP POLICY IF EXISTS "Security and Admins can view audit logs" ON public.audit_logs;
DROP POLICY IF EXISTS "Block direct client inserts to audit logs" ON public.audit_logs;

DROP FUNCTION IF EXISTS public.is_active_employee(uuid);
DROP FUNCTION IF EXISTS public.current_employee_role();
DROP FUNCTION IF EXISTS public.is_admin();
DROP FUNCTION IF EXISTS public.is_security_or_admin();

CREATE OR REPLACE FUNCTION tcems_private.is_active_employee()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.employees
    WHERE id = auth.uid()
      AND status = 'active'
  );
$$;

CREATE OR REPLACE FUNCTION tcems_private.current_employee_role()
RETURNS public.tcems_role
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
  SELECT role
  FROM public.employees
  WHERE id = auth.uid()
    AND status = 'active'
  LIMIT 1;
$$;

CREATE OR REPLACE FUNCTION tcems_private.is_admin()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
  SELECT tcems_private.current_employee_role() = 'Administrator';
$$;

CREATE OR REPLACE FUNCTION tcems_private.is_security_or_admin()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
  SELECT tcems_private.current_employee_role() IN ('Administrator', 'Security Officer');
$$;

CREATE OR REPLACE FUNCTION tcems_private.is_oversight_reader()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
  SELECT tcems_private.current_employee_role() IN ('Administrator', 'Managing Director', 'Security Officer');
$$;

-- Universal Equipment Request Eligibility Predicate:
-- Every active employee in an active department can request equipment regardless of role.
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

-- 7. Timestamp, Immutability, Protection & Automatic Audit Triggers (in tcems_private)
CREATE OR REPLACE FUNCTION tcems_private.set_updated_at()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = tcems_private, public
AS $$
BEGIN
  NEW.updated_at = now();
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_departments_updated_at ON public.departments;
CREATE TRIGGER trg_departments_updated_at
  BEFORE UPDATE ON public.departments
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.set_updated_at();

DROP TRIGGER IF EXISTS trg_employees_updated_at ON public.employees;
CREATE TRIGGER trg_employees_updated_at
  BEFORE UPDATE ON public.employees
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.set_updated_at();

CREATE OR REPLACE FUNCTION tcems_private.block_audit_mutation()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = tcems_private, public
AS $$
BEGIN
  RAISE EXCEPTION 'Audit logs are strictly immutable and cannot be modified or deleted.';
END;
$$;

DROP TRIGGER IF EXISTS trg_audit_logs_immutable ON public.audit_logs;
CREATE TRIGGER trg_audit_logs_immutable
  BEFORE UPDATE OR DELETE ON public.audit_logs
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.block_audit_mutation();

-- Prevent unauthorized modification of protected employee fields & protect last active Administrator.
-- SECURITY NOTE: Never check `current_user` inside a SECURITY DEFINER function (it always equals
-- the function owner). Always validate `auth.uid()`, trusted PostgREST/PostgreSQL role context,
-- and database-stored permissions in `public.employees`.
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

DROP TRIGGER IF EXISTS trg_employee_self_update_guard ON public.employees;
DROP TRIGGER IF EXISTS trg_employee_write_guard ON public.employees;
CREATE TRIGGER trg_employee_write_guard
  BEFORE INSERT OR UPDATE ON public.employees
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.enforce_employee_write_guard();

-- Automatic Audit Logging for Employee, Role, Department, and Account Status Changes
CREATE OR REPLACE FUNCTION tcems_private.audit_employee_changes()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_actor_id uuid;
  v_actor_email text;
  v_actor_role text;
  v_old_dept text;
  v_new_dept text;
BEGIN
  v_actor_id := auth.uid();

  IF v_actor_id IS NOT NULL THEN
    SELECT email, role::text
    INTO v_actor_email, v_actor_role
    FROM public.employees
    WHERE id = v_actor_id;
  END IF;

  IF v_actor_email IS NULL AND TG_OP = 'INSERT' AND NEW.created_by IS NOT NULL THEN
    v_actor_id := NEW.created_by;
    SELECT email, role::text
    INTO v_actor_email, v_actor_role
    FROM public.employees
    WHERE id = NEW.created_by;
  END IF;

  IF v_actor_email IS NULL AND TG_OP = 'UPDATE' AND NEW.deactivated_by IS NOT NULL AND NEW.status IS DISTINCT FROM OLD.status THEN
    v_actor_id := NEW.deactivated_by;
    SELECT email, role::text
    INTO v_actor_email, v_actor_role
    FROM public.employees
    WHERE id = NEW.deactivated_by;
  END IF;

  v_actor_email := COALESCE(v_actor_email, 'system@tconnect.internal');
  v_actor_role := COALESCE(v_actor_role, 'Supabase Dashboard / System');

  IF TG_OP = 'INSERT' THEN
    SELECT name INTO v_new_dept FROM public.departments WHERE id = NEW.department_id;
    INSERT INTO public.audit_logs (
      actor_id, actor_email, actor_role, target_employee_id, target_email, target_department_id,
      action, summary, new_values
    ) VALUES (
      v_actor_id,
      v_actor_email,
      v_actor_role,
      NEW.id,
      NEW.email,
      NEW.department_id,
      'EMPLOYEE_REGISTERED',
      format('Registered %s (%s) as %s in %s.', NEW.full_name, NEW.employee_code, NEW.role::text, COALESCE(v_new_dept, NEW.department_id::text)),
      jsonb_build_object(
        'employee_code', NEW.employee_code,
        'role', NEW.role::text,
        'department', COALESCE(v_new_dept, NEW.department_id::text),
        'status', NEW.status::text
      )
    );
    RETURN NEW;
  END IF;

  IF TG_OP = 'UPDATE' THEN
    IF NEW.role IS DISTINCT FROM OLD.role THEN
      INSERT INTO public.audit_logs (
        actor_id, actor_email, actor_role, target_employee_id, target_email,
        action, summary, previous_values, new_values
      ) VALUES (
        v_actor_id, v_actor_email, v_actor_role, NEW.id, NEW.email,
        'ROLE_CHANGED',
        format('Changed role for %s (%s) from %s to %s.', NEW.full_name, NEW.employee_code, OLD.role::text, NEW.role::text),
        jsonb_build_object('role', OLD.role::text),
        jsonb_build_object('role', NEW.role::text)
      );
    END IF;

    IF NEW.department_id IS DISTINCT FROM OLD.department_id THEN
      SELECT name INTO v_old_dept FROM public.departments WHERE id = OLD.department_id;
      SELECT name INTO v_new_dept FROM public.departments WHERE id = NEW.department_id;
      INSERT INTO public.audit_logs (
        actor_id, actor_email, actor_role, target_employee_id, target_email, target_department_id,
        action, summary, previous_values, new_values
      ) VALUES (
        v_actor_id, v_actor_email, v_actor_role, NEW.id, NEW.email, NEW.department_id,
        'DEPARTMENT_CHANGED',
        format('Reassigned %s (%s) from %s to %s.', NEW.full_name, NEW.employee_code, COALESCE(v_old_dept, OLD.department_id::text), COALESCE(v_new_dept, NEW.department_id::text)),
        jsonb_build_object('department', COALESCE(v_old_dept, OLD.department_id::text)),
        jsonb_build_object('department', COALESCE(v_new_dept, NEW.department_id::text))
      );
    END IF;

    IF NEW.status IS DISTINCT FROM OLD.status THEN
      INSERT INTO public.audit_logs (
        actor_id, actor_email, actor_role, target_employee_id, target_email,
        action, summary, previous_values, new_values
      ) VALUES (
        v_actor_id, v_actor_email, v_actor_role, NEW.id, NEW.email,
        CASE WHEN NEW.status = 'deactivated' THEN 'ACCOUNT_DEACTIVATED'::public.audit_action_type ELSE 'ACCOUNT_ACTIVATED'::public.audit_action_type END,
        format('%s account for %s (%s).', CASE WHEN NEW.status = 'deactivated' THEN 'Deactivated' ELSE 'Reactivated' END, NEW.full_name, NEW.employee_code),
        jsonb_build_object('status', OLD.status::text),
        jsonb_build_object('status', NEW.status::text)
      );
    END IF;

    IF NEW.full_name IS DISTINCT FROM OLD.full_name
       OR NEW.job_title IS DISTINCT FROM OLD.job_title
       OR NEW.phone IS DISTINCT FROM OLD.phone THEN
      INSERT INTO public.audit_logs (
        actor_id, actor_email, actor_role, target_employee_id, target_email,
        action, summary, previous_values, new_values
      ) VALUES (
        v_actor_id, v_actor_email, v_actor_role, NEW.id, NEW.email,
        'PROFILE_UPDATED',
        format('Updated profile details for %s (%s).', NEW.full_name, NEW.employee_code),
        jsonb_build_object('full_name', OLD.full_name, 'job_title', OLD.job_title, 'phone', COALESCE(OLD.phone, '')),
        jsonb_build_object('full_name', NEW.full_name, 'job_title', NEW.job_title, 'phone', COALESCE(NEW.phone, ''))
      );
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_audit_employee_changes ON public.employees;
CREATE TRIGGER trg_audit_employee_changes
  AFTER INSERT OR UPDATE ON public.employees
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.audit_employee_changes();

-- Prevent unauthorized department writes and block deactivation when employees are assigned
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

DROP TRIGGER IF EXISTS trg_department_write_guard ON public.departments;
CREATE TRIGGER trg_department_write_guard
  BEFORE INSERT OR UPDATE ON public.departments
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.enforce_department_write_guard();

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

DROP TRIGGER IF EXISTS trg_audit_department_changes ON public.departments;
CREATE TRIGGER trg_audit_department_changes
  AFTER INSERT OR UPDATE ON public.departments
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.audit_department_changes();

-- 8. Least-Privilege Employee Directory View
--    Exposes only non-sensitive colleague fields to active authenticated employees.
--    Sensitive fields (email, phone, created_by, deactivated_at, deactivated_by, last_sign_in_at)
--    remain restricted to self-access or privileged oversight roles on public.employees.
CREATE OR REPLACE VIEW public.employee_directory AS
SELECT
  e.id,
  e.employee_code,
  e.full_name,
  e.job_title,
  e.role,
  e.department_id,
  e.status
FROM public.employees e
WHERE e.status = 'active'
  AND tcems_private.is_active_employee();

-- 9. Secure First-Administrator Bootstrap Helper (Supabase SQL Editor / service_role only)
--    Locks permanently once an Administrator exists. Cannot be invoked by anon or authenticated.
CREATE OR REPLACE FUNCTION tcems_private.bootstrap_first_administrator(
  target_user_id uuid,
  p_employee_code text,
  p_full_name text,
  p_job_title text DEFAULT 'Systems Administrator',
  p_department_code text DEFAULT 'IT-SYS'
)
RETURNS public.employees
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = tcems_private, auth, public
AS $$
DECLARE
  v_email text;
  v_dept_id uuid;
  v_created public.employees;
BEGIN
  IF NULLIF(auth.role(), '') IN ('anon', 'authenticated') OR auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'Bootstrap forbidden: cannot be executed from an end-user session.';
  END IF;

  IF EXISTS (SELECT 1 FROM public.employees WHERE role = 'Administrator') THEN
    RAISE EXCEPTION 'Bootstrap locked: an Administrator already exists. Register subsequent accounts inside TCEMS.';
  END IF;

  SELECT email INTO v_email FROM auth.users WHERE id = target_user_id;
  IF v_email IS NULL THEN
    RAISE EXCEPTION 'Auth user % not found in auth.users. Create the user in Authentication -> Users first.', target_user_id;
  END IF;

  SELECT id INTO v_dept_id FROM public.departments WHERE code = upper(trim(p_department_code));
  IF v_dept_id IS NULL THEN
    RAISE EXCEPTION 'Department code % not found.', p_department_code;
  END IF;

  INSERT INTO public.employees (
    id, employee_code, email, full_name, job_title, role, department_id, status
  ) VALUES (
    target_user_id,
    upper(trim(p_employee_code)),
    lower(trim(v_email)),
    trim(p_full_name),
    trim(p_job_title),
    'Administrator',
    v_dept_id,
    'active'
  )
  RETURNING * INTO v_created;

  RETURN v_created;
END;
$$;

-- 10. Row Level Security Policies
ALTER TABLE public.departments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.employees ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.audit_logs ENABLE ROW LEVEL SECURITY;

-- Departments Policies
CREATE POLICY "Active employees can read departments"
  ON public.departments
  FOR SELECT
  TO authenticated
  USING (tcems_private.is_active_employee());

CREATE POLICY "Administrators can insert departments"
  ON public.departments
  FOR INSERT
  TO authenticated
  WITH CHECK (tcems_private.is_admin() AND can_request_equipment = true);

CREATE POLICY "Administrators can update departments"
  ON public.departments
  FOR UPDATE
  TO authenticated
  USING (tcems_private.is_admin())
  WITH CHECK (tcems_private.is_admin() AND can_request_equipment = true);

-- Employees Policies (Strict Least-Privilege: own active row or privileged oversight roles)
CREATE POLICY "Active employees can read own profile"
  ON public.employees
  FOR SELECT
  TO authenticated
  USING (id = auth.uid() AND status = 'active');

CREATE POLICY "Privileged roles can read all employees"
  ON public.employees
  FOR SELECT
  TO authenticated
  USING (tcems_private.is_oversight_reader());

CREATE POLICY "Administrators can insert employees"
  ON public.employees
  FOR INSERT
  TO authenticated
  WITH CHECK (tcems_private.is_admin());

CREATE POLICY "Administrators or self can update employees"
  ON public.employees
  FOR UPDATE
  TO authenticated
  USING (tcems_private.is_admin() OR (id = auth.uid() AND status = 'active'))
  WITH CHECK (tcems_private.is_admin() OR (id = auth.uid() AND status = 'active'));

-- Audit Logs Policies (Read-only for Administrator & Security Officer; writes via triggers/service_role only)
CREATE POLICY "Security and Admins can view audit logs"
  ON public.audit_logs
  FOR SELECT
  TO authenticated
  USING (tcems_private.is_security_or_admin());

CREATE POLICY "Block direct client inserts to audit logs"
  ON public.audit_logs
  FOR INSERT
  TO authenticated
  WITH CHECK (false);

-- 11. Explicit Database Grants & Execution Restrictions
REVOKE ALL ON ALL TABLES IN SCHEMA public FROM PUBLIC, anon;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA public FROM PUBLIC, anon;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA public FROM PUBLIC, anon;

GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;
GRANT USAGE ON SCHEMA tcems_private TO authenticated, service_role;

-- Public tables: least-privilege authenticated grants (all rows still filtered by RLS)
GRANT SELECT, INSERT, UPDATE ON public.departments TO authenticated;
GRANT SELECT, INSERT, UPDATE ON public.employees TO authenticated;
GRANT SELECT ON public.employee_directory TO authenticated;
GRANT SELECT ON public.audit_logs TO authenticated;

-- Service role full backend operational grants
GRANT ALL ON ALL TABLES IN SCHEMA public TO service_role;
GRANT ALL ON ALL SEQUENCES IN SCHEMA public TO service_role;

-- Restrict function execution in tcems_private
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA tcems_private FROM PUBLIC, anon, authenticated;

-- Only zero-arg RLS policy predicates are executable by authenticated
GRANT EXECUTE ON FUNCTION tcems_private.is_active_employee() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION tcems_private.current_employee_role() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION tcems_private.is_admin() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION tcems_private.is_security_or_admin() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION tcems_private.is_oversight_reader() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION tcems_private.can_request_equipment() TO authenticated, service_role;

-- Bootstrap helper & triggers strictly barred from authenticated/anon
GRANT EXECUTE ON FUNCTION tcems_private.bootstrap_first_administrator(uuid, text, text, text, text) TO service_role;

-- 12. Seed Fictional Corporate Departments (All permitted to request equipment)
INSERT INTO public.departments (code, name, description, cost_center, can_request_equipment, is_active)
VALUES
  ('NET-OPS', 'Network Operations', 'Core backbone switching, fiber routing, and NOC infrastructure.', 'CC-1010', true, true),
  ('FLD-ENG', 'Field Engineering', 'On-site hardware commissioning, diagnostics, and telemetry maintenance.', 'CC-1020', true, true),
  ('WH-LOG', 'Warehouse & Logistics', 'Central equipment staging, serial tracking, and stock custody.', 'CC-1030', true, true),
  ('FIN-PRC', 'Finance & Procurement', 'Capital expenditure approvals, vendor invoicing, and asset depreciation.', 'CC-1040', true, true),
  ('SEC-OPS', 'Corporate Security', 'Physical gate control, asset compliance, and access governance.', 'CC-1050', true, true),
  ('EXEC-HQ', 'Executive Management', 'Strategic governance, capital sign-off, and cross-unit oversight.', 'CC-1000', true, true),
  ('IT-SYS', 'Information Systems', 'Enterprise identity, workplace devices, and internal service desk.', 'CC-1060', true, true)
ON CONFLICT (code) DO NOTHING;
