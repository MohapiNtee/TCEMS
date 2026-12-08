-- ============================================================================
-- T-Connect Equipment Management System (TCEMS)
-- Incremental Migration 004: Phase 2B Equipment Requests, Sequential Approvals,
-- Digital Gate Passes, Security Exit Verification & Persistent Notifications
-- ============================================================================
-- Preserves all existing Phase 1 & Phase 2A tables, employees, departments,
-- inventory records, quantity buckets, authentication, and audit logs.
-- Supabase SQL Editor safe: all ALTER TYPE ... ADD VALUE IF NOT EXISTS
-- statements execute at top level outside any transaction / DO block and
-- commit before any subsequent migration/test execution uses those values.
-- ============================================================================

-- 1. Safely extend existing enums outside any transaction / DO block
ALTER TYPE public.audit_action_type ADD VALUE IF NOT EXISTS 'EQUIPMENT_REQUEST_CREATED';
ALTER TYPE public.audit_action_type ADD VALUE IF NOT EXISTS 'EQUIPMENT_REQUEST_UPDATED';
ALTER TYPE public.audit_action_type ADD VALUE IF NOT EXISTS 'EQUIPMENT_REQUEST_SUBMITTED';
ALTER TYPE public.audit_action_type ADD VALUE IF NOT EXISTS 'EQUIPMENT_REQUEST_STOCK_VERIFIED';
ALTER TYPE public.audit_action_type ADD VALUE IF NOT EXISTS 'EQUIPMENT_REQUEST_FINANCE_APPROVED';
ALTER TYPE public.audit_action_type ADD VALUE IF NOT EXISTS 'EQUIPMENT_REQUEST_MD_APPROVED';
ALTER TYPE public.audit_action_type ADD VALUE IF NOT EXISTS 'EQUIPMENT_REQUEST_REJECTED';
ALTER TYPE public.audit_action_type ADD VALUE IF NOT EXISTS 'EQUIPMENT_REQUEST_CANCELLED';
ALTER TYPE public.audit_action_type ADD VALUE IF NOT EXISTS 'EQUIPMENT_REQUEST_REOPENED';
ALTER TYPE public.audit_action_type ADD VALUE IF NOT EXISTS 'GATE_PASS_GENERATED';
ALTER TYPE public.audit_action_type ADD VALUE IF NOT EXISTS 'GATE_PASS_VOIDED';
ALTER TYPE public.audit_action_type ADD VALUE IF NOT EXISTS 'GATE_PASS_EXIT_VERIFIED';

ALTER TYPE public.stock_movement_type ADD VALUE IF NOT EXISTS 'REQUEST_RESERVED';
ALTER TYPE public.stock_movement_type ADD VALUE IF NOT EXISTS 'REQUEST_RESERVATION_RELEASED';
ALTER TYPE public.stock_movement_type ADD VALUE IF NOT EXISTS 'REQUEST_RELEASED';

-- 2. Phase 2B Domain Enums
DO $$ BEGIN
  CREATE TYPE public.request_commercial_status AS ENUM ('Trial', 'Rental', 'Contract', 'N/A');
EXCEPTION
  WHEN duplicate_object THEN NULL;
END $$;

DO $$ BEGIN
  CREATE TYPE public.request_purpose AS ENUM (
    'New installation',
    'Trial/Demo',
    'Replacement/Swap',
    'Repair/RMA',
    'Relocation',
    'Other'
  );
EXCEPTION
  WHEN duplicate_object THEN NULL;
END $$;

DO $$ BEGIN
  CREATE TYPE public.equipment_request_status AS ENUM (
    'Draft',
    'Pending Stock Verification',
    'Pending Finance Approval',
    'Pending MD Approval',
    'Awaiting Security Verification',
    'Released',
    'Rejected',
    'Cancelled'
  );
EXCEPTION
  WHEN duplicate_object THEN NULL;
END $$;

DO $$ BEGIN
  CREATE TYPE public.gate_pass_status AS ENUM ('Active', 'Used', 'Voided');
EXCEPTION
  WHEN duplicate_object THEN NULL;
END $$;

DO $$ BEGIN
  CREATE TYPE public.notification_type AS ENUM (
    'REQUEST_SUBMITTED',
    'STOCK_VERIFIED',
    'FINANCE_APPROVED',
    'MD_APPROVED_GATE_PASS',
    'REQUEST_REJECTED',
    'REQUEST_CANCELLED',
    'EQUIPMENT_RELEASED',
    'ALTERNATE_APPROVER_REQUIRED'
  );
EXCEPTION
  WHEN duplicate_object THEN NULL;
END $$;

-- Top-level enum extension when upgrading an existing Phase 2B database
ALTER TYPE public.notification_type ADD VALUE IF NOT EXISTS 'ALTERNATE_APPROVER_REQUIRED';

-- 3. Private Role Predicates, Claim Validation & Unforgeable Workflow Context
--    (Never uses current_user inside SECURITY DEFINER functions)
CREATE OR REPLACE FUNCTION tcems_private.is_finance_manager()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
  SELECT tcems_private.current_employee_role() = 'Finance Manager';
$$;

CREATE OR REPLACE FUNCTION tcems_private.is_managing_director()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
  SELECT tcems_private.current_employee_role() = 'Managing Director';
$$;

CREATE OR REPLACE FUNCTION tcems_private.is_security_officer()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
  SELECT tcems_private.current_employee_role() = 'Security Officer';
$$;

CREATE OR REPLACE FUNCTION tcems_private.is_request_workflow_reader()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
  SELECT tcems_private.current_employee_role() IN (
    'Administrator',
    'Stock Controller',
    'Finance Manager',
    'Managing Director',
    'Security Officer'
  );
$$;

CREATE OR REPLACE FUNCTION tcems_private.assert_authenticated_employee_context()
RETURNS public.employees
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_caller_uid uuid;
  v_jwt_role text;
  v_active_role text;
  v_emp public.employees;
BEGIN
  v_caller_uid := auth.uid();
  v_jwt_role := auth.role();
  v_active_role := NULLIF(current_setting('role', true), 'none');

  IF v_active_role IS DISTINCT FROM 'authenticated'
     OR v_jwt_role IS DISTINCT FROM 'authenticated'
     OR v_caller_uid IS NULL THEN
    RAISE EXCEPTION 'Authentication required: workflow actions must be executed by an authenticated employee session.';
  END IF;

  SELECT * INTO v_emp
  FROM public.employees
  WHERE id = v_caller_uid;

  IF v_emp IS NULL OR v_emp.status <> 'active' THEN
    RAISE EXCEPTION 'Access denied: active T-Connect employee profile required.';
  END IF;

  RETURN v_emp;
END;
$$;

CREATE OR REPLACE FUNCTION tcems_private.mask_collector_id(p_raw text)
RETURNS text
LANGUAGE plpgsql
IMMUTABLE
SET search_path = tcems_private, public
AS $$
DECLARE
  v_clean text := upper(trim(COALESCE(p_raw, '')));
  v_len integer;
BEGIN
  v_len := length(v_clean);
  IF v_len = 0 THEN
    RETURN '';
  END IF;
  IF v_len <= 2 THEN
    RETURN repeat('*', v_len);
  END IF;
  IF v_len <= 4 THEN
    RETURN repeat('*', v_len - 1) || right(v_clean, 1);
  END IF;
  RETURN repeat('*', v_len - 4) || right(v_clean, 4);
END;
$$;

CREATE OR REPLACE FUNCTION tcems_private.generate_opaque_gate_pass_token()
RETURNS text
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = tcems_private, public, extensions
AS $$
BEGIN
  RETURN 'TCGP-' || encode(extensions.gen_random_bytes(16), 'hex');
EXCEPTION
  WHEN undefined_function THEN
    RETURN 'TCGP-' || encode(public.gen_random_bytes(16), 'hex');
END;
$$;

CREATE TABLE IF NOT EXISTS tcems_private.workflow_tx_context (
  pid integer PRIMARY KEY,
  xid bigint NOT NULL,
  rpc_name text NOT NULL,
  entered_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE tcems_private.workflow_tx_context ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Deny direct access to workflow_tx_context" ON tcems_private.workflow_tx_context;
CREATE POLICY "Deny direct access to workflow_tx_context"
  ON tcems_private.workflow_tx_context
  FOR ALL
  TO anon, authenticated
  USING (false)
  WITH CHECK (false);

CREATE OR REPLACE FUNCTION tcems_private.enter_workflow_rpc(p_rpc_name text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
BEGIN
  INSERT INTO tcems_private.workflow_tx_context (pid, xid, rpc_name, entered_at)
  VALUES (pg_backend_pid(), txid_current(), p_rpc_name, now())
  ON CONFLICT (pid) DO UPDATE
    SET xid = EXCLUDED.xid,
        rpc_name = EXCLUDED.rpc_name,
        entered_at = EXCLUDED.entered_at;
END;
$$;

CREATE OR REPLACE FUNCTION tcems_private.exit_workflow_rpc()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
BEGIN
  DELETE FROM tcems_private.workflow_tx_context WHERE pid = pg_backend_pid();
END;
$$;

-- 4. Reference & Gate Pass Sequences
CREATE SEQUENCE IF NOT EXISTS tcems_private.equipment_request_ref_seq START WITH 1 INCREMENT BY 1;
CREATE SEQUENCE IF NOT EXISTS tcems_private.gate_pass_number_seq START WITH 1 INCREMENT BY 1;

-- 5. Core Phase 2B Tables
CREATE TABLE IF NOT EXISTS public.equipment_requests (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  request_ref text NOT NULL UNIQUE,
  status public.equipment_request_status NOT NULL DEFAULT 'Draft',
  requester_id uuid NOT NULL REFERENCES public.employees(id) ON DELETE RESTRICT,
  requester_employee_code text NOT NULL,
  requester_name text NOT NULL,
  requester_email text NOT NULL,
  requester_phone text NOT NULL DEFAULT '',
  requester_role text NOT NULL,
  department_id uuid NOT NULL REFERENCES public.departments(id) ON DELETE RESTRICT,
  department_code text NOT NULL,
  department_name text NOT NULL,
  client_or_recipient text NOT NULL,
  delivery_site text NOT NULL,
  account_or_contract_ref text NOT NULL DEFAULT '',
  commercial_status public.request_commercial_status NOT NULL DEFAULT 'N/A',
  purpose public.request_purpose NOT NULL,
  expected_return_date date,
  additional_notes text NOT NULL DEFAULT '',
  approval_revision integer NOT NULL DEFAULT 1 CHECK (approval_revision >= 1),
  submitted_at timestamptz,
  stock_verified_by uuid REFERENCES public.employees(id) ON DELETE SET NULL,
  stock_verified_by_code text,
  stock_verified_by_name text,
  stock_verified_by_designation text,
  stock_verified_at timestamptz,
  stock_verification_notes text NOT NULL DEFAULT '',
  finance_approved_by uuid REFERENCES public.employees(id) ON DELETE SET NULL,
  finance_approved_by_code text,
  finance_approved_by_name text,
  finance_approved_by_designation text,
  finance_approved_at timestamptz,
  finance_approval_notes text NOT NULL DEFAULT '',
  md_approved_by uuid REFERENCES public.employees(id) ON DELETE SET NULL,
  md_approved_by_code text,
  md_approved_by_name text,
  md_approved_by_designation text,
  md_approved_at timestamptz,
  md_approval_notes text NOT NULL DEFAULT '',
  security_verified_by uuid REFERENCES public.employees(id) ON DELETE SET NULL,
  security_verified_by_code text,
  security_verified_by_name text,
  security_verified_by_designation text,
  released_at timestamptz,
  rejected_by uuid REFERENCES public.employees(id) ON DELETE SET NULL,
  rejected_by_name text,
  rejected_by_designation text,
  rejected_at timestamptz,
  rejection_reason text,
  cancelled_by uuid REFERENCES public.employees(id) ON DELETE SET NULL,
  cancelled_by_name text,
  cancelled_at timestamptz,
  cancellation_reason text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT chk_expected_return_required CHECK (
    purpose NOT IN ('Trial/Demo', 'Repair/RMA', 'Other')
    OR expected_return_date IS NOT NULL
  ),
  CONSTRAINT chk_no_self_stock_verify CHECK (stock_verified_by IS NULL OR stock_verified_by <> requester_id),
  CONSTRAINT chk_no_self_finance_approve CHECK (finance_approved_by IS NULL OR finance_approved_by <> requester_id),
  CONSTRAINT chk_no_self_md_approve CHECK (md_approved_by IS NULL OR md_approved_by <> requester_id),
  CONSTRAINT chk_no_self_security_verify CHECK (security_verified_by IS NULL OR security_verified_by <> requester_id),
  CONSTRAINT chk_sequential_approvals CHECK (
    (md_approved_by IS NULL OR (finance_approved_by IS NOT NULL AND stock_verified_by IS NOT NULL))
    AND (finance_approved_by IS NULL OR stock_verified_by IS NOT NULL)
  ),
  CONSTRAINT chk_rejection_reason_required CHECK (
    status <> 'Rejected' OR length(trim(COALESCE(rejection_reason, ''))) >= 3
  )
);

CREATE INDEX IF NOT EXISTS idx_equipment_requests_requester ON public.equipment_requests(requester_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_equipment_requests_status ON public.equipment_requests(status, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_equipment_requests_department ON public.equipment_requests(department_id);

CREATE TABLE IF NOT EXISTS public.equipment_request_lines (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  request_id uuid NOT NULL REFERENCES public.equipment_requests(id) ON DELETE RESTRICT,
  approval_revision integer NOT NULL DEFAULT 1 CHECK (approval_revision >= 1),
  equipment_type_id uuid NOT NULL REFERENCES public.equipment_types(id) ON DELETE RESTRICT,
  sku_code text NOT NULL,
  equipment_name text NOT NULL,
  manufacturer text NOT NULL,
  model text NOT NULL,
  tracking_mode public.equipment_tracking_mode NOT NULL,
  requested_quantity integer NOT NULL CHECK (requested_quantity >= 1),
  allocated_quantity integer NOT NULL DEFAULT 0 CHECK (allocated_quantity >= 0),
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT uq_request_line_revision_type UNIQUE (request_id, approval_revision, equipment_type_id)
);

-- Idempotent upgrade adjustments if upgrading from an earlier 004 revision
ALTER TABLE public.equipment_request_lines
  ADD COLUMN IF NOT EXISTS approval_revision integer NOT NULL DEFAULT 1 CHECK (approval_revision >= 1);

ALTER TABLE public.equipment_request_lines
  DROP CONSTRAINT IF EXISTS equipment_request_lines_request_id_fkey;
ALTER TABLE public.equipment_request_lines
  ADD CONSTRAINT equipment_request_lines_request_id_fkey
  FOREIGN KEY (request_id) REFERENCES public.equipment_requests(id) ON DELETE RESTRICT;

ALTER TABLE public.equipment_request_lines
  DROP CONSTRAINT IF EXISTS uq_request_line_type;
ALTER TABLE public.equipment_request_lines
  DROP CONSTRAINT IF EXISTS uq_request_line_revision_type;
ALTER TABLE public.equipment_request_lines
  ADD CONSTRAINT uq_request_line_revision_type UNIQUE (request_id, approval_revision, equipment_type_id);

CREATE INDEX IF NOT EXISTS idx_equipment_request_lines_request ON public.equipment_request_lines(request_id, approval_revision);

CREATE TABLE IF NOT EXISTS public.equipment_request_allocations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  request_id uuid NOT NULL REFERENCES public.equipment_requests(id) ON DELETE RESTRICT,
  request_line_id uuid NOT NULL REFERENCES public.equipment_request_lines(id) ON DELETE RESTRICT,
  approval_revision integer NOT NULL DEFAULT 1 CHECK (approval_revision >= 1),
  equipment_item_id uuid NOT NULL REFERENCES public.equipment_items(id) ON DELETE RESTRICT,
  asset_id text NOT NULL,
  equipment_name text NOT NULL,
  tracking_mode public.equipment_tracking_mode NOT NULL,
  allocated_quantity integer NOT NULL CHECK (allocated_quantity >= 1),
  kit_serial_number text,
  ut_id text,
  router_serial_number text,
  verified_condition public.equipment_condition NOT NULL,
  warehouse_location text NOT NULL,
  stock_record_verified boolean NOT NULL DEFAULT false,
  allocation_status text NOT NULL DEFAULT 'Reserved' CHECK (allocation_status IN ('Reserved', 'Released', 'Released Back')),
  allocated_by uuid REFERENCES public.employees(id) ON DELETE SET NULL,
  allocated_at timestamptz NOT NULL DEFAULT now(),
  released_at timestamptz,
  CONSTRAINT uq_allocation_line_item UNIQUE (request_line_id, equipment_item_id)
);

ALTER TABLE public.equipment_request_allocations
  ADD COLUMN IF NOT EXISTS approval_revision integer NOT NULL DEFAULT 1 CHECK (approval_revision >= 1);

ALTER TABLE public.equipment_request_allocations
  ALTER COLUMN stock_record_verified SET DEFAULT false;

ALTER TABLE public.equipment_request_allocations
  DROP CONSTRAINT IF EXISTS equipment_request_allocations_request_id_fkey;
ALTER TABLE public.equipment_request_allocations
  ADD CONSTRAINT equipment_request_allocations_request_id_fkey
  FOREIGN KEY (request_id) REFERENCES public.equipment_requests(id) ON DELETE RESTRICT;

ALTER TABLE public.equipment_request_allocations
  DROP CONSTRAINT IF EXISTS equipment_request_allocations_request_line_id_fkey;
ALTER TABLE public.equipment_request_allocations
  ADD CONSTRAINT equipment_request_allocations_request_line_id_fkey
  FOREIGN KEY (request_line_id) REFERENCES public.equipment_request_lines(id) ON DELETE RESTRICT;

CREATE UNIQUE INDEX IF NOT EXISTS uq_active_serialized_allocation
  ON public.equipment_request_allocations (equipment_item_id)
  WHERE tracking_mode = 'serialized' AND allocation_status IN ('Reserved', 'Released');

CREATE INDEX IF NOT EXISTS idx_equipment_request_allocations_req ON public.equipment_request_allocations(request_id, approval_revision);
CREATE INDEX IF NOT EXISTS idx_equipment_request_allocations_item ON public.equipment_request_allocations(equipment_item_id);

CREATE TABLE IF NOT EXISTS public.request_approval_history (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  request_id uuid NOT NULL REFERENCES public.equipment_requests(id) ON DELETE RESTRICT,
  approval_revision integer NOT NULL DEFAULT 1 CHECK (approval_revision >= 1),
  action text NOT NULL,
  from_status public.equipment_request_status,
  to_status public.equipment_request_status NOT NULL,
  actor_id uuid REFERENCES public.employees(id) ON DELETE SET NULL,
  actor_employee_code text NOT NULL,
  actor_name text NOT NULL,
  actor_designation text NOT NULL,
  actor_role text NOT NULL,
  notes text NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.request_approval_history
  ADD COLUMN IF NOT EXISTS approval_revision integer NOT NULL DEFAULT 1 CHECK (approval_revision >= 1);

ALTER TABLE public.request_approval_history
  DROP CONSTRAINT IF EXISTS request_approval_history_request_id_fkey;
ALTER TABLE public.request_approval_history
  ADD CONSTRAINT request_approval_history_request_id_fkey
  FOREIGN KEY (request_id) REFERENCES public.equipment_requests(id) ON DELETE RESTRICT;

CREATE INDEX IF NOT EXISTS idx_request_approval_history_req ON public.request_approval_history(request_id, approval_revision, created_at ASC);

CREATE TABLE IF NOT EXISTS public.digital_gate_passes (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  gate_pass_number text NOT NULL UNIQUE,
  request_id uuid NOT NULL REFERENCES public.equipment_requests(id) ON DELETE RESTRICT,
  request_ref text NOT NULL,
  approval_revision integer NOT NULL CHECK (approval_revision >= 1),
  status public.gate_pass_status NOT NULL DEFAULT 'Active',
  qr_verification_token text NOT NULL UNIQUE,
  requester_id uuid NOT NULL REFERENCES public.employees(id) ON DELETE RESTRICT,
  requester_name text NOT NULL,
  requester_employee_code text NOT NULL,
  department_name text NOT NULL,
  department_code text NOT NULL,
  client_or_recipient text NOT NULL,
  delivery_site text NOT NULL,
  account_or_contract_ref text NOT NULL DEFAULT '',
  commercial_status public.request_commercial_status NOT NULL,
  purpose public.request_purpose NOT NULL,
  expected_return_date date,
  stock_verified_by_name text NOT NULL,
  stock_verified_by_designation text NOT NULL,
  stock_verified_at timestamptz NOT NULL,
  finance_approved_by_name text NOT NULL,
  finance_approved_by_designation text NOT NULL,
  finance_approved_at timestamptz NOT NULL,
  md_approved_by_name text NOT NULL,
  md_approved_by_designation text NOT NULL,
  md_approved_at timestamptz NOT NULL,
  issued_at timestamptz NOT NULL DEFAULT now(),
  used_at timestamptz,
  used_by uuid REFERENCES public.employees(id) ON DELETE SET NULL,
  voided_at timestamptz,
  void_reason text
);

ALTER TABLE public.digital_gate_passes
  DROP CONSTRAINT IF EXISTS digital_gate_passes_request_id_fkey;
ALTER TABLE public.digital_gate_passes
  ADD CONSTRAINT digital_gate_passes_request_id_fkey
  FOREIGN KEY (request_id) REFERENCES public.equipment_requests(id) ON DELETE RESTRICT;

CREATE UNIQUE INDEX IF NOT EXISTS uq_one_live_gate_pass_per_request
  ON public.digital_gate_passes (request_id)
  WHERE status IN ('Active', 'Used');

CREATE INDEX IF NOT EXISTS idx_digital_gate_passes_status ON public.digital_gate_passes(status, issued_at DESC);

CREATE TABLE IF NOT EXISTS public.gate_pass_verifications (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  gate_pass_id uuid NOT NULL UNIQUE REFERENCES public.digital_gate_passes(id) ON DELETE RESTRICT,
  request_id uuid NOT NULL UNIQUE REFERENCES public.equipment_requests(id) ON DELETE RESTRICT,
  collector_name text NOT NULL,
  collector_id_number text NOT NULL,
  vehicle_registration text NOT NULL,
  verified_total_units integer NOT NULL CHECK (verified_total_units >= 1),
  physical_count_verified boolean NOT NULL CHECK (physical_count_verified = true),
  serial_verification_completed boolean NOT NULL CHECK (serial_verification_completed = true),
  collector_confirmed boolean NOT NULL CHECK (collector_confirmed = true),
  security_confirmed boolean NOT NULL CHECK (security_confirmed = true),
  verified_allocations jsonb NOT NULL DEFAULT '[]'::jsonb,
  verification_notes text NOT NULL DEFAULT '',
  security_officer_id uuid NOT NULL REFERENCES public.employees(id) ON DELETE RESTRICT,
  security_officer_code text NOT NULL,
  security_officer_name text NOT NULL,
  security_officer_designation text NOT NULL,
  exited_at timestamptz NOT NULL DEFAULT now()
);

-- Restricted table storing full collector national / employee identification exclusively for Security Officers and Administrators
CREATE TABLE IF NOT EXISTS public.security_collector_id_records (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  verification_id uuid NOT NULL UNIQUE REFERENCES public.gate_pass_verifications(id) ON DELETE RESTRICT,
  gate_pass_id uuid NOT NULL UNIQUE REFERENCES public.digital_gate_passes(id) ON DELETE RESTRICT,
  request_id uuid NOT NULL UNIQUE REFERENCES public.equipment_requests(id) ON DELETE RESTRICT,
  collector_id_number text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.notifications (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  recipient_id uuid NOT NULL REFERENCES public.employees(id) ON DELETE CASCADE,
  type public.notification_type NOT NULL,
  title text NOT NULL,
  message text NOT NULL,
  request_id uuid REFERENCES public.equipment_requests(id) ON DELETE CASCADE,
  gate_pass_id uuid REFERENCES public.digital_gate_passes(id) ON DELETE CASCADE,
  is_read boolean NOT NULL DEFAULT false,
  read_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_notifications_recipient ON public.notifications(recipient_id, is_read, created_at DESC);

-- 6. Timestamp, Immutability & Direct-Write Block Triggers
DROP TRIGGER IF EXISTS trg_equipment_requests_updated_at ON public.equipment_requests;
CREATE TRIGGER trg_equipment_requests_updated_at
  BEFORE UPDATE ON public.equipment_requests
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.set_updated_at();

CREATE OR REPLACE FUNCTION tcems_private.enforce_workflow_tx_context()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_rpc_name text;
BEGIN
  SELECT rpc_name INTO v_rpc_name
  FROM tcems_private.workflow_tx_context
  WHERE pid = pg_backend_pid() AND xid = txid_current();

  IF v_rpc_name IS NULL THEN
    RAISE EXCEPTION 'Direct mutations to workflow table % are prohibited. Use authorized transactional RPCs.', TG_TABLE_NAME;
  END IF;

  IF TG_OP = 'DELETE' THEN
    RETURN OLD;
  END IF;
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION tcems_private.block_workflow_history_mutation()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = tcems_private, public
AS $$
BEGIN
  RAISE EXCEPTION 'Workflow approval history, exit verification records, and security collector identification records are strictly immutable.';
END;
$$;

CREATE OR REPLACE FUNCTION tcems_private.enforce_notification_write_guard()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_rpc_name text;
BEGIN
  SELECT rpc_name INTO v_rpc_name
  FROM tcems_private.workflow_tx_context
  WHERE pid = pg_backend_pid() AND xid = txid_current();

  IF v_rpc_name IS NOT NULL THEN
    RETURN NEW;
  END IF;

  -- Active recipients may only mark their own notifications as read
  IF TG_OP = 'UPDATE'
     AND auth.uid() IS NOT NULL
     AND tcems_private.is_active_employee()
     AND OLD.recipient_id = auth.uid()
     AND NEW.id IS NOT DISTINCT FROM OLD.id
     AND NEW.recipient_id IS NOT DISTINCT FROM OLD.recipient_id
     AND NEW.type IS NOT DISTINCT FROM OLD.type
     AND NEW.title IS NOT DISTINCT FROM OLD.title
     AND NEW.message IS NOT DISTINCT FROM OLD.message
     AND NEW.request_id IS NOT DISTINCT FROM OLD.request_id
     AND NEW.gate_pass_id IS NOT DISTINCT FROM OLD.gate_pass_id
     AND NEW.created_at IS NOT DISTINCT FROM OLD.created_at THEN
    IF NEW.is_read = true AND OLD.is_read = false THEN
      NEW.read_at := COALESCE(NEW.read_at, now());
    ELSIF NEW.is_read = false THEN
      NEW.read_at := NULL;
    END IF;
    RETURN NEW;
  END IF;

  RAISE EXCEPTION 'Direct notification mutations are prohibited.';
END;
$$;

DROP TRIGGER IF EXISTS trg_equipment_requests_tx_guard ON public.equipment_requests;
CREATE TRIGGER trg_equipment_requests_tx_guard
  BEFORE INSERT OR UPDATE OR DELETE ON public.equipment_requests
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.enforce_workflow_tx_context();

DROP TRIGGER IF EXISTS trg_equipment_request_lines_tx_guard ON public.equipment_request_lines;
CREATE TRIGGER trg_equipment_request_lines_tx_guard
  BEFORE INSERT OR UPDATE OR DELETE ON public.equipment_request_lines
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.enforce_workflow_tx_context();

DROP TRIGGER IF EXISTS trg_equipment_request_allocations_tx_guard ON public.equipment_request_allocations;
CREATE TRIGGER trg_equipment_request_allocations_tx_guard
  BEFORE INSERT OR UPDATE OR DELETE ON public.equipment_request_allocations
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.enforce_workflow_tx_context();

DROP TRIGGER IF EXISTS trg_digital_gate_passes_tx_guard ON public.digital_gate_passes;
CREATE TRIGGER trg_digital_gate_passes_tx_guard
  BEFORE INSERT OR UPDATE OR DELETE ON public.digital_gate_passes
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.enforce_workflow_tx_context();

DROP TRIGGER IF EXISTS trg_request_approval_history_tx_guard ON public.request_approval_history;
CREATE TRIGGER trg_request_approval_history_tx_guard
  BEFORE INSERT ON public.request_approval_history
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.enforce_workflow_tx_context();

DROP TRIGGER IF EXISTS trg_request_approval_history_immutable ON public.request_approval_history;
CREATE TRIGGER trg_request_approval_history_immutable
  BEFORE UPDATE OR DELETE ON public.request_approval_history
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.block_workflow_history_mutation();

DROP TRIGGER IF EXISTS trg_gate_pass_verifications_tx_guard ON public.gate_pass_verifications;
CREATE TRIGGER trg_gate_pass_verifications_tx_guard
  BEFORE INSERT ON public.gate_pass_verifications
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.enforce_workflow_tx_context();

DROP TRIGGER IF EXISTS trg_gate_pass_verifications_immutable ON public.gate_pass_verifications;
CREATE TRIGGER trg_gate_pass_verifications_immutable
  BEFORE UPDATE OR DELETE ON public.gate_pass_verifications
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.block_workflow_history_mutation();

DROP TRIGGER IF EXISTS trg_security_collector_id_records_tx_guard ON public.security_collector_id_records;
CREATE TRIGGER trg_security_collector_id_records_tx_guard
  BEFORE INSERT ON public.security_collector_id_records
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.enforce_workflow_tx_context();

DROP TRIGGER IF EXISTS trg_security_collector_id_records_immutable ON public.security_collector_id_records;
CREATE TRIGGER trg_security_collector_id_records_immutable
  BEFORE UPDATE OR DELETE ON public.security_collector_id_records
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.block_workflow_history_mutation();

DROP TRIGGER IF EXISTS trg_notifications_write_guard ON public.notifications;
CREATE TRIGGER trg_notifications_write_guard
  BEFORE INSERT OR UPDATE OR DELETE ON public.notifications
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.enforce_notification_write_guard();

-- 7. Internal Private Helpers for Notifications, Sole-Approver Detection,
--    Serialized Stock Transitions, and Automatic Reservation Release
CREATE OR REPLACE FUNCTION tcems_private.notify_role_recipients(
  p_roles public.tcems_role[],
  p_exclude_user_id uuid,
  p_type public.notification_type,
  p_title text,
  p_message text,
  p_request_id uuid DEFAULT NULL,
  p_gate_pass_id uuid DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
BEGIN
  INSERT INTO public.notifications (
    recipient_id, type, title, message, request_id, gate_pass_id
  )
  SELECT
    e.id, p_type, p_title, p_message, p_request_id, p_gate_pass_id
  FROM public.employees e
  WHERE e.status = 'active'
    AND e.role = ANY(p_roles)
    AND (p_exclude_user_id IS NULL OR e.id <> p_exclude_user_id);
END;
$$;

CREATE OR REPLACE FUNCTION tcems_private.notify_single_recipient(
  p_recipient_id uuid,
  p_type public.notification_type,
  p_title text,
  p_message text,
  p_request_id uuid DEFAULT NULL,
  p_gate_pass_id uuid DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
BEGIN
  IF p_recipient_id IS NULL THEN
    RETURN;
  END IF;
  INSERT INTO public.notifications (
    recipient_id, type, title, message, request_id, gate_pass_id
  ) VALUES (
    p_recipient_id, p_type, p_title, p_message, p_request_id, p_gate_pass_id
  );
END;
$$;

CREATE OR REPLACE FUNCTION tcems_private.count_alternate_active_approvers(
  p_role public.tcems_role,
  p_requester_id uuid
)
RETURNS integer
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
  SELECT count(*)::integer
  FROM public.employees e
  WHERE e.status = 'active'
    AND e.role = p_role
    AND (p_requester_id IS NULL OR e.id <> p_requester_id);
$$;

CREATE OR REPLACE FUNCTION tcems_private.notify_admin_if_sole_approver(
  p_required_role public.tcems_role,
  p_request public.equipment_requests,
  p_gate_pass_id uuid DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_alt_count integer;
  v_requester_holds_role boolean := false;
  v_requester_name text;
BEGIN
  v_alt_count := tcems_private.count_alternate_active_approvers(p_required_role, p_request.requester_id);
  IF v_alt_count > 0 THEN
    RETURN;
  END IF;

  -- Evaluate current employee record rather than historical submission snapshot
  SELECT COALESCE(e.status = 'active' AND e.role = p_required_role, false),
         COALESCE(e.full_name, p_request.requester_name)
  INTO v_requester_holds_role, v_requester_name
  FROM public.employees e
  WHERE e.id = p_request.requester_id;

  IF COALESCE(v_requester_holds_role, false) THEN
    PERFORM tcems_private.notify_role_recipients(
      ARRAY['Administrator']::public.tcems_role[],
      NULL,
      'ALTERNATE_APPROVER_REQUIRED',
      format('Alternate %s Required: %s', p_required_role::text, p_request.request_ref),
      format(
        'Request %s was submitted by %s, who is currently the only active %s. Because self-approval is prohibited, an Administrator must assign or activate an alternate %s (or reopen/cancel the request).',
        p_request.request_ref,
        v_requester_name,
        p_required_role::text,
        p_required_role::text
      ),
      p_request.id,
      p_gate_pass_id
    );
  ELSE
    PERFORM tcems_private.notify_role_recipients(
      ARRAY['Administrator']::public.tcems_role[],
      NULL,
      'ALTERNATE_APPROVER_REQUIRED',
      format('Active %s Required: %s', p_required_role::text, p_request.request_ref),
      format(
        'Request %s requires %s review, but no active eligible %s is currently available in TCEMS. An Administrator must assign or activate an eligible %s before this stage can proceed.',
        p_request.request_ref,
        p_required_role::text,
        p_required_role::text,
        p_required_role::text
      ),
      p_request.id,
      p_gate_pass_id
    );
  END IF;
END;
$$;

-- Internal serialized asset workflow status transition (Reserved <-> Available or Reserved -> Released)
CREATE OR REPLACE FUNCTION tcems_private.transition_serialized_stock_workflow(
  p_item_id uuid,
  p_expected_status public.equipment_status,
  p_to_status public.equipment_status,
  p_movement_type public.stock_movement_type,
  p_reason text,
  p_actor_id uuid
)
RETURNS public.equipment_items
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_existing public.equipment_items;
  v_updated public.equipment_items;
  v_actor_email text;
  v_actor_role text;
BEGIN
  SELECT * INTO v_existing
  FROM public.equipment_items
  WHERE id = p_item_id
  FOR UPDATE;

  IF v_existing IS NULL THEN
    RAISE EXCEPTION 'Equipment item not found.';
  END IF;
  IF v_existing.tracking_mode <> 'serialized' THEN
    RAISE EXCEPTION 'Serialized workflow transition called on quantity batch %.', v_existing.asset_id;
  END IF;
  IF v_existing.status <> p_expected_status THEN
    RAISE EXCEPTION 'Asset % is currently % (expected %).', v_existing.asset_id, v_existing.status::text, p_expected_status::text;
  END IF;

  IF p_actor_id IS NOT NULL THEN
    SELECT email, role::text INTO v_actor_email, v_actor_role
    FROM public.employees WHERE id = p_actor_id;
  END IF;
  v_actor_email := COALESCE(v_actor_email, 'system@tconnect.internal');
  v_actor_role := COALESCE(v_actor_role, 'Workflow Engine');

  PERFORM tcems_private.enter_inventory_rpc('workflow_serialized_transition', true);

  BEGIN
    UPDATE public.equipment_items
    SET status = p_to_status,
        updated_by = p_actor_id
    WHERE id = p_item_id
    RETURNING * INTO v_updated;

    INSERT INTO public.stock_movements (
      equipment_item_id,
      asset_id,
      movement_type,
      quantity_delta,
      quantity_after,
      previous_status,
      new_status,
      previous_location,
      new_location,
      previous_condition,
      new_condition,
      performed_by,
      performed_by_email,
      performed_by_role,
      reason
    ) VALUES (
      v_updated.id,
      v_updated.asset_id,
      p_movement_type,
      0,
      v_updated.quantity,
      v_existing.status,
      v_updated.status,
      v_existing.current_location,
      v_updated.current_location,
      v_existing.condition,
      v_updated.condition,
      p_actor_id,
      v_actor_email,
      v_actor_role,
      p_reason
    );

    PERFORM tcems_private.exit_inventory_rpc();
    RETURN v_updated;
  EXCEPTION
    WHEN OTHERS THEN
      PERFORM tcems_private.exit_inventory_rpc();
      RAISE;
  END;
END;
$$;

-- Automatically release all Reserved allocations for the active revision using canonical lock order:
-- digital_gate_passes -> equipment_request_lines -> equipment_request_allocations -> equipment_items
CREATE OR REPLACE FUNCTION tcems_private.release_request_reservations(
  p_request_id uuid,
  p_request_ref text,
  p_reason text,
  p_actor_id uuid,
  p_preserve_historical_lines boolean DEFAULT false
)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_alloc record;
  v_voided_gp record;
  v_released_count integer := 0;
  v_item_ids uuid[];
  v_current_revision integer;
  v_dept_id uuid;
  v_actor_email text;
  v_actor_role text;
BEGIN
  SELECT approval_revision, department_id
  INTO v_current_revision, v_dept_id
  FROM public.equipment_requests
  WHERE id = p_request_id;

  IF p_actor_id IS NOT NULL THEN
    SELECT email, role::text INTO v_actor_email, v_actor_role
    FROM public.employees WHERE id = p_actor_id;
  END IF;
  v_actor_email := COALESCE(v_actor_email, 'system@tconnect.internal');
  v_actor_role := COALESCE(v_actor_role, 'Workflow Engine');

  -- 1. Lock and void any active gate passes for this request
  PERFORM id
  FROM public.digital_gate_passes
  WHERE request_id = p_request_id
    AND status = 'Active'
  ORDER BY id ASC
  FOR UPDATE;

  FOR v_voided_gp IN
    UPDATE public.digital_gate_passes
    SET status = 'Voided',
        voided_at = now(),
        void_reason = p_reason
    WHERE request_id = p_request_id
      AND status = 'Active'
    RETURNING id, gate_pass_number, approval_revision
  LOOP
    INSERT INTO public.audit_logs (
      actor_id, actor_email, actor_role, target_department_id, action, summary, previous_values, new_values
    ) VALUES (
      p_actor_id,
      v_actor_email,
      v_actor_role,
      v_dept_id,
      'GATE_PASS_VOIDED',
      format('Voided Digital Gate Pass %s for %s (%s).', v_voided_gp.gate_pass_number, p_request_ref, p_reason),
      jsonb_build_object('gate_pass_number', v_voided_gp.gate_pass_number, 'status', 'Active'),
      jsonb_build_object('gate_pass_number', v_voided_gp.gate_pass_number, 'status', 'Voided', 'approval_revision', v_voided_gp.approval_revision, 'reason', p_reason)
    );
  END LOOP;

  -- 2. Lock ONLY current-revision request lines in deterministic order
  PERFORM id
  FROM public.equipment_request_lines
  WHERE request_id = p_request_id
    AND approval_revision = v_current_revision
  ORDER BY id ASC
  FOR UPDATE;

  -- 3. Lock reserved allocations in deterministic order
  PERFORM id
  FROM public.equipment_request_allocations
  WHERE request_id = p_request_id
    AND allocation_status = 'Reserved'
  ORDER BY equipment_item_id ASC, id ASC
  FOR UPDATE;

  -- 4. Pre-lock distinct equipment_items in global ascending id order to prevent deadlocks
  SELECT ARRAY(
    SELECT DISTINCT equipment_item_id
    FROM public.equipment_request_allocations
    WHERE request_id = p_request_id
      AND allocation_status = 'Reserved'
    ORDER BY equipment_item_id ASC
  ) INTO v_item_ids;

  IF v_item_ids IS NOT NULL AND array_length(v_item_ids, 1) > 0 THEN
    PERFORM id
    FROM public.equipment_items
    WHERE id = ANY(v_item_ids)
    ORDER BY id ASC
    FOR UPDATE;
  END IF;

  -- 5. Release each reserved allocation back to Available
  FOR v_alloc IN
    SELECT *
    FROM public.equipment_request_allocations
    WHERE request_id = p_request_id
      AND allocation_status = 'Reserved'
    ORDER BY equipment_item_id ASC, id ASC
  LOOP
    IF v_alloc.tracking_mode = 'serialized' THEN
      PERFORM tcems_private.transition_serialized_stock_workflow(
        v_alloc.equipment_item_id,
        'Reserved',
        'Available',
        'REQUEST_RESERVATION_RELEASED',
        format('%s — Reservation released for %s', p_request_ref, p_reason),
        p_actor_id
      );
    ELSE
      PERFORM tcems_private.transition_quantity_stock_allocation(
        v_alloc.equipment_item_id,
        'Reserved',
        'Available',
        v_alloc.allocated_quantity,
        NULL,
        format('%s — Released %s reserved unit(s): %s', p_request_ref, v_alloc.allocated_quantity, p_reason),
        p_actor_id
      );
    END IF;

    UPDATE public.equipment_request_allocations
    SET allocation_status = 'Released Back'
    WHERE id = v_alloc.id;

    v_released_count := v_released_count + 1;
  END LOOP;

  -- 6. Reset allocated_quantity ONLY on the active revision; never reset historical revisions
  IF NOT COALESCE(p_preserve_historical_lines, false) THEN
    UPDATE public.equipment_request_lines
    SET allocated_quantity = 0
    WHERE request_id = p_request_id
      AND approval_revision = v_current_revision;
  END IF;

  RETURN v_released_count;
END;
$$;

-- 8. Atomic Transactional RPCs for Phase 2B Workflow

-- 8A. Create Equipment Request (Draft or Immediate Submission)
CREATE OR REPLACE FUNCTION public.create_equipment_request(
  p_client_or_recipient text,
  p_delivery_site text,
  p_account_or_contract_ref text DEFAULT '',
  p_commercial_status public.request_commercial_status DEFAULT 'N/A',
  p_purpose public.request_purpose DEFAULT 'New installation',
  p_expected_return_date date DEFAULT NULL,
  p_additional_notes text DEFAULT '',
  p_lines jsonb DEFAULT '[]'::jsonb,
  p_submit boolean DEFAULT true
)
RETURNS public.equipment_requests
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_actor public.employees;
  v_dept public.departments;
  v_req public.equipment_requests;
  v_ref text;
  v_next_seq bigint;
  v_line jsonb;
  v_type record;
  v_type_id uuid;
  v_seen_types uuid[] := ARRAY[]::uuid[];
  v_qty integer;
  v_status public.equipment_request_status;
  v_line_count integer := 0;
BEGIN
  v_actor := tcems_private.assert_authenticated_employee_context();

  SELECT * INTO v_dept
  FROM public.departments
  WHERE id = v_actor.department_id;

  IF v_dept IS NULL OR NOT v_dept.is_active OR NOT v_dept.can_request_equipment THEN
    RAISE EXCEPTION 'Your department must be active and eligible to submit equipment requests.';
  END IF;

  IF length(trim(COALESCE(p_client_or_recipient, ''))) < 2 THEN
    RAISE EXCEPTION 'Client or recipient is required.';
  END IF;
  IF length(trim(COALESCE(p_delivery_site, ''))) < 2 THEN
    RAISE EXCEPTION 'Delivery site is required.';
  END IF;
  IF p_commercial_status IS NULL OR p_purpose IS NULL THEN
    RAISE EXCEPTION 'Commercial status and purpose are required.';
  END IF;
  IF p_purpose IN ('Trial/Demo', 'Repair/RMA', 'Other') AND p_expected_return_date IS NULL THEN
    RAISE EXCEPTION 'Expected return date is mandatory for Trial/Demo, Repair/RMA, and Other requests.';
  END IF;
  IF p_lines IS NULL OR jsonb_typeof(p_lines) IS DISTINCT FROM 'array' OR jsonb_array_length(p_lines) = 0 THEN
    RAISE EXCEPTION 'At least one requested equipment type and quantity is required.';
  END IF;

  v_next_seq := nextval('tcems_private.equipment_request_ref_seq');
  v_ref := 'TC-REQ-' || lpad(v_next_seq::text, 6, '0');
  v_status := CASE WHEN COALESCE(p_submit, true) THEN 'Pending Stock Verification'::public.equipment_request_status ELSE 'Draft'::public.equipment_request_status END;

  PERFORM tcems_private.enter_workflow_rpc('create_equipment_request');

  BEGIN
    INSERT INTO public.equipment_requests (
      request_ref,
      status,
      requester_id,
      requester_employee_code,
      requester_name,
      requester_email,
      requester_phone,
      requester_role,
      department_id,
      department_code,
      department_name,
      client_or_recipient,
      delivery_site,
      account_or_contract_ref,
      commercial_status,
      purpose,
      expected_return_date,
      additional_notes,
      approval_revision,
      submitted_at
    ) VALUES (
      v_ref,
      v_status,
      v_actor.id,
      v_actor.employee_code,
      v_actor.full_name,
      v_actor.email,
      COALESCE(v_actor.phone, ''),
      v_actor.role::text,
      v_dept.id,
      v_dept.code,
      v_dept.name,
      trim(p_client_or_recipient),
      trim(p_delivery_site),
      trim(COALESCE(p_account_or_contract_ref, '')),
      p_commercial_status,
      p_purpose,
      p_expected_return_date,
      trim(COALESCE(p_additional_notes, '')),
      1,
      CASE WHEN v_status = 'Pending Stock Verification' THEN clock_timestamp() ELSE NULL END
    )
    RETURNING * INTO v_req;

    FOR v_line IN SELECT * FROM jsonb_array_elements(p_lines)
    LOOP
      IF jsonb_typeof(v_line) IS DISTINCT FROM 'object' THEN
        RAISE EXCEPTION 'Each requested equipment line must be a valid JSON object.';
      END IF;
      IF COALESCE(v_line->>'equipment_type_id', '') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$' THEN
        RAISE EXCEPTION 'Every request line must reference a valid equipment_type_id.';
      END IF;
      IF COALESCE(v_line->>'requested_quantity', '') !~ '^[0-9]+$' THEN
        RAISE EXCEPTION 'Requested equipment quantity must be a positive integer.';
      END IF;

      v_type_id := (v_line->>'equipment_type_id')::uuid;
      IF v_type_id = ANY(v_seen_types) THEN
        RAISE EXCEPTION 'Duplicate equipment type in request lines. Combine quantities on one line.';
      END IF;
      v_seen_types := array_append(v_seen_types, v_type_id);

      v_qty := (v_line->>'requested_quantity')::integer;
      IF v_qty < 1 THEN
        RAISE EXCEPTION 'Requested equipment quantity must be at least 1.';
      END IF;

      SELECT et.*, ec.is_active AS category_is_active
      INTO v_type
      FROM public.equipment_types et
      JOIN public.equipment_categories ec ON ec.id = et.category_id
      WHERE et.id = v_type_id;

      IF v_type IS NULL OR NOT v_type.is_active OR NOT v_type.category_is_active THEN
        RAISE EXCEPTION 'Requested equipment type must exist and belong to an active category.';
      END IF;

      INSERT INTO public.equipment_request_lines (
        request_id,
        approval_revision,
        equipment_type_id,
        sku_code,
        equipment_name,
        manufacturer,
        model,
        tracking_mode,
        requested_quantity
      ) VALUES (
        v_req.id,
        1,
        v_type.id,
        v_type.sku_code,
        v_type.name,
        v_type.manufacturer,
        v_type.model,
        v_type.tracking_mode,
        v_qty
      );

      v_line_count := v_line_count + 1;
    END LOOP;

    INSERT INTO public.request_approval_history (
      request_id, approval_revision, action, from_status, to_status,
      actor_id, actor_employee_code, actor_name, actor_designation, actor_role, notes
    ) VALUES (
      v_req.id,
      1,
      CASE WHEN v_status = 'Draft' THEN 'REQUEST_DRAFT_SAVED' ELSE 'REQUEST_SUBMITTED' END,
      NULL,
      v_status,
      v_actor.id,
      v_actor.employee_code,
      v_actor.full_name,
      v_actor.job_title,
      v_actor.role::text,
      format('Created with %s equipment line item(s) for %s.', v_line_count, v_req.client_or_recipient)
    );

    INSERT INTO public.audit_logs (
      actor_id, actor_email, actor_role, target_department_id, action, summary, new_values
    ) VALUES (
      v_actor.id,
      v_actor.email,
      v_actor.role::text,
      v_dept.id,
      CASE WHEN v_status = 'Draft' THEN 'EQUIPMENT_REQUEST_CREATED'::public.audit_action_type ELSE 'EQUIPMENT_REQUEST_SUBMITTED'::public.audit_action_type END,
      format('%s (%s) %s equipment request %s for %s.', v_actor.full_name, v_dept.code, CASE WHEN v_status = 'Draft' THEN 'saved draft' ELSE 'submitted' END, v_req.request_ref, v_req.client_or_recipient),
      jsonb_build_object(
        'request_ref', v_req.request_ref,
        'status', v_status::text,
        'purpose', v_req.purpose::text,
        'commercial_status', v_req.commercial_status::text,
        'line_count', v_line_count
      )
    );

    IF v_status = 'Pending Stock Verification' THEN
      PERFORM tcems_private.notify_role_recipients(
        ARRAY['Stock Controller']::public.tcems_role[],
        v_actor.id,
        'REQUEST_SUBMITTED',
        format('New Equipment Request %s', v_req.request_ref),
        format('%s (%s) submitted %s request for %s at %s.', v_actor.full_name, v_dept.code, v_req.purpose::text, v_req.client_or_recipient, v_req.delivery_site),
        v_req.id,
        NULL
      );
      PERFORM tcems_private.notify_admin_if_sole_approver('Stock Controller', v_req, NULL);
    END IF;

    PERFORM tcems_private.exit_workflow_rpc();
    RETURN v_req;
  EXCEPTION
    WHEN OTHERS THEN
      PERFORM tcems_private.exit_workflow_rpc();
      RAISE;
  END;
END;
$$;

-- 8B. Update or Submit Draft Request (Requester only; preserves historical revisions;
--     revalidates active department & request eligibility on submission)
CREATE OR REPLACE FUNCTION public.update_equipment_request_draft(
  p_request_id uuid,
  p_client_or_recipient text,
  p_delivery_site text,
  p_account_or_contract_ref text DEFAULT '',
  p_commercial_status public.request_commercial_status DEFAULT 'N/A',
  p_purpose public.request_purpose DEFAULT 'New installation',
  p_expected_return_date date DEFAULT NULL,
  p_additional_notes text DEFAULT '',
  p_lines jsonb DEFAULT '[]'::jsonb,
  p_submit boolean DEFAULT false
)
RETURNS public.equipment_requests
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_actor public.employees;
  v_dept public.departments;
  v_existing public.equipment_requests;
  v_updated public.equipment_requests;
  v_line jsonb;
  v_type record;
  v_type_id uuid;
  v_seen_types uuid[] := ARRAY[]::uuid[];
  v_qty integer;
  v_next_status public.equipment_request_status;
  v_line_count integer := 0;
BEGIN
  v_actor := tcems_private.assert_authenticated_employee_context();

  IF p_request_id IS NULL THEN
    RAISE EXCEPTION 'Equipment request identifier is required.';
  END IF;

  SELECT * INTO v_existing
  FROM public.equipment_requests
  WHERE id = p_request_id
  FOR UPDATE;

  IF v_existing IS NULL THEN
    RAISE EXCEPTION 'Equipment request not found.';
  END IF;
  IF v_existing.requester_id <> v_actor.id THEN
    RAISE EXCEPTION 'Only the original requester can edit this draft request.';
  END IF;
  IF v_existing.status <> 'Draft' THEN
    RAISE EXCEPTION 'Request % is currently % and cannot be edited directly. Reopen it first to restart approvals.', v_existing.request_ref, v_existing.status::text;
  END IF;

  SELECT * INTO v_dept
  FROM public.departments
  WHERE id = v_actor.department_id;

  IF COALESCE(p_submit, false) THEN
    IF v_dept IS NULL OR NOT v_dept.is_active OR NOT v_dept.can_request_equipment THEN
      RAISE EXCEPTION 'Your department must be active and eligible to submit equipment requests.';
    END IF;
  ELSIF v_dept IS NULL THEN
    RAISE EXCEPTION 'Requester department record not found.';
  END IF;

  IF length(trim(COALESCE(p_client_or_recipient, ''))) < 2 THEN
    RAISE EXCEPTION 'Client or recipient is required.';
  END IF;
  IF length(trim(COALESCE(p_delivery_site, ''))) < 2 THEN
    RAISE EXCEPTION 'Delivery site is required.';
  END IF;
  IF p_commercial_status IS NULL OR p_purpose IS NULL THEN
    RAISE EXCEPTION 'Commercial status and purpose are required.';
  END IF;
  IF p_purpose IN ('Trial/Demo', 'Repair/RMA', 'Other') AND p_expected_return_date IS NULL THEN
    RAISE EXCEPTION 'Expected return date is mandatory for Trial/Demo, Repair/RMA, and Other requests.';
  END IF;
  IF p_lines IS NULL OR jsonb_typeof(p_lines) IS DISTINCT FROM 'array' OR jsonb_array_length(p_lines) = 0 THEN
    RAISE EXCEPTION 'At least one requested equipment type and quantity is required.';
  END IF;

  v_next_status := CASE WHEN COALESCE(p_submit, false) THEN 'Pending Stock Verification'::public.equipment_request_status ELSE 'Draft'::public.equipment_request_status END;

  PERFORM tcems_private.enter_workflow_rpc('update_equipment_request_draft');

  BEGIN
    -- Lock only current revision lines in canonical order before replacing current revision
    PERFORM id
    FROM public.equipment_request_lines
    WHERE request_id = p_request_id
      AND approval_revision = v_existing.approval_revision
    ORDER BY id ASC
    FOR UPDATE;

    UPDATE public.equipment_requests
    SET requester_employee_code = v_actor.employee_code,
        requester_name = v_actor.full_name,
        requester_email = v_actor.email,
        requester_phone = COALESCE(v_actor.phone, ''),
        requester_role = v_actor.role::text,
        department_id = v_dept.id,
        department_code = v_dept.code,
        department_name = v_dept.name,
        client_or_recipient = trim(p_client_or_recipient),
        delivery_site = trim(p_delivery_site),
        account_or_contract_ref = trim(COALESCE(p_account_or_contract_ref, '')),
        commercial_status = p_commercial_status,
        purpose = p_purpose,
        expected_return_date = p_expected_return_date,
        additional_notes = trim(COALESCE(p_additional_notes, '')),
        status = v_next_status,
        submitted_at = CASE WHEN v_next_status = 'Pending Stock Verification' THEN clock_timestamp() ELSE NULL END
    WHERE id = p_request_id
    RETURNING * INTO v_updated;

    -- Replace ONLY the current revision's unallocated draft lines; prior revisions remain untouched
    DELETE FROM public.equipment_request_lines
    WHERE request_id = p_request_id
      AND approval_revision = v_existing.approval_revision;

    FOR v_line IN SELECT * FROM jsonb_array_elements(p_lines)
    LOOP
      IF jsonb_typeof(v_line) IS DISTINCT FROM 'object' THEN
        RAISE EXCEPTION 'Each requested equipment line must be a valid JSON object.';
      END IF;
      IF COALESCE(v_line->>'equipment_type_id', '') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$' THEN
        RAISE EXCEPTION 'Every request line must reference a valid equipment_type_id.';
      END IF;
      IF COALESCE(v_line->>'requested_quantity', '') !~ '^[0-9]+$' THEN
        RAISE EXCEPTION 'Requested equipment quantity must be a positive integer.';
      END IF;

      v_type_id := (v_line->>'equipment_type_id')::uuid;
      IF v_type_id = ANY(v_seen_types) THEN
        RAISE EXCEPTION 'Duplicate equipment type in request lines. Combine quantities on one line.';
      END IF;
      v_seen_types := array_append(v_seen_types, v_type_id);

      v_qty := (v_line->>'requested_quantity')::integer;
      IF v_qty < 1 THEN
        RAISE EXCEPTION 'Requested equipment quantity must be at least 1.';
      END IF;

      SELECT et.*, ec.is_active AS category_is_active
      INTO v_type
      FROM public.equipment_types et
      JOIN public.equipment_categories ec ON ec.id = et.category_id
      WHERE et.id = v_type_id;

      IF v_type IS NULL OR NOT v_type.is_active OR NOT v_type.category_is_active THEN
        RAISE EXCEPTION 'Requested equipment type must exist and belong to an active category.';
      END IF;

      INSERT INTO public.equipment_request_lines (
        request_id, approval_revision, equipment_type_id, sku_code, equipment_name, manufacturer, model, tracking_mode, requested_quantity
      ) VALUES (
        p_request_id, v_existing.approval_revision, v_type.id, v_type.sku_code, v_type.name, v_type.manufacturer, v_type.model, v_type.tracking_mode, v_qty
      );
      v_line_count := v_line_count + 1;
    END LOOP;

    INSERT INTO public.request_approval_history (
      request_id, approval_revision, action, from_status, to_status,
      actor_id, actor_employee_code, actor_name, actor_designation, actor_role, notes
    ) VALUES (
      v_updated.id,
      v_updated.approval_revision,
      CASE WHEN v_next_status = 'Pending Stock Verification' THEN 'REQUEST_SUBMITTED' ELSE 'DRAFT_UPDATED' END,
      'Draft',
      v_next_status,
      v_actor.id,
      v_actor.employee_code,
      v_actor.full_name,
      v_actor.job_title,
      v_actor.role::text,
      CASE WHEN v_next_status = 'Pending Stock Verification' THEN format('Submitted revision #%s for Stock Controller verification.', v_updated.approval_revision) ELSE format('Updated draft revision #%s (%s item line(s)).', v_updated.approval_revision, v_line_count) END
    );

    INSERT INTO public.audit_logs (
      actor_id, actor_email, actor_role, target_department_id, action, summary, new_values
    ) VALUES (
      v_actor.id,
      v_actor.email,
      v_actor.role::text,
      v_updated.department_id,
      CASE WHEN v_next_status = 'Pending Stock Verification' THEN 'EQUIPMENT_REQUEST_SUBMITTED'::public.audit_action_type ELSE 'EQUIPMENT_REQUEST_UPDATED'::public.audit_action_type END,
      format('%s %s equipment request %s (revision #%s).', v_actor.full_name, CASE WHEN v_next_status = 'Pending Stock Verification' THEN 'submitted' ELSE 'updated draft' END, v_updated.request_ref, v_updated.approval_revision),
      jsonb_build_object('request_ref', v_updated.request_ref, 'status', v_next_status::text, 'approval_revision', v_updated.approval_revision, 'line_count', v_line_count)
    );

    IF v_next_status = 'Pending Stock Verification' THEN
      PERFORM tcems_private.notify_role_recipients(
        ARRAY['Stock Controller']::public.tcems_role[],
        v_actor.id,
        'REQUEST_SUBMITTED',
        format('Equipment Request %s Submitted', v_updated.request_ref),
        format('%s (%s) submitted %s request for %s at %s.', v_actor.full_name, v_updated.department_code, v_updated.purpose::text, v_updated.client_or_recipient, v_updated.delivery_site),
        v_updated.id,
        NULL
      );
      PERFORM tcems_private.notify_admin_if_sole_approver('Stock Controller', v_updated, NULL);
    END IF;

    PERFORM tcems_private.exit_workflow_rpc();
    RETURN v_updated;
  EXCEPTION
    WHEN OTHERS THEN
      PERFORM tcems_private.exit_workflow_rpc();
      RAISE;
  END;
END;
$$;

-- 8C. Reopen Request for Revision (Forces full restart of approvals, releases reservations,
--     and preserves all historical lines, allocations, approval history & voided gate passes)
CREATE OR REPLACE FUNCTION public.reopen_equipment_request_for_edit(
  p_request_id uuid,
  p_reason text DEFAULT 'Requester requested revision before release'
)
RETURNS public.equipment_requests
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_actor public.employees;
  v_existing public.equipment_requests;
  v_updated public.equipment_requests;
  v_released_count integer;
  v_next_revision integer;
BEGIN
  v_actor := tcems_private.assert_authenticated_employee_context();

  IF p_request_id IS NULL THEN
    RAISE EXCEPTION 'Equipment request identifier is required.';
  END IF;

  SELECT * INTO v_existing
  FROM public.equipment_requests
  WHERE id = p_request_id
  FOR UPDATE;

  IF v_existing IS NULL THEN
    RAISE EXCEPTION 'Equipment request not found.';
  END IF;
  IF v_existing.requester_id <> v_actor.id AND v_actor.role <> 'Administrator' THEN
    RAISE EXCEPTION 'Only the requester or an Administrator can reopen a request for modification.';
  END IF;
  IF v_existing.status IN ('Draft', 'Released', 'Rejected', 'Cancelled') THEN
    RAISE EXCEPTION 'Request % in status % cannot be reopened.', v_existing.request_ref, v_existing.status::text;
  END IF;

  v_next_revision := v_existing.approval_revision + 1;
  PERFORM tcems_private.enter_workflow_rpc('reopen_equipment_request_for_edit');

  BEGIN
    -- Release reserved stock and void active gate pass while preserving prior revision lines & allocations
    v_released_count := tcems_private.release_request_reservations(
      p_request_id,
      v_existing.request_ref,
      COALESCE(NULLIF(trim(p_reason), ''), 'Reopened for revision; prior approvals cleared'),
      v_actor.id,
      true
    );

    -- Clone current revision's requested lines into the new revision with allocated_quantity = 0
    INSERT INTO public.equipment_request_lines (
      request_id,
      approval_revision,
      equipment_type_id,
      sku_code,
      equipment_name,
      manufacturer,
      model,
      tracking_mode,
      requested_quantity,
      allocated_quantity
    )
    SELECT
      request_id,
      v_next_revision,
      equipment_type_id,
      sku_code,
      equipment_name,
      manufacturer,
      model,
      tracking_mode,
      requested_quantity,
      0
    FROM public.equipment_request_lines
    WHERE request_id = p_request_id
      AND approval_revision = v_existing.approval_revision
    ORDER BY id ASC;

    UPDATE public.equipment_requests
    SET status = 'Draft',
        approval_revision = v_next_revision,
        submitted_at = NULL,
        stock_verified_by = NULL,
        stock_verified_by_code = NULL,
        stock_verified_by_name = NULL,
        stock_verified_by_designation = NULL,
        stock_verified_at = NULL,
        stock_verification_notes = '',
        finance_approved_by = NULL,
        finance_approved_by_code = NULL,
        finance_approved_by_name = NULL,
        finance_approved_by_designation = NULL,
        finance_approved_at = NULL,
        finance_approval_notes = '',
        md_approved_by = NULL,
        md_approved_by_code = NULL,
        md_approved_by_name = NULL,
        md_approved_by_designation = NULL,
        md_approved_at = NULL,
        md_approval_notes = ''
    WHERE id = p_request_id
    RETURNING * INTO v_updated;

    INSERT INTO public.request_approval_history (
      request_id, approval_revision, action, from_status, to_status,
      actor_id, actor_employee_code, actor_name, actor_designation, actor_role, notes
    ) VALUES (
      v_updated.id,
      v_updated.approval_revision,
      'REQUEST_REOPENED',
      v_existing.status,
      'Draft',
      v_actor.id,
      v_actor.employee_code,
      v_actor.full_name,
      v_actor.job_title,
      v_actor.role::text,
      format('Reopened to Draft (revision #%s); %s allocation(s) released back to Available while preserving revision #%s history. Reason: %s', v_updated.approval_revision, v_released_count, v_existing.approval_revision, COALESCE(NULLIF(trim(p_reason), ''), 'Modification requested'))
    );

    INSERT INTO public.audit_logs (
      actor_id, actor_email, actor_role, target_department_id, action, summary, previous_values, new_values
    ) VALUES (
      v_actor.id,
      v_actor.email,
      v_actor.role::text,
      v_updated.department_id,
      'EQUIPMENT_REQUEST_REOPENED',
      format('Reopened %s from %s to Draft (revision #%s), resetting approvals and releasing %s reservation(s).', v_updated.request_ref, v_existing.status::text, v_updated.approval_revision, v_released_count),
      jsonb_build_object('status', v_existing.status::text, 'approval_revision', v_existing.approval_revision),
      jsonb_build_object('status', 'Draft', 'approval_revision', v_updated.approval_revision, 'released_allocations', v_released_count)
    );

    PERFORM tcems_private.exit_workflow_rpc();
    RETURN v_updated;
  EXCEPTION
    WHEN OTHERS THEN
      PERFORM tcems_private.exit_workflow_rpc();
      RAISE;
  END;
END;
$$;

-- 8D. Stock Controller Verification & Atomic Stock Reservation
--     Revalidates active category/type, condition, availability, explicit verification confirmation,
--     and enforces canonical ascending lock order.
CREATE OR REPLACE FUNCTION public.stock_verify_equipment_request(
  p_request_id uuid,
  p_allocations jsonb,
  p_notes text DEFAULT ''
)
RETURNS public.equipment_requests
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_actor public.employees;
  v_req public.equipment_requests;
  v_updated public.equipment_requests;
  v_alloc jsonb;
  v_line public.equipment_request_lines;
  v_item public.equipment_items;
  v_type record;
  v_qty integer;
  v_bad_lines integer;
  v_line_id uuid;
  v_item_id uuid;
  v_item_ids uuid[] := ARRAY[]::uuid[];
  v_pair_keys text[] := ARRAY[]::text[];
  v_pair_key text;
  v_alt_stock integer;
BEGIN
  v_actor := tcems_private.assert_authenticated_employee_context();

  IF v_actor.role <> 'Stock Controller' THEN
    RAISE EXCEPTION 'Permission denied: only Stock Controllers can verify stock and reserve equipment.';
  END IF;
  IF p_request_id IS NULL THEN
    RAISE EXCEPTION 'Equipment request identifier is required.';
  END IF;
  IF p_allocations IS NULL OR jsonb_typeof(p_allocations) IS DISTINCT FROM 'array' OR jsonb_array_length(p_allocations) = 0 THEN
    RAISE EXCEPTION 'At least one equipment allocation must be confirmed before completing stock verification.';
  END IF;

  -- Lock order step 1: equipment_requests
  SELECT * INTO v_req
  FROM public.equipment_requests
  WHERE id = p_request_id
  FOR UPDATE;

  IF v_req IS NULL THEN
    RAISE EXCEPTION 'Equipment request not found.';
  END IF;
  IF v_req.requester_id = v_actor.id THEN
    v_alt_stock := tcems_private.count_alternate_active_approvers('Stock Controller', v_req.requester_id);
    IF v_alt_stock = 0 THEN
      RAISE EXCEPTION 'Self-approval blocked: you cannot verify your own equipment request, and no alternate active Stock Controller is currently configured. An Administrator must assign or activate another Stock Controller.';
    END IF;
    RAISE EXCEPTION 'Self-approval blocked: you cannot verify or approve your own equipment request.';
  END IF;
  IF v_req.status <> 'Pending Stock Verification' THEN
    RAISE EXCEPTION 'Request % is currently % and is not awaiting Stock Controller verification.', v_req.request_ref, v_req.status::text;
  END IF;

  -- Validate payload shape and collect distinct item IDs for canonical lock ordering
  FOR v_alloc IN SELECT * FROM jsonb_array_elements(p_allocations)
  LOOP
    IF jsonb_typeof(v_alloc) IS DISTINCT FROM 'object' THEN
      RAISE EXCEPTION 'Each allocation entry must be a valid JSON object.';
    END IF;
    IF COALESCE(v_alloc->>'request_line_id', '') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$' THEN
      RAISE EXCEPTION 'Allocation entry references an invalid request_line_id.';
    END IF;
    IF COALESCE(v_alloc->>'equipment_item_id', '') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$' THEN
      RAISE EXCEPTION 'Allocation entry references an invalid equipment_item_id.';
    END IF;
    IF COALESCE(v_alloc->>'allocated_quantity', '') !~ '^[0-9]+$' THEN
      RAISE EXCEPTION 'Allocated quantity must be a positive integer.';
    END IF;
    IF jsonb_typeof(v_alloc->'stock_record_verified') IS DISTINCT FROM 'boolean'
       OR (v_alloc->>'stock_record_verified')::boolean IS DISTINCT FROM true THEN
      RAISE EXCEPTION 'Explicit stock record verification confirmation (stock_record_verified = true) is required for every allocated item.';
    END IF;

    v_line_id := (v_alloc->>'request_line_id')::uuid;
    v_item_id := (v_alloc->>'equipment_item_id')::uuid;
    v_qty := (v_alloc->>'allocated_quantity')::integer;

    IF v_qty < 1 THEN
      RAISE EXCEPTION 'Allocated quantity must be a positive integer.';
    END IF;

    v_pair_key := v_line_id::text || ':' || v_item_id::text;
    IF v_pair_key = ANY(v_pair_keys) THEN
      RAISE EXCEPTION 'Duplicate allocation entry for the same equipment item on the same request line.';
    END IF;
    v_pair_keys := array_append(v_pair_keys, v_pair_key);

    IF NOT (v_item_id = ANY(v_item_ids)) THEN
      v_item_ids := array_append(v_item_ids, v_item_id);
    END IF;
  END LOOP;

  PERFORM tcems_private.enter_workflow_rpc('stock_verify_equipment_request');

  BEGIN
    -- Lock order step 3: current-revision equipment_request_lines (sorted by id)
    PERFORM id
    FROM public.equipment_request_lines
    WHERE request_id = p_request_id
      AND approval_revision = v_req.approval_revision
    ORDER BY id ASC
    FOR UPDATE;

    UPDATE public.equipment_request_lines
    SET allocated_quantity = 0
    WHERE request_id = p_request_id
      AND approval_revision = v_req.approval_revision;

    -- Lock order step 5: pre-lock all distinct equipment_items in ascending id order
    PERFORM id
    FROM public.equipment_items
    WHERE id = ANY(v_item_ids)
    ORDER BY id ASC
    FOR UPDATE;

    FOR v_alloc IN SELECT * FROM jsonb_array_elements(p_allocations)
    LOOP
      v_line_id := (v_alloc->>'request_line_id')::uuid;
      v_item_id := (v_alloc->>'equipment_item_id')::uuid;
      v_qty := (v_alloc->>'allocated_quantity')::integer;

      SELECT * INTO v_line
      FROM public.equipment_request_lines
      WHERE id = v_line_id
        AND request_id = p_request_id
        AND approval_revision = v_req.approval_revision;

      IF v_line IS NULL THEN
        RAISE EXCEPTION 'Allocation references an invalid or outdated request line.';
      END IF;

      SELECT * INTO v_item
      FROM public.equipment_items
      WHERE id = v_item_id;

      IF v_item IS NULL THEN
        RAISE EXCEPTION 'Allocated equipment item not found in inventory.';
      END IF;
      IF v_item.equipment_type_id <> v_line.equipment_type_id THEN
        RAISE EXCEPTION 'Allocated item % does not match requested equipment type %.', v_item.asset_id, v_line.sku_code;
      END IF;

      -- Revalidate active equipment type & active equipment category at allocation time
      SELECT et.is_active AS type_is_active, ec.is_active AS category_is_active
      INTO v_type
      FROM public.equipment_types et
      JOIN public.equipment_categories ec ON ec.id = et.category_id
      WHERE et.id = v_item.equipment_type_id;

      IF v_type IS NULL OR NOT v_type.type_is_active OR NOT v_type.category_is_active THEN
        RAISE EXCEPTION 'Cannot allocate %: its equipment type or category is currently inactive.', v_item.asset_id;
      END IF;

      -- Revalidate serviceable physical condition at allocation time
      IF v_item.condition = 'Damaged' THEN
        RAISE EXCEPTION 'Unserviceable equipment blocked: asset % is marked Damaged and cannot be allocated.', v_item.asset_id;
      END IF;

      IF v_item.tracking_mode = 'serialized' THEN
        IF v_qty <> 1 THEN
          RAISE EXCEPTION 'Serialized asset % must be allocated with quantity = 1.', v_item.asset_id;
        END IF;
        IF v_item.status <> 'Available' OR v_item.available_quantity <> 1 THEN
          RAISE EXCEPTION 'Duplicate allocation blocked: serialized asset % is currently % and unavailable.', v_item.asset_id, v_item.status::text;
        END IF;

        PERFORM tcems_private.transition_serialized_stock_workflow(
          v_item.id,
          'Available',
          'Reserved',
          'REQUEST_RESERVED',
          format('%s — Reserved by Stock Controller %s for %s', v_req.request_ref, v_actor.employee_code, v_req.client_or_recipient),
          v_actor.id
        );
      ELSE
        IF v_item.status IN ('Faulty', 'Under Maintenance') THEN
          RAISE EXCEPTION 'Unserviceable stock blocked: quantity batch % has status % and cannot be allocated.', v_item.asset_id, v_item.status::text;
        END IF;
        IF v_item.available_quantity < v_qty THEN
          RAISE EXCEPTION 'Insufficient available units in % (% available, % requested).', v_item.asset_id, v_item.available_quantity, v_qty;
        END IF;

        PERFORM tcems_private.transition_quantity_stock_allocation(
          v_item.id,
          'Available',
          'Reserved',
          v_qty,
          NULL,
          format('%s — Reserved %s unit(s) for %s', v_req.request_ref, v_qty, v_req.client_or_recipient),
          v_actor.id
        );
      END IF;

      INSERT INTO public.equipment_request_allocations (
        request_id,
        request_line_id,
        approval_revision,
        equipment_item_id,
        asset_id,
        equipment_name,
        tracking_mode,
        allocated_quantity,
        kit_serial_number,
        ut_id,
        router_serial_number,
        verified_condition,
        warehouse_location,
        stock_record_verified,
        allocation_status,
        allocated_by
      ) VALUES (
        p_request_id,
        v_line.id,
        v_req.approval_revision,
        v_item.id,
        v_item.asset_id,
        v_item.equipment_name,
        v_item.tracking_mode,
        v_qty,
        v_item.kit_serial_number,
        v_item.ut_id,
        v_item.router_serial_number,
        v_item.condition,
        v_item.current_location,
        true,
        'Reserved',
        v_actor.id
      );

      UPDATE public.equipment_request_lines
      SET allocated_quantity = allocated_quantity + v_qty
      WHERE id = v_line.id;
    END LOOP;

    SELECT count(*) INTO v_bad_lines
    FROM public.equipment_request_lines
    WHERE request_id = p_request_id
      AND approval_revision = v_req.approval_revision
      AND allocated_quantity <> requested_quantity;

    IF v_bad_lines > 0 THEN
      RAISE EXCEPTION 'Every requested equipment line must have exact allocated quantities matching the requested quantity.';
    END IF;

    UPDATE public.equipment_requests
    SET status = 'Pending Finance Approval',
        stock_verified_by = v_actor.id,
        stock_verified_by_code = v_actor.employee_code,
        stock_verified_by_name = v_actor.full_name,
        stock_verified_by_designation = format('%s (%s)', v_actor.job_title, v_actor.role::text),
        stock_verified_at = now(),
        stock_verification_notes = trim(COALESCE(p_notes, ''))
    WHERE id = p_request_id
    RETURNING * INTO v_updated;

    INSERT INTO public.request_approval_history (
      request_id, approval_revision, action, from_status, to_status,
      actor_id, actor_employee_code, actor_name, actor_designation, actor_role, notes
    ) VALUES (
      v_updated.id,
      v_updated.approval_revision,
      'STOCK_VERIFIED_AND_RESERVED',
      'Pending Stock Verification',
      'Pending Finance Approval',
      v_actor.id,
      v_actor.employee_code,
      v_actor.full_name,
      v_actor.job_title,
      v_actor.role::text,
      COALESCE(NULLIF(trim(p_notes), ''), 'Stock availability, condition, and serial records verified and atomically reserved.')
    );

    INSERT INTO public.audit_logs (
      actor_id, actor_email, actor_role, target_department_id, action, summary, previous_values, new_values
    ) VALUES (
      v_actor.id,
      v_actor.email,
      v_actor.role::text,
      v_updated.department_id,
      'EQUIPMENT_REQUEST_STOCK_VERIFIED',
      format('Stock Controller %s (%s) verified & reserved stock for %s (rev #%s); routed to Finance Manager.', v_actor.full_name, v_actor.employee_code, v_updated.request_ref, v_updated.approval_revision),
      jsonb_build_object('status', 'Pending Stock Verification'),
      jsonb_build_object('status', 'Pending Finance Approval', 'request_ref', v_updated.request_ref, 'approval_revision', v_updated.approval_revision)
    );

    PERFORM tcems_private.notify_role_recipients(
      ARRAY['Finance Manager']::public.tcems_role[],
      v_updated.requester_id,
      'STOCK_VERIFIED',
      format('Finance Approval Needed: %s', v_updated.request_ref),
      format('Stock Controller %s verified equipment for %s (%s). Ready for Finance Manager review.', v_actor.full_name, v_updated.requester_name, v_updated.department_code),
      v_updated.id,
      NULL
    );

    PERFORM tcems_private.notify_admin_if_sole_approver('Finance Manager', v_updated, NULL);

    PERFORM tcems_private.notify_single_recipient(
      v_updated.requester_id,
      'STOCK_VERIFIED',
      format('Stock Reserved for %s', v_updated.request_ref),
      format('Stock Controller %s verified availability and reserved equipment for your request. Now awaiting Finance Manager approval.', v_actor.full_name),
      v_updated.id,
      NULL
    );

    PERFORM tcems_private.exit_workflow_rpc();
    RETURN v_updated;
  EXCEPTION
    WHEN OTHERS THEN
      PERFORM tcems_private.exit_workflow_rpc();
      RAISE;
  END;
END;
$$;

-- 8E. Finance Manager Sequential Approval (Pending Finance Approval -> Pending MD Approval)
CREATE OR REPLACE FUNCTION public.finance_approve_equipment_request(
  p_request_id uuid,
  p_notes text DEFAULT ''
)
RETURNS public.equipment_requests
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_actor public.employees;
  v_req public.equipment_requests;
  v_updated public.equipment_requests;
  v_alt_fin integer;
BEGIN
  v_actor := tcems_private.assert_authenticated_employee_context();

  IF v_actor.role <> 'Finance Manager' THEN
    RAISE EXCEPTION 'Permission denied: only Finance Managers can perform Finance approval.';
  END IF;
  IF p_request_id IS NULL THEN
    RAISE EXCEPTION 'Equipment request identifier is required.';
  END IF;

  SELECT * INTO v_req
  FROM public.equipment_requests
  WHERE id = p_request_id
  FOR UPDATE;

  IF v_req IS NULL THEN
    RAISE EXCEPTION 'Equipment request not found.';
  END IF;
  IF v_req.requester_id = v_actor.id THEN
    v_alt_fin := tcems_private.count_alternate_active_approvers('Finance Manager', v_req.requester_id);
    IF v_alt_fin = 0 THEN
      RAISE EXCEPTION 'Self-approval blocked: Finance Managers cannot approve their own equipment request, and no alternate active Finance Manager is currently configured. An Administrator must assign or activate another Finance Manager.';
    END IF;
    RAISE EXCEPTION 'Self-approval blocked: Finance Managers cannot approve their own equipment request.';
  END IF;
  IF v_req.status <> 'Pending Finance Approval' THEN
    RAISE EXCEPTION 'Sequential workflow enforced: request % is currently % and requires Stock Controller verification before Finance approval.', v_req.request_ref, v_req.status::text;
  END IF;
  IF v_req.stock_verified_by IS NULL THEN
    RAISE EXCEPTION 'Stock Controller verification must be completed prior to Finance approval.';
  END IF;

  PERFORM tcems_private.enter_workflow_rpc('finance_approve_equipment_request');

  BEGIN
    UPDATE public.equipment_requests
    SET status = 'Pending MD Approval',
        finance_approved_by = v_actor.id,
        finance_approved_by_code = v_actor.employee_code,
        finance_approved_by_name = v_actor.full_name,
        finance_approved_by_designation = format('%s (%s)', v_actor.job_title, v_actor.role::text),
        finance_approved_at = now(),
        finance_approval_notes = trim(COALESCE(p_notes, ''))
    WHERE id = p_request_id
    RETURNING * INTO v_updated;

    INSERT INTO public.request_approval_history (
      request_id, approval_revision, action, from_status, to_status,
      actor_id, actor_employee_code, actor_name, actor_designation, actor_role, notes
    ) VALUES (
      v_updated.id,
      v_updated.approval_revision,
      'FINANCE_APPROVED',
      'Pending Finance Approval',
      'Pending MD Approval',
      v_actor.id,
      v_actor.employee_code,
      v_actor.full_name,
      v_actor.job_title,
      v_actor.role::text,
      COALESCE(NULLIF(trim(p_notes), ''), 'Commercial and budget alignment approved by Finance Manager.')
    );

    INSERT INTO public.audit_logs (
      actor_id, actor_email, actor_role, target_department_id, action, summary, previous_values, new_values
    ) VALUES (
      v_actor.id,
      v_actor.email,
      v_actor.role::text,
      v_updated.department_id,
      'EQUIPMENT_REQUEST_FINANCE_APPROVED',
      format('Finance Manager %s (%s) approved %s (rev #%s); routed to Managing Director.', v_actor.full_name, v_actor.employee_code, v_updated.request_ref, v_updated.approval_revision),
      jsonb_build_object('status', 'Pending Finance Approval'),
      jsonb_build_object('status', 'Pending MD Approval', 'request_ref', v_updated.request_ref, 'approval_revision', v_updated.approval_revision)
    );

    PERFORM tcems_private.notify_role_recipients(
      ARRAY['Managing Director']::public.tcems_role[],
      v_updated.requester_id,
      'FINANCE_APPROVED',
      format('MD Approval Needed: %s', v_updated.request_ref),
      format('Finance Manager %s approved %s for %s (%s). Ready for Managing Director final approval.', v_actor.full_name, v_updated.request_ref, v_updated.client_or_recipient, v_updated.department_code),
      v_updated.id,
      NULL
    );

    PERFORM tcems_private.notify_admin_if_sole_approver('Managing Director', v_updated, NULL);

    PERFORM tcems_private.notify_single_recipient(
      v_updated.requester_id,
      'FINANCE_APPROVED',
      format('Finance Approved: %s', v_updated.request_ref),
      format('Finance Manager %s approved your request. Now awaiting Managing Director sign-off.', v_actor.full_name),
      v_updated.id,
      NULL
    );

    PERFORM tcems_private.exit_workflow_rpc();
    RETURN v_updated;
  EXCEPTION
    WHEN OTHERS THEN
      PERFORM tcems_private.exit_workflow_rpc();
      RAISE;
  END;
END;
$$;

-- 8F. Managing Director Final Approval + Automatic Digital Gate Pass Generation
CREATE OR REPLACE FUNCTION public.md_approve_equipment_request(
  p_request_id uuid,
  p_notes text DEFAULT ''
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_actor public.employees;
  v_req public.equipment_requests;
  v_updated public.equipment_requests;
  v_gp public.digital_gate_passes;
  v_gp_seq bigint;
  v_gp_num text;
  v_qr_token text;
  v_alt_md integer;
BEGIN
  v_actor := tcems_private.assert_authenticated_employee_context();

  IF v_actor.role <> 'Managing Director' THEN
    RAISE EXCEPTION 'Permission denied: only Managing Directors can perform final MD approval.';
  END IF;
  IF p_request_id IS NULL THEN
    RAISE EXCEPTION 'Equipment request identifier is required.';
  END IF;

  SELECT * INTO v_req
  FROM public.equipment_requests
  WHERE id = p_request_id
  FOR UPDATE;

  IF v_req IS NULL THEN
    RAISE EXCEPTION 'Equipment request not found.';
  END IF;
  IF v_req.requester_id = v_actor.id THEN
    v_alt_md := tcems_private.count_alternate_active_approvers('Managing Director', v_req.requester_id);
    IF v_alt_md = 0 THEN
      RAISE EXCEPTION 'Self-approval blocked: Managing Directors cannot approve their own equipment request, and no alternate active Managing Director is currently configured. An Administrator must assign or activate another Managing Director.';
    END IF;
    RAISE EXCEPTION 'Self-approval blocked: Managing Directors cannot approve their own equipment request.';
  END IF;
  IF v_req.status <> 'Pending MD Approval' THEN
    RAISE EXCEPTION 'Sequential workflow enforced: Finance Manager must approve request % before Managing Director approval (current status: %).', v_req.request_ref, v_req.status::text;
  END IF;
  IF v_req.finance_approved_by IS NULL OR v_req.stock_verified_by IS NULL THEN
    RAISE EXCEPTION 'Both Stock Controller verification and Finance Manager approval are mandatory before Managing Director approval.';
  END IF;

  v_gp_seq := nextval('tcems_private.gate_pass_number_seq');
  v_gp_num := 'TC-GP-' || lpad(v_gp_seq::text, 6, '0');
  -- Opaque random token (contains zero PII, client details, serials, or authorization scope)
  v_qr_token := tcems_private.generate_opaque_gate_pass_token();

  PERFORM tcems_private.enter_workflow_rpc('md_approve_equipment_request');

  BEGIN
    UPDATE public.equipment_requests
    SET status = 'Awaiting Security Verification',
        md_approved_by = v_actor.id,
        md_approved_by_code = v_actor.employee_code,
        md_approved_by_name = v_actor.full_name,
        md_approved_by_designation = format('%s (%s)', v_actor.job_title, v_actor.role::text),
        md_approved_at = now(),
        md_approval_notes = trim(COALESCE(p_notes, ''))
    WHERE id = p_request_id
    RETURNING * INTO v_updated;

    INSERT INTO public.digital_gate_passes (
      gate_pass_number,
      request_id,
      request_ref,
      approval_revision,
      status,
      qr_verification_token,
      requester_id,
      requester_name,
      requester_employee_code,
      department_name,
      department_code,
      client_or_recipient,
      delivery_site,
      account_or_contract_ref,
      commercial_status,
      purpose,
      expected_return_date,
      stock_verified_by_name,
      stock_verified_by_designation,
      stock_verified_at,
      finance_approved_by_name,
      finance_approved_by_designation,
      finance_approved_at,
      md_approved_by_name,
      md_approved_by_designation,
      md_approved_at
    ) VALUES (
      v_gp_num,
      v_updated.id,
      v_updated.request_ref,
      v_updated.approval_revision,
      'Active',
      v_qr_token,
      v_updated.requester_id,
      v_updated.requester_name,
      v_updated.requester_employee_code,
      v_updated.department_name,
      v_updated.department_code,
      v_updated.client_or_recipient,
      v_updated.delivery_site,
      v_updated.account_or_contract_ref,
      v_updated.commercial_status,
      v_updated.purpose,
      v_updated.expected_return_date,
      v_updated.stock_verified_by_name,
      v_updated.stock_verified_by_designation,
      v_updated.stock_verified_at,
      v_updated.finance_approved_by_name,
      v_updated.finance_approved_by_designation,
      v_updated.finance_approved_at,
      v_updated.md_approved_by_name,
      v_updated.md_approved_by_designation,
      v_updated.md_approved_at
    )
    RETURNING * INTO v_gp;

    INSERT INTO public.request_approval_history (
      request_id, approval_revision, action, from_status, to_status,
      actor_id, actor_employee_code, actor_name, actor_designation, actor_role, notes
    ) VALUES (
      v_updated.id,
      v_updated.approval_revision,
      'MD_APPROVED_GATE_PASS_ISSUED',
      'Pending MD Approval',
      'Awaiting Security Verification',
      v_actor.id,
      v_actor.employee_code,
      v_actor.full_name,
      v_actor.job_title,
      v_actor.role::text,
      format('Final MD approval granted. Generated Digital Gate Pass %s for Security Exit Verification. %s', v_gp.gate_pass_number, trim(COALESCE(p_notes, '')))
    );

    INSERT INTO public.audit_logs (
      actor_id, actor_email, actor_role, target_department_id, action, summary, previous_values, new_values
    ) VALUES (
      v_actor.id,
      v_actor.email,
      v_actor.role::text,
      v_updated.department_id,
      'EQUIPMENT_REQUEST_MD_APPROVED',
      format('Managing Director %s (%s) approved %s (rev #%s).', v_actor.full_name, v_actor.employee_code, v_updated.request_ref, v_updated.approval_revision),
      jsonb_build_object('status', 'Pending MD Approval'),
      jsonb_build_object('status', 'Awaiting Security Verification', 'request_ref', v_updated.request_ref, 'approval_revision', v_updated.approval_revision)
    );

    INSERT INTO public.audit_logs (
      actor_id, actor_email, actor_role, target_department_id, action, summary, new_values
    ) VALUES (
      v_actor.id,
      v_actor.email,
      v_actor.role::text,
      v_updated.department_id,
      'GATE_PASS_GENERATED',
      format('Generated Digital Gate Pass %s for request %s (rev #%s).', v_gp.gate_pass_number, v_updated.request_ref, v_updated.approval_revision),
      jsonb_build_object('gate_pass_number', v_gp.gate_pass_number, 'request_ref', v_updated.request_ref, 'approval_revision', v_updated.approval_revision)
    );

    PERFORM tcems_private.notify_role_recipients(
      ARRAY['Security Officer']::public.tcems_role[],
      v_updated.requester_id,
      'MD_APPROVED_GATE_PASS',
      format('Gate Pass Ready: %s', v_gp.gate_pass_number),
      format('Gate Pass %s issued for %s (%s). Ready for physical count, serial check, and gate exit release.', v_gp.gate_pass_number, v_updated.request_ref, v_updated.client_or_recipient),
      v_updated.id,
      v_gp.id
    );

    PERFORM tcems_private.notify_admin_if_sole_approver('Security Officer', v_updated, v_gp.id);

    PERFORM tcems_private.notify_single_recipient(
      v_updated.requester_id,
      'MD_APPROVED_GATE_PASS',
      format('Approved · Gate Pass %s Issued', v_gp.gate_pass_number),
      format('Managing Director %s approved %s. Gate Pass %s is ready for Security gate exit verification.', v_actor.full_name, v_updated.request_ref, v_gp.gate_pass_number),
      v_updated.id,
      v_gp.id
    );

    PERFORM tcems_private.exit_workflow_rpc();
    RETURN jsonb_build_object('request', to_jsonb(v_updated), 'gate_pass', to_jsonb(v_gp));
  EXCEPTION
    WHEN OTHERS THEN
      PERFORM tcems_private.exit_workflow_rpc();
      RAISE;
  END;
END;
$$;

-- 8G. Reject Request (with Mandatory Reason + Automatic Reservation Release)
CREATE OR REPLACE FUNCTION public.reject_equipment_request(
  p_request_id uuid,
  p_reason text
)
RETURNS public.equipment_requests
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_actor public.employees;
  v_req public.equipment_requests;
  v_updated public.equipment_requests;
  v_released_count integer;
  v_clean_reason text;
BEGIN
  v_actor := tcems_private.assert_authenticated_employee_context();
  v_clean_reason := trim(COALESCE(p_reason, ''));

  IF p_request_id IS NULL THEN
    RAISE EXCEPTION 'Equipment request identifier is required.';
  END IF;
  IF length(v_clean_reason) < 3 THEN
    RAISE EXCEPTION 'A rejection reason (minimum 3 characters) is required.';
  END IF;

  SELECT * INTO v_req
  FROM public.equipment_requests
  WHERE id = p_request_id
  FOR UPDATE;

  IF v_req IS NULL THEN
    RAISE EXCEPTION 'Equipment request not found.';
  END IF;
  IF v_req.requester_id = v_actor.id THEN
    RAISE EXCEPTION 'Self-action blocked: use Cancel instead of Reject on your own request.';
  END IF;

  IF NOT (
    (v_req.status = 'Pending Stock Verification' AND v_actor.role = 'Stock Controller')
    OR (v_req.status = 'Pending Finance Approval' AND v_actor.role = 'Finance Manager')
    OR (v_req.status = 'Pending MD Approval' AND v_actor.role = 'Managing Director')
    OR (v_req.status = 'Awaiting Security Verification' AND v_actor.role = 'Security Officer')
  ) THEN
    RAISE EXCEPTION 'Permission denied: % cannot reject request % while in status %.', v_actor.role::text, v_req.request_ref, v_req.status::text;
  END IF;

  PERFORM tcems_private.enter_workflow_rpc('reject_equipment_request');

  BEGIN
    v_released_count := tcems_private.release_request_reservations(
      p_request_id,
      v_req.request_ref,
      format('Rejected by %s: %s', v_actor.role::text, v_clean_reason),
      v_actor.id,
      false
    );

    UPDATE public.equipment_requests
    SET status = 'Rejected',
        rejected_by = v_actor.id,
        rejected_by_name = v_actor.full_name,
        rejected_by_designation = format('%s (%s)', v_actor.job_title, v_actor.role::text),
        rejected_at = now(),
        rejection_reason = v_clean_reason
    WHERE id = p_request_id
    RETURNING * INTO v_updated;

    INSERT INTO public.request_approval_history (
      request_id, approval_revision, action, from_status, to_status,
      actor_id, actor_employee_code, actor_name, actor_designation, actor_role, notes
    ) VALUES (
      v_updated.id,
      v_updated.approval_revision,
      'REQUEST_REJECTED',
      v_req.status,
      'Rejected',
      v_actor.id,
      v_actor.employee_code,
      v_actor.full_name,
      v_actor.job_title,
      v_actor.role::text,
      format('Rejected: %s (released %s stock allocation(s)).', v_clean_reason, v_released_count)
    );

    INSERT INTO public.audit_logs (
      actor_id, actor_email, actor_role, target_department_id, action, summary, previous_values, new_values
    ) VALUES (
      v_actor.id,
      v_actor.email,
      v_actor.role::text,
      v_updated.department_id,
      'EQUIPMENT_REQUEST_REJECTED',
      format('%s (%s) rejected %s at stage %s: %s', v_actor.full_name, v_actor.role::text, v_updated.request_ref, v_req.status::text, v_clean_reason),
      jsonb_build_object('status', v_req.status::text),
      jsonb_build_object('status', 'Rejected', 'rejection_reason', v_clean_reason, 'released_allocations', v_released_count)
    );

    PERFORM tcems_private.notify_single_recipient(
      v_updated.requester_id,
      'REQUEST_REJECTED',
      format('Request Rejected: %s', v_updated.request_ref),
      format('Rejected by %s (%s): %s', v_actor.full_name, v_actor.role::text, v_clean_reason),
      v_updated.id,
      NULL
    );

    IF v_released_count > 0 AND v_actor.role <> 'Stock Controller' THEN
      PERFORM tcems_private.notify_role_recipients(
        ARRAY['Stock Controller']::public.tcems_role[],
        v_actor.id,
        'REQUEST_REJECTED',
        format('Reservations Released: %s', v_updated.request_ref),
        format('Request %s was rejected by %s; %s reserved stock allocation(s) automatically returned to Available.', v_updated.request_ref, v_actor.role::text, v_released_count),
        v_updated.id,
        NULL
      );
    END IF;

    PERFORM tcems_private.exit_workflow_rpc();
    RETURN v_updated;
  EXCEPTION
    WHEN OTHERS THEN
      PERFORM tcems_private.exit_workflow_rpc();
      RAISE;
  END;
END;
$$;

-- 8H. Cancel Request (Requester or Administrator + Automatic Reservation Release)
CREATE OR REPLACE FUNCTION public.cancel_equipment_request(
  p_request_id uuid,
  p_reason text DEFAULT 'Cancelled by requester'
)
RETURNS public.equipment_requests
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_actor public.employees;
  v_req public.equipment_requests;
  v_updated public.equipment_requests;
  v_released_count integer;
  v_clean_reason text;
BEGIN
  v_actor := tcems_private.assert_authenticated_employee_context();
  v_clean_reason := COALESCE(NULLIF(trim(p_reason), ''), 'Cancelled by requester');

  IF p_request_id IS NULL THEN
    RAISE EXCEPTION 'Equipment request identifier is required.';
  END IF;

  SELECT * INTO v_req
  FROM public.equipment_requests
  WHERE id = p_request_id
  FOR UPDATE;

  IF v_req IS NULL THEN
    RAISE EXCEPTION 'Equipment request not found.';
  END IF;
  IF v_req.requester_id <> v_actor.id AND v_actor.role <> 'Administrator' THEN
    RAISE EXCEPTION 'Permission denied: only the requester or an Administrator can cancel this request.';
  END IF;
  IF v_req.status IN ('Released', 'Rejected', 'Cancelled') THEN
    RAISE EXCEPTION 'Request % is already terminal (%).', v_req.request_ref, v_req.status::text;
  END IF;

  PERFORM tcems_private.enter_workflow_rpc('cancel_equipment_request');

  BEGIN
    v_released_count := tcems_private.release_request_reservations(
      p_request_id,
      v_req.request_ref,
      format('Cancelled: %s', v_clean_reason),
      v_actor.id,
      false
    );

    UPDATE public.equipment_requests
    SET status = 'Cancelled',
        cancelled_by = v_actor.id,
        cancelled_by_name = v_actor.full_name,
        cancelled_at = now(),
        cancellation_reason = v_clean_reason
    WHERE id = p_request_id
    RETURNING * INTO v_updated;

    INSERT INTO public.request_approval_history (
      request_id, approval_revision, action, from_status, to_status,
      actor_id, actor_employee_code, actor_name, actor_designation, actor_role, notes
    ) VALUES (
      v_updated.id,
      v_updated.approval_revision,
      'REQUEST_CANCELLED',
      v_req.status,
      'Cancelled',
      v_actor.id,
      v_actor.employee_code,
      v_actor.full_name,
      v_actor.job_title,
      v_actor.role::text,
      format('Cancelled (%s); %s stock allocation(s) released back to Available.', v_clean_reason, v_released_count)
    );

    INSERT INTO public.audit_logs (
      actor_id, actor_email, actor_role, target_department_id, action, summary, previous_values, new_values
    ) VALUES (
      v_actor.id,
      v_actor.email,
      v_actor.role::text,
      v_updated.department_id,
      'EQUIPMENT_REQUEST_CANCELLED',
      format('%s cancelled equipment request %s (%s).', v_actor.full_name, v_updated.request_ref, v_clean_reason),
      jsonb_build_object('status', v_req.status::text),
      jsonb_build_object('status', 'Cancelled', 'released_allocations', v_released_count)
    );

    IF v_released_count > 0 THEN
      PERFORM tcems_private.notify_role_recipients(
        ARRAY['Stock Controller']::public.tcems_role[],
        v_actor.id,
        'REQUEST_CANCELLED',
        format('Cancelled · Stock Released: %s', v_updated.request_ref),
        format('%s cancelled %s; %s reserved stock allocation(s) returned to Available.', v_actor.full_name, v_updated.request_ref, v_released_count),
        v_updated.id,
        NULL
      );
    END IF;

    PERFORM tcems_private.exit_workflow_rpc();
    RETURN v_updated;
  EXCEPTION
    WHEN OTHERS THEN
      PERFORM tcems_private.exit_workflow_rpc();
      RAISE;
  END;
END;
$$;

-- 8I. Security Exit Verification & Atomic Reserved -> Released Inventory Transition
--     Uses global canonical lock order:
--     equipment_requests -> digital_gate_passes -> equipment_request_lines ->
--     equipment_request_allocations -> equipment_items
--     Stores masked collector ID in gate_pass_verifications & full collector ID only
--     in Security/Admin-restricted public.security_collector_id_records.
CREATE OR REPLACE FUNCTION public.verify_gate_pass_exit(
  p_gate_pass_id uuid,
  p_collector_name text,
  p_collector_id_number text,
  p_vehicle_registration text,
  p_verified_allocations jsonb,
  p_collector_confirmed boolean,
  p_security_confirmed boolean,
  p_notes text DEFAULT ''
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_actor public.employees;
  v_req_id uuid;
  v_gp public.digital_gate_passes;
  v_req public.equipment_requests;
  v_updated_gp public.digital_gate_passes;
  v_updated_req public.equipment_requests;
  v_verification public.gate_pass_verifications;
  v_alloc public.equipment_request_allocations;
  v_ver_entry jsonb;
  v_ver_alloc_id uuid;
  v_seen_ver_ids uuid[] := ARRAY[]::uuid[];
  v_ver_qty integer;
  v_expected_total integer := 0;
  v_verified_total integer := 0;
  v_match_found boolean;
  v_exited_at timestamptz := now();
  v_clean_collector_id text;
  v_masked_collector_id text;
  v_item_ids uuid[];
  v_alt_sec integer;
  v_reserved_alloc_count integer := 0;
  v_sanitized_allocations jsonb := '[]'::jsonb;
  v_serial_verified boolean;
BEGIN
  v_actor := tcems_private.assert_authenticated_employee_context();

  IF v_actor.role <> 'Security Officer' THEN
    RAISE EXCEPTION 'Permission denied: only Security Officers can confirm physical gate exit release.';
  END IF;
  IF p_gate_pass_id IS NULL THEN
    RAISE EXCEPTION 'Digital Gate Pass identifier is required.';
  END IF;
  IF length(trim(COALESCE(p_collector_name, ''))) < 2 THEN
    RAISE EXCEPTION 'Collector full name is required.';
  END IF;

  v_clean_collector_id := upper(trim(COALESCE(p_collector_id_number, '')));
  IF length(v_clean_collector_id) < 2 THEN
    RAISE EXCEPTION 'Collector employee or national ID number is required.';
  END IF;
  v_masked_collector_id := tcems_private.mask_collector_id(v_clean_collector_id);

  IF length(trim(COALESCE(p_vehicle_registration, ''))) < 2 THEN
    RAISE EXCEPTION 'Vehicle registration is required.';
  END IF;
  IF p_collector_confirmed IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'Collector confirmation is required before releasing equipment.';
  END IF;
  IF p_security_confirmed IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'Security Officer confirmation is required before releasing equipment.';
  END IF;
  IF p_verified_allocations IS NULL
     OR jsonb_typeof(p_verified_allocations) IS DISTINCT FROM 'array'
     OR jsonb_array_length(p_verified_allocations) = 0 THEN
    RAISE EXCEPTION 'Physical count and serial verification checklist for allocated items is required.';
  END IF;

  -- Validate shape and uniqueness of verification checklist entries before locking
  FOR v_ver_entry IN SELECT * FROM jsonb_array_elements(p_verified_allocations)
  LOOP
    IF jsonb_typeof(v_ver_entry) IS DISTINCT FROM 'object' THEN
      RAISE EXCEPTION 'Each verified allocation entry must be a valid JSON object.';
    END IF;
    IF COALESCE(v_ver_entry->>'allocation_id', '') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$' THEN
      RAISE EXCEPTION 'Verification entry contains an invalid allocation_id.';
    END IF;
    IF COALESCE(v_ver_entry->>'verified_quantity', '') !~ '^[0-9]+$' THEN
      RAISE EXCEPTION 'Verified quantity must be a positive integer.';
    END IF;
    v_ver_alloc_id := (v_ver_entry->>'allocation_id')::uuid;
    IF v_ver_alloc_id = ANY(v_seen_ver_ids) THEN
      RAISE EXCEPTION 'Duplicate allocation_id in Security verification checklist.';
    END IF;
    v_seen_ver_ids := array_append(v_seen_ver_ids, v_ver_alloc_id);
  END LOOP;

  -- Lookup parent request_id first (unlocked) so we can acquire locks in global canonical order
  SELECT request_id INTO v_req_id
  FROM public.digital_gate_passes
  WHERE id = p_gate_pass_id;

  IF v_req_id IS NULL THEN
    RAISE EXCEPTION 'Digital Gate Pass not found.';
  END IF;

  -- Canonical Lock Step 1: equipment_requests
  SELECT * INTO v_req
  FROM public.equipment_requests
  WHERE id = v_req_id
  FOR UPDATE;

  IF v_req IS NULL THEN
    RAISE EXCEPTION 'Linked equipment request not found.';
  END IF;

  -- Canonical Lock Step 2: digital_gate_passes
  SELECT * INTO v_gp
  FROM public.digital_gate_passes
  WHERE id = p_gate_pass_id
  FOR UPDATE;

  IF v_gp IS NULL OR v_gp.request_id <> v_req.id THEN
    RAISE EXCEPTION 'Digital Gate Pass not found.';
  END IF;
  IF v_gp.status <> 'Active' THEN
    RAISE EXCEPTION 'Duplicate gate pass blocked: Gate Pass % is already % and cannot be reused.', v_gp.gate_pass_number, v_gp.status::text;
  END IF;
  IF v_req.requester_id = v_actor.id THEN
    v_alt_sec := tcems_private.count_alternate_active_approvers('Security Officer', v_req.requester_id);
    IF v_alt_sec = 0 THEN
      RAISE EXCEPTION 'Self-verification blocked: a Security Officer cannot release their own equipment request, and no alternate active Security Officer is currently configured. An Administrator must assign or activate another Security Officer.';
    END IF;
    RAISE EXCEPTION 'Self-verification blocked: a Security Officer cannot release their own equipment request.';
  END IF;
  IF v_req.status <> 'Awaiting Security Verification' THEN
    RAISE EXCEPTION 'Request % is currently % and not eligible for Security exit release.', v_req.request_ref, v_req.status::text;
  END IF;
  IF v_gp.approval_revision <> v_req.approval_revision THEN
    RAISE EXCEPTION 'Gate Pass % revision mismatch with request %.', v_gp.gate_pass_number, v_req.request_ref;
  END IF;
  IF v_req.stock_verified_by IS NULL OR v_req.finance_approved_by IS NULL OR v_req.md_approved_by IS NULL THEN
    RAISE EXCEPTION 'All prior approvals (Stock Controller, Finance Manager, Managing Director) must be recorded before gate exit.';
  END IF;
  IF EXISTS (SELECT 1 FROM public.gate_pass_verifications WHERE gate_pass_id = v_gp.id) THEN
    RAISE EXCEPTION 'Duplicate release blocked: Gate Pass % already has a completed exit verification record.', v_gp.gate_pass_number;
  END IF;

  PERFORM tcems_private.enter_workflow_rpc('verify_gate_pass_exit');

  BEGIN
    -- Canonical Lock Step 3: equipment_request_lines
    PERFORM id
    FROM public.equipment_request_lines
    WHERE request_id = v_req.id
      AND approval_revision = v_gp.approval_revision
    ORDER BY id ASC
    FOR UPDATE;

    -- Canonical Lock Step 4: equipment_request_allocations (sorted by equipment_item_id, id)
    PERFORM id
    FROM public.equipment_request_allocations
    WHERE request_id = v_req.id
      AND approval_revision = v_gp.approval_revision
      AND allocation_status = 'Reserved'
    ORDER BY equipment_item_id ASC, id ASC
    FOR UPDATE;

    -- Canonical Lock Step 5: pre-lock distinct equipment_items in ascending id order
    SELECT ARRAY(
      SELECT DISTINCT equipment_item_id
      FROM public.equipment_request_allocations
      WHERE request_id = v_req.id
        AND approval_revision = v_gp.approval_revision
        AND allocation_status = 'Reserved'
      ORDER BY equipment_item_id ASC
    ) INTO v_item_ids;

    IF v_item_ids IS NOT NULL AND array_length(v_item_ids, 1) > 0 THEN
      PERFORM id
      FROM public.equipment_items
      WHERE id = ANY(v_item_ids)
      ORDER BY id ASC
      FOR UPDATE;
    END IF;

    -- Verify physical count & serial confirmation for every reserved allocation and transition Reserved -> Released
    FOR v_alloc IN
      SELECT *
      FROM public.equipment_request_allocations
      WHERE request_id = v_req.id
        AND approval_revision = v_gp.approval_revision
        AND allocation_status = 'Reserved'
      ORDER BY equipment_item_id ASC, id ASC
    LOOP
      v_reserved_alloc_count := v_reserved_alloc_count + 1;
      v_expected_total := v_expected_total + v_alloc.allocated_quantity;
      v_match_found := false;

      FOR v_ver_entry IN SELECT * FROM jsonb_array_elements(p_verified_allocations)
      LOOP
        IF (v_ver_entry->>'allocation_id')::uuid = v_alloc.id THEN
          v_match_found := true;
          v_ver_qty := (v_ver_entry->>'verified_quantity')::integer;
          IF jsonb_typeof(v_ver_entry->'physical_verified') IS DISTINCT FROM 'boolean'
             OR (v_ver_entry->>'physical_verified')::boolean IS DISTINCT FROM true THEN
            RAISE EXCEPTION 'Physical verification check missing for % (%).', v_alloc.asset_id, v_alloc.equipment_name;
          END IF;
          IF v_alloc.tracking_mode = 'serialized'
             AND (jsonb_typeof(v_ver_entry->'serial_verified') IS DISTINCT FROM 'boolean'
                  OR (v_ver_entry->>'serial_verified')::boolean IS DISTINCT FROM true) THEN
            RAISE EXCEPTION 'Serial number verification check missing for serialized asset %.', v_alloc.asset_id;
          END IF;
          IF v_ver_qty <> v_alloc.allocated_quantity THEN
            RAISE EXCEPTION 'Physical count mismatch on %: expected % unit(s), verified %.', v_alloc.asset_id, v_alloc.allocated_quantity, v_ver_qty;
          END IF;
          v_verified_total := v_verified_total + v_ver_qty;
          v_serial_verified := CASE
            WHEN v_alloc.tracking_mode = 'serialized' THEN true
            WHEN jsonb_typeof(v_ver_entry->'serial_verified') = 'boolean' THEN (v_ver_entry->>'serial_verified')::boolean
            ELSE false
          END;
          v_sanitized_allocations := v_sanitized_allocations || jsonb_build_array(
            jsonb_build_object(
              'allocation_id', v_alloc.id,
              'verified_quantity', v_ver_qty,
              'physical_verified', true,
              'serial_verified', v_serial_verified
            )
          );
        END IF;
      END LOOP;

      IF NOT v_match_found THEN
        RAISE EXCEPTION 'Allocated asset % is missing from Security physical verification.', v_alloc.asset_id;
      END IF;

      IF v_alloc.tracking_mode = 'serialized' THEN
        PERFORM tcems_private.transition_serialized_stock_workflow(
          v_alloc.equipment_item_id,
          'Reserved',
          'Released',
          'REQUEST_RELEASED',
          format('%s / %s — Released at Security gate to %s (%s)', v_req.request_ref, v_gp.gate_pass_number, trim(p_collector_name), upper(trim(p_vehicle_registration))),
          v_actor.id
        );
      ELSE
        PERFORM tcems_private.transition_quantity_stock_allocation(
          v_alloc.equipment_item_id,
          'Reserved',
          'Released',
          v_alloc.allocated_quantity,
          NULL,
          format('%s / %s — Released %s unit(s) at Security gate to %s', v_req.request_ref, v_gp.gate_pass_number, v_alloc.allocated_quantity, trim(p_collector_name)),
          v_actor.id
        );
      END IF;

      UPDATE public.equipment_request_allocations
      SET allocation_status = 'Released',
          released_at = v_exited_at
      WHERE id = v_alloc.id;
    END LOOP;

    IF v_reserved_alloc_count = 0 OR v_reserved_alloc_count <> array_length(v_seen_ver_ids, 1) THEN
      RAISE EXCEPTION 'Security verification checklist does not match the active reserved allocations for this Gate Pass.';
    END IF;
    IF v_expected_total = 0 OR v_verified_total <> v_expected_total THEN
      RAISE EXCEPTION 'Physical equipment count mismatch (verified %, expected %).', v_verified_total, v_expected_total;
    END IF;

    INSERT INTO public.gate_pass_verifications (
      gate_pass_id,
      request_id,
      collector_name,
      collector_id_number,
      vehicle_registration,
      verified_total_units,
      physical_count_verified,
      serial_verification_completed,
      collector_confirmed,
      security_confirmed,
      verified_allocations,
      verification_notes,
      security_officer_id,
      security_officer_code,
      security_officer_name,
      security_officer_designation,
      exited_at
    ) VALUES (
      v_gp.id,
      v_req.id,
      trim(p_collector_name),
      v_masked_collector_id,
      upper(trim(p_vehicle_registration)),
      v_verified_total,
      true,
      true,
      true,
      true,
      v_sanitized_allocations,
      trim(COALESCE(p_notes, '')),
      v_actor.id,
      v_actor.employee_code,
      v_actor.full_name,
      format('%s (%s)', v_actor.job_title, v_actor.role::text),
      v_exited_at
    )
    RETURNING * INTO v_verification;

    -- Store full collector ID exclusively in Security/Admin-restricted table
    INSERT INTO public.security_collector_id_records (
      verification_id,
      gate_pass_id,
      request_id,
      collector_id_number
    ) VALUES (
      v_verification.id,
      v_gp.id,
      v_req.id,
      v_clean_collector_id
    );

    UPDATE public.digital_gate_passes
    SET status = 'Used',
        used_at = v_exited_at,
        used_by = v_actor.id
    WHERE id = v_gp.id
    RETURNING * INTO v_updated_gp;

    UPDATE public.equipment_requests
    SET status = 'Released',
        security_verified_by = v_actor.id,
        security_verified_by_code = v_actor.employee_code,
        security_verified_by_name = v_actor.full_name,
        security_verified_by_designation = format('%s (%s)', v_actor.job_title, v_actor.role::text),
        released_at = v_exited_at
    WHERE id = v_req.id
    RETURNING * INTO v_updated_req;

    -- Never store full national/collector ID numbers in general approval history, audit logs, or notifications
    INSERT INTO public.request_approval_history (
      request_id, approval_revision, action, from_status, to_status,
      actor_id, actor_employee_code, actor_name, actor_designation, actor_role, notes
    ) VALUES (
      v_updated_req.id,
      v_updated_req.approval_revision,
      'SECURITY_EXIT_RELEASED',
      'Awaiting Security Verification',
      'Released',
      v_actor.id,
      v_actor.employee_code,
      v_actor.full_name,
      v_actor.job_title,
      v_actor.role::text,
      format('Gate Pass %s verified. %s unit(s) collected by %s (ID %s, Vehicle %s).', v_updated_gp.gate_pass_number, v_verified_total, trim(p_collector_name), v_masked_collector_id, upper(trim(p_vehicle_registration)))
    );

    INSERT INTO public.audit_logs (
      actor_id, actor_email, actor_role, target_department_id, action, summary, previous_values, new_values
    ) VALUES (
      v_actor.id,
      v_actor.email,
      v_actor.role::text,
      v_updated_req.department_id,
      'GATE_PASS_EXIT_VERIFIED',
      format('Security Officer %s (%s) verified Gate Pass %s and released %s unit(s) for %s.', v_actor.full_name, v_actor.employee_code, v_updated_gp.gate_pass_number, v_verified_total, v_updated_req.request_ref),
      jsonb_build_object('status', 'Awaiting Security Verification', 'gate_pass_status', 'Active'),
      jsonb_build_object(
        'status', 'Released',
        'gate_pass_status', 'Used',
        'gate_pass_number', v_updated_gp.gate_pass_number,
        'collector_name', trim(p_collector_name),
        'collector_id_masked', v_masked_collector_id,
        'vehicle_registration', upper(trim(p_vehicle_registration)),
        'verified_total_units', v_verified_total
      )
    );

    PERFORM tcems_private.notify_single_recipient(
      v_updated_req.requester_id,
      'EQUIPMENT_RELEASED',
      format('Equipment Released: %s', v_updated_req.request_ref),
      format('Gate Pass %s cleared by Security (%s). Collected by %s (Vehicle %s).', v_updated_gp.gate_pass_number, v_actor.full_name, trim(p_collector_name), upper(trim(p_vehicle_registration))),
      v_updated_req.id,
      v_updated_gp.id
    );

    PERFORM tcems_private.notify_role_recipients(
      ARRAY['Stock Controller']::public.tcems_role[],
      v_actor.id,
      'EQUIPMENT_RELEASED',
      format('Stock Released at Gate: %s', v_updated_gp.gate_pass_number),
      format('%s unit(s) for %s moved from Reserved to Released at Security checkpoint.', v_verified_total, v_updated_req.request_ref),
      v_updated_req.id,
      v_updated_gp.id
    );

    PERFORM tcems_private.exit_workflow_rpc();
    RETURN jsonb_build_object(
      'request', to_jsonb(v_updated_req),
      'gate_pass', to_jsonb(v_updated_gp),
      'verification', to_jsonb(v_verification)
    );
  EXCEPTION
    WHEN OTHERS THEN
      PERFORM tcems_private.exit_workflow_rpc();
      RAISE;
  END;
END;
$$;

-- 8J. Read-Only Approver Readiness / Deadlock Detection Helper (no self-approval bypass)
CREATE OR REPLACE FUNCTION public.get_request_approver_readiness(
  p_request_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_actor public.employees;
  v_req public.equipment_requests;
  v_required_role public.tcems_role;
  v_alt_count integer := 0;
  v_self_held boolean := false;
  v_requester_name text;
  v_warning text := NULL;
BEGIN
  v_actor := tcems_private.assert_authenticated_employee_context();

  IF p_request_id IS NULL THEN
    RAISE EXCEPTION 'Equipment request identifier is required.';
  END IF;

  SELECT * INTO v_req
  FROM public.equipment_requests
  WHERE id = p_request_id;

  IF v_req IS NULL THEN
    RAISE EXCEPTION 'Equipment request not found.';
  END IF;

  IF v_req.requester_id <> v_actor.id AND NOT tcems_private.is_request_workflow_reader() THEN
    RAISE EXCEPTION 'Access denied: you are not authorized to inspect approver readiness for this request.';
  END IF;

  v_required_role := CASE v_req.status
    WHEN 'Pending Stock Verification' THEN 'Stock Controller'::public.tcems_role
    WHEN 'Pending Finance Approval' THEN 'Finance Manager'::public.tcems_role
    WHEN 'Pending MD Approval' THEN 'Managing Director'::public.tcems_role
    WHEN 'Awaiting Security Verification' THEN 'Security Officer'::public.tcems_role
    ELSE NULL
  END;

  IF v_required_role IS NULL THEN
    RETURN jsonb_build_object(
      'request_id', v_req.id,
      'status', v_req.status::text,
      'required_role', NULL,
      'requester_holds_required_role', false,
      'alternate_approver_count', 0,
      'alternate_approver_available', true,
      'deadlock_warning', NULL
    );
  END IF;

  -- Evaluate live employee record rather than historical submission snapshot
  SELECT COALESCE(e.status = 'active' AND e.role = v_required_role, false),
         COALESCE(e.full_name, v_req.requester_name)
  INTO v_self_held, v_requester_name
  FROM public.employees e
  WHERE e.id = v_req.requester_id;

  v_self_held := COALESCE(v_self_held, false);
  v_requester_name := COALESCE(v_requester_name, v_req.requester_name);
  v_alt_count := tcems_private.count_alternate_active_approvers(v_required_role, v_req.requester_id);

  IF v_alt_count = 0 THEN
    IF v_self_held THEN
      v_warning := format(
        'Self-approval is disabled and %s is currently the only active %s. An Administrator must assign or activate an alternate %s before this stage can be completed.',
        v_requester_name,
        v_required_role::text,
        v_required_role::text
      );
    ELSE
      v_warning := format(
        'No active %s is currently available to review this stage. An Administrator must assign or activate a %s.',
        v_required_role::text,
        v_required_role::text
      );
    END IF;
  END IF;

  RETURN jsonb_build_object(
    'request_id', v_req.id,
    'status', v_req.status::text,
    'required_role', v_required_role::text,
    'requester_holds_required_role', v_self_held,
    'alternate_approver_count', v_alt_count,
    'alternate_approver_available', (v_alt_count > 0),
    'deadlock_warning', v_warning
  );
END;
$$;

-- 9. Row Level Security Policies (Strict Least Privilege; No Permissive FOR ALL)
ALTER TABLE public.equipment_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.equipment_request_lines ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.equipment_request_allocations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.request_approval_history ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.digital_gate_passes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.gate_pass_verifications ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.security_collector_id_records ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.notifications ENABLE ROW LEVEL SECURITY;

-- Equipment Requests: Active employees read own requests OR workflow/oversight roles; direct writes blocked per operation
DROP POLICY IF EXISTS "Authorized users read equipment requests" ON public.equipment_requests;
CREATE POLICY "Authorized users read equipment requests"
  ON public.equipment_requests
  FOR SELECT
  TO authenticated
  USING (
    tcems_private.is_active_employee()
    AND (requester_id = auth.uid() OR tcems_private.is_request_workflow_reader())
  );

DROP POLICY IF EXISTS "Block direct writes to equipment requests" ON public.equipment_requests;
DROP POLICY IF EXISTS "Block direct inserts to equipment requests" ON public.equipment_requests;
CREATE POLICY "Block direct inserts to equipment requests"
  ON public.equipment_requests
  FOR INSERT
  TO authenticated
  WITH CHECK (false);

DROP POLICY IF EXISTS "Block direct updates to equipment requests" ON public.equipment_requests;
CREATE POLICY "Block direct updates to equipment requests"
  ON public.equipment_requests
  FOR UPDATE
  TO authenticated
  USING (false)
  WITH CHECK (false);

DROP POLICY IF EXISTS "Block direct deletes to equipment requests" ON public.equipment_requests;
CREATE POLICY "Block direct deletes to equipment requests"
  ON public.equipment_requests
  FOR DELETE
  TO authenticated
  USING (false);

-- Request Lines
DROP POLICY IF EXISTS "Authorized users read request lines" ON public.equipment_request_lines;
CREATE POLICY "Authorized users read request lines"
  ON public.equipment_request_lines
  FOR SELECT
  TO authenticated
  USING (
    tcems_private.is_active_employee()
    AND EXISTS (
      SELECT 1 FROM public.equipment_requests r
      WHERE r.id = request_id
        AND (r.requester_id = auth.uid() OR tcems_private.is_request_workflow_reader())
    )
  );

DROP POLICY IF EXISTS "Block direct inserts to request lines" ON public.equipment_request_lines;
CREATE POLICY "Block direct inserts to request lines"
  ON public.equipment_request_lines
  FOR INSERT
  TO authenticated
  WITH CHECK (false);

DROP POLICY IF EXISTS "Block direct updates to request lines" ON public.equipment_request_lines;
CREATE POLICY "Block direct updates to request lines"
  ON public.equipment_request_lines
  FOR UPDATE
  TO authenticated
  USING (false)
  WITH CHECK (false);

DROP POLICY IF EXISTS "Block direct deletes to request lines" ON public.equipment_request_lines;
CREATE POLICY "Block direct deletes to request lines"
  ON public.equipment_request_lines
  FOR DELETE
  TO authenticated
  USING (false);

-- Request Allocations
DROP POLICY IF EXISTS "Authorized users read request allocations" ON public.equipment_request_allocations;
CREATE POLICY "Authorized users read request allocations"
  ON public.equipment_request_allocations
  FOR SELECT
  TO authenticated
  USING (
    tcems_private.is_active_employee()
    AND EXISTS (
      SELECT 1 FROM public.equipment_requests r
      WHERE r.id = request_id
        AND (r.requester_id = auth.uid() OR tcems_private.is_request_workflow_reader())
    )
  );

DROP POLICY IF EXISTS "Block direct inserts to request allocations" ON public.equipment_request_allocations;
CREATE POLICY "Block direct inserts to request allocations"
  ON public.equipment_request_allocations
  FOR INSERT
  TO authenticated
  WITH CHECK (false);

DROP POLICY IF EXISTS "Block direct updates to request allocations" ON public.equipment_request_allocations;
CREATE POLICY "Block direct updates to request allocations"
  ON public.equipment_request_allocations
  FOR UPDATE
  TO authenticated
  USING (false)
  WITH CHECK (false);

DROP POLICY IF EXISTS "Block direct deletes to request allocations" ON public.equipment_request_allocations;
CREATE POLICY "Block direct deletes to request allocations"
  ON public.equipment_request_allocations
  FOR DELETE
  TO authenticated
  USING (false);

-- Approval History
DROP POLICY IF EXISTS "Authorized users read approval history" ON public.request_approval_history;
CREATE POLICY "Authorized users read approval history"
  ON public.request_approval_history
  FOR SELECT
  TO authenticated
  USING (
    tcems_private.is_active_employee()
    AND EXISTS (
      SELECT 1 FROM public.equipment_requests r
      WHERE r.id = request_id
        AND (r.requester_id = auth.uid() OR tcems_private.is_request_workflow_reader())
    )
  );

DROP POLICY IF EXISTS "Block direct inserts to approval history" ON public.request_approval_history;
CREATE POLICY "Block direct inserts to approval history"
  ON public.request_approval_history
  FOR INSERT
  TO authenticated
  WITH CHECK (false);

DROP POLICY IF EXISTS "Block direct updates to approval history" ON public.request_approval_history;
CREATE POLICY "Block direct updates to approval history"
  ON public.request_approval_history
  FOR UPDATE
  TO authenticated
  USING (false)
  WITH CHECK (false);

DROP POLICY IF EXISTS "Block direct deletes to approval history" ON public.request_approval_history;
CREATE POLICY "Block direct deletes to approval history"
  ON public.request_approval_history
  FOR DELETE
  TO authenticated
  USING (false);

-- Digital Gate Passes
DROP POLICY IF EXISTS "Authorized users read digital gate passes" ON public.digital_gate_passes;
CREATE POLICY "Authorized users read digital gate passes"
  ON public.digital_gate_passes
  FOR SELECT
  TO authenticated
  USING (
    tcems_private.is_active_employee()
    AND (requester_id = auth.uid() OR tcems_private.is_request_workflow_reader())
  );

DROP POLICY IF EXISTS "Block direct inserts to digital gate passes" ON public.digital_gate_passes;
CREATE POLICY "Block direct inserts to digital gate passes"
  ON public.digital_gate_passes
  FOR INSERT
  TO authenticated
  WITH CHECK (false);

DROP POLICY IF EXISTS "Block direct updates to digital gate passes" ON public.digital_gate_passes;
CREATE POLICY "Block direct updates to digital gate passes"
  ON public.digital_gate_passes
  FOR UPDATE
  TO authenticated
  USING (false)
  WITH CHECK (false);

DROP POLICY IF EXISTS "Block direct deletes to digital gate passes" ON public.digital_gate_passes;
CREATE POLICY "Block direct deletes to digital gate passes"
  ON public.digital_gate_passes
  FOR DELETE
  TO authenticated
  USING (false);

-- Gate Pass Verifications (stores masked collector_id_number for general workflow visibility)
DROP POLICY IF EXISTS "Authorized users read gate pass verifications" ON public.gate_pass_verifications;
CREATE POLICY "Authorized users read gate pass verifications"
  ON public.gate_pass_verifications
  FOR SELECT
  TO authenticated
  USING (
    tcems_private.is_active_employee()
    AND EXISTS (
      SELECT 1 FROM public.equipment_requests r
      WHERE r.id = request_id
        AND (r.requester_id = auth.uid() OR tcems_private.is_request_workflow_reader())
    )
  );

DROP POLICY IF EXISTS "Block direct inserts to gate pass verifications" ON public.gate_pass_verifications;
CREATE POLICY "Block direct inserts to gate pass verifications"
  ON public.gate_pass_verifications
  FOR INSERT
  TO authenticated
  WITH CHECK (false);

DROP POLICY IF EXISTS "Block direct updates to gate pass verifications" ON public.gate_pass_verifications;
CREATE POLICY "Block direct updates to gate pass verifications"
  ON public.gate_pass_verifications
  FOR UPDATE
  TO authenticated
  USING (false)
  WITH CHECK (false);

DROP POLICY IF EXISTS "Block direct deletes to gate pass verifications" ON public.gate_pass_verifications;
CREATE POLICY "Block direct deletes to gate pass verifications"
  ON public.gate_pass_verifications
  FOR DELETE
  TO authenticated
  USING (false);

-- Security Collector Identification Records (Strict Security Officer & Administrator access only)
DROP POLICY IF EXISTS "Security and Admin read collector ID records" ON public.security_collector_id_records;
CREATE POLICY "Security and Admin read collector ID records"
  ON public.security_collector_id_records
  FOR SELECT
  TO authenticated
  USING (
    tcems_private.is_active_employee()
    AND tcems_private.is_security_or_admin()
  );

DROP POLICY IF EXISTS "Block direct inserts to collector ID records" ON public.security_collector_id_records;
CREATE POLICY "Block direct inserts to collector ID records"
  ON public.security_collector_id_records
  FOR INSERT
  TO authenticated
  WITH CHECK (false);

DROP POLICY IF EXISTS "Block direct updates to collector ID records" ON public.security_collector_id_records;
CREATE POLICY "Block direct updates to collector ID records"
  ON public.security_collector_id_records
  FOR UPDATE
  TO authenticated
  USING (false)
  WITH CHECK (false);

DROP POLICY IF EXISTS "Block direct deletes to collector ID records" ON public.security_collector_id_records;
CREATE POLICY "Block direct deletes to collector ID records"
  ON public.security_collector_id_records
  FOR DELETE
  TO authenticated
  USING (false);

-- Notifications (Strict self-only read & mark-read)
DROP POLICY IF EXISTS "Users read own notifications" ON public.notifications;
CREATE POLICY "Users read own notifications"
  ON public.notifications
  FOR SELECT
  TO authenticated
  USING (tcems_private.is_active_employee() AND recipient_id = auth.uid());

DROP POLICY IF EXISTS "Users mark own notifications read" ON public.notifications;
CREATE POLICY "Users mark own notifications read"
  ON public.notifications
  FOR UPDATE
  TO authenticated
  USING (tcems_private.is_active_employee() AND recipient_id = auth.uid())
  WITH CHECK (tcems_private.is_active_employee() AND recipient_id = auth.uid());

DROP POLICY IF EXISTS "Block direct inserts to notifications" ON public.notifications;
CREATE POLICY "Block direct inserts to notifications"
  ON public.notifications
  FOR INSERT
  TO authenticated
  WITH CHECK (false);

DROP POLICY IF EXISTS "Block direct deletes to notifications" ON public.notifications;
CREATE POLICY "Block direct deletes to notifications"
  ON public.notifications
  FOR DELETE
  TO authenticated
  USING (false);

-- 10. Explicit Grants & Security Restrictions
REVOKE ALL ON TABLE tcems_private.workflow_tx_context FROM PUBLIC, anon, authenticated;
GRANT ALL ON TABLE tcems_private.workflow_tx_context TO service_role;

REVOKE ALL ON SEQUENCE tcems_private.equipment_request_ref_seq FROM PUBLIC, anon, authenticated;
REVOKE ALL ON SEQUENCE tcems_private.gate_pass_number_seq FROM PUBLIC, anon, authenticated;
GRANT USAGE, SELECT ON SEQUENCE tcems_private.equipment_request_ref_seq TO service_role;
GRANT USAGE, SELECT ON SEQUENCE tcems_private.gate_pass_number_seq TO service_role;

REVOKE ALL ON public.equipment_requests FROM PUBLIC, anon, authenticated;
REVOKE ALL ON public.equipment_request_lines FROM PUBLIC, anon, authenticated;
REVOKE ALL ON public.equipment_request_allocations FROM PUBLIC, anon, authenticated;
REVOKE ALL ON public.request_approval_history FROM PUBLIC, anon, authenticated;
REVOKE ALL ON public.digital_gate_passes FROM PUBLIC, anon, authenticated;
REVOKE ALL ON public.gate_pass_verifications FROM PUBLIC, anon, authenticated;
REVOKE ALL ON public.security_collector_id_records FROM PUBLIC, anon, authenticated;
REVOKE ALL ON public.notifications FROM PUBLIC, anon, authenticated;

GRANT SELECT ON public.equipment_requests TO authenticated;
GRANT SELECT ON public.equipment_request_lines TO authenticated;
GRANT SELECT ON public.equipment_request_allocations TO authenticated;
GRANT SELECT ON public.request_approval_history TO authenticated;
GRANT SELECT ON public.digital_gate_passes TO authenticated;
GRANT SELECT ON public.gate_pass_verifications TO authenticated;
GRANT SELECT ON public.security_collector_id_records TO authenticated;
GRANT SELECT, UPDATE ON public.notifications TO authenticated;

GRANT ALL ON
  public.equipment_requests,
  public.equipment_request_lines,
  public.equipment_request_allocations,
  public.request_approval_history,
  public.digital_gate_passes,
  public.gate_pass_verifications,
  public.security_collector_id_records,
  public.notifications
TO service_role;

REVOKE ALL ON FUNCTION tcems_private.is_finance_manager() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION tcems_private.is_managing_director() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION tcems_private.is_security_officer() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION tcems_private.is_request_workflow_reader() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION tcems_private.assert_authenticated_employee_context() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION tcems_private.mask_collector_id(text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION tcems_private.generate_opaque_gate_pass_token() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION tcems_private.enter_workflow_rpc(text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION tcems_private.exit_workflow_rpc() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION tcems_private.enforce_workflow_tx_context() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION tcems_private.block_workflow_history_mutation() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION tcems_private.enforce_notification_write_guard() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION tcems_private.notify_role_recipients(public.tcems_role[], uuid, public.notification_type, text, text, uuid, uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION tcems_private.notify_single_recipient(uuid, public.notification_type, text, text, uuid, uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION tcems_private.count_alternate_active_approvers(public.tcems_role, uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION tcems_private.notify_admin_if_sole_approver(public.tcems_role, public.equipment_requests, uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION tcems_private.transition_serialized_stock_workflow(uuid, public.equipment_status, public.equipment_status, public.stock_movement_type, text, uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION tcems_private.release_request_reservations(uuid, text, text, uuid, boolean) FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION tcems_private.is_finance_manager() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION tcems_private.is_managing_director() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION tcems_private.is_security_officer() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION tcems_private.is_request_workflow_reader() TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.create_equipment_request(text, text, text, public.request_commercial_status, public.request_purpose, date, text, jsonb, boolean) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.update_equipment_request_draft(uuid, text, text, text, public.request_commercial_status, public.request_purpose, date, text, jsonb, boolean) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.reopen_equipment_request_for_edit(uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.stock_verify_equipment_request(uuid, jsonb, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.finance_approve_equipment_request(uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.md_approve_equipment_request(uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.reject_equipment_request(uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.cancel_equipment_request(uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.verify_gate_pass_exit(uuid, text, text, text, jsonb, boolean, boolean, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.get_request_approver_readiness(uuid) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.create_equipment_request(text, text, text, public.request_commercial_status, public.request_purpose, date, text, jsonb, boolean) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.update_equipment_request_draft(uuid, text, text, text, public.request_commercial_status, public.request_purpose, date, text, jsonb, boolean) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.reopen_equipment_request_for_edit(uuid, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.stock_verify_equipment_request(uuid, jsonb, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.finance_approve_equipment_request(uuid, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.md_approve_equipment_request(uuid, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.reject_equipment_request(uuid, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.cancel_equipment_request(uuid, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.verify_gate_pass_exit(uuid, text, text, text, jsonb, boolean, boolean, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.get_request_approver_readiness(uuid) TO authenticated, service_role;
