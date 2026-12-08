-- ============================================================================
-- T-Connect Equipment Management System (TCEMS)
-- Incremental Migration 005: Phase 3 Equipment Returns, Installation Close-out,
-- Custody & Asset Lifecycle Management, and Outstanding / Overdue Tracking
-- ============================================================================
-- Preserves all existing Phase 1, Phase 2A, and Phase 2B tables, employees,
-- departments, inventory records, quantity buckets, requests, gate passes,
-- authentication, RLS policies, and audit logs.
-- Supabase SQL Editor safe: all ALTER TYPE ... ADD VALUE IF NOT EXISTS
-- statements execute at top level outside any transaction / DO block.
-- ============================================================================

-- 1. Safely extend existing enums outside any transaction / DO block
ALTER TYPE public.audit_action_type ADD VALUE IF NOT EXISTS 'EQUIPMENT_RETURN_INITIATED';
ALTER TYPE public.audit_action_type ADD VALUE IF NOT EXISTS 'EQUIPMENT_RETURN_CANCELLED';
ALTER TYPE public.audit_action_type ADD VALUE IF NOT EXISTS 'RETURN_SECURITY_VERIFIED';
ALTER TYPE public.audit_action_type ADD VALUE IF NOT EXISTS 'RETURN_STOCK_CONFIRMED';
ALTER TYPE public.audit_action_type ADD VALUE IF NOT EXISTS 'RETURN_DISCREPANCY_RECORDED';
ALTER TYPE public.audit_action_type ADD VALUE IF NOT EXISTS 'RETURN_DISCREPANCY_RESOLVED';
ALTER TYPE public.audit_action_type ADD VALUE IF NOT EXISTS 'EQUIPMENT_INSTALLED';
ALTER TYPE public.audit_action_type ADD VALUE IF NOT EXISTS 'EQUIPMENT_ACTIVATED';
ALTER TYPE public.audit_action_type ADD VALUE IF NOT EXISTS 'OVERDUE_RETURN_ALERTED';

ALTER TYPE public.stock_movement_type ADD VALUE IF NOT EXISTS 'EQUIPMENT_INSTALLED';
ALTER TYPE public.stock_movement_type ADD VALUE IF NOT EXISTS 'RETURN_INITIATED';
ALTER TYPE public.stock_movement_type ADD VALUE IF NOT EXISTS 'RETURN_CANCELLED';
ALTER TYPE public.stock_movement_type ADD VALUE IF NOT EXISTS 'RETURN_SHORTFALL_REVERTED';
ALTER TYPE public.stock_movement_type ADD VALUE IF NOT EXISTS 'RETURN_DISCREPANCY_HELD';
ALTER TYPE public.stock_movement_type ADD VALUE IF NOT EXISTS 'RETURN_DISCREPANCY_RESOLVED';
ALTER TYPE public.stock_movement_type ADD VALUE IF NOT EXISTS 'RETURN_TO_AVAILABLE';
ALTER TYPE public.stock_movement_type ADD VALUE IF NOT EXISTS 'RETURN_TO_FAULTY';
ALTER TYPE public.stock_movement_type ADD VALUE IF NOT EXISTS 'RETURN_TO_MAINTENANCE';
ALTER TYPE public.stock_movement_type ADD VALUE IF NOT EXISTS 'BATCH_PARTITIONED_OUT';
ALTER TYPE public.stock_movement_type ADD VALUE IF NOT EXISTS 'BATCH_PARTITIONED_IN';
ALTER TYPE public.stock_movement_type ADD VALUE IF NOT EXISTS 'STOCK_WRITTEN_OFF';

ALTER TYPE public.notification_type ADD VALUE IF NOT EXISTS 'RETURN_INITIATED';
ALTER TYPE public.notification_type ADD VALUE IF NOT EXISTS 'RETURN_CANCELLED';
ALTER TYPE public.notification_type ADD VALUE IF NOT EXISTS 'RETURN_SECURITY_VERIFIED';
ALTER TYPE public.notification_type ADD VALUE IF NOT EXISTS 'RETURN_COMPLETED';
ALTER TYPE public.notification_type ADD VALUE IF NOT EXISTS 'RETURN_DISCREPANCY';
ALTER TYPE public.notification_type ADD VALUE IF NOT EXISTS 'RETURN_DISCREPANCY_RESOLVED';
ALTER TYPE public.notification_type ADD VALUE IF NOT EXISTS 'EQUIPMENT_INSTALLED';
ALTER TYPE public.notification_type ADD VALUE IF NOT EXISTS 'EQUIPMENT_ACTIVATED';
ALTER TYPE public.notification_type ADD VALUE IF NOT EXISTS 'RETURN_OVERDUE';

-- 2. Phase 3 Domain Enums
DO $$ BEGIN
  CREATE TYPE public.equipment_return_status AS ENUM (
    'Awaiting Security Entry',
    'Awaiting Stock Confirmation',
    'Completed',
    'Completed with Discrepancy',
    'Cancelled'
  );
EXCEPTION
  WHEN duplicate_object THEN NULL;
END $$;

ALTER TYPE public.equipment_return_status ADD VALUE IF NOT EXISTS 'Cancelled';

DO $$ BEGIN
  CREATE TYPE public.installation_outcome AS ENUM (
    'Completed & Activated',
    'Installed - Pending Activation',
    'Partially Commissioned'
  );
EXCEPTION
  WHEN duplicate_object THEN NULL;
END $$;

-- 3. Phase 3 Reference Sequences
CREATE SEQUENCE IF NOT EXISTS tcems_private.equipment_return_ref_seq START WITH 1 INCREMENT BY 1;
CREATE SEQUENCE IF NOT EXISTS tcems_private.return_discrepancy_ref_seq START WITH 1 INCREMENT BY 1;
CREATE SEQUENCE IF NOT EXISTS tcems_private.equipment_installation_ref_seq START WITH 1 INCREMENT BY 1;

-- 4. Extend Phase 2A/2B Tables Without Breaking Existing Records
-- 4A. Custody & deployment tracking fields on equipment_items (distinct from warehouse storage current_location)
ALTER TABLE public.equipment_items
  ADD COLUMN IF NOT EXISTS deployment_location text,
  ADD COLUMN IF NOT EXISTS current_custodian_type text NOT NULL DEFAULT 'Warehouse',
  ADD COLUMN IF NOT EXISTS current_custodian_name text,
  ADD COLUMN IF NOT EXISTS current_custodian_employee_id uuid REFERENCES public.employees(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS active_request_id uuid REFERENCES public.equipment_requests(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS active_gate_pass_id uuid REFERENCES public.digital_gate_passes(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS parent_batch_item_id uuid REFERENCES public.equipment_items(id) ON DELETE RESTRICT;

CREATE INDEX IF NOT EXISTS idx_equipment_items_parent_batch ON public.equipment_items(parent_batch_item_id);

-- 4B. Lifecycle quantity tracking columns on equipment_request_allocations + 'Returned' status
ALTER TABLE public.equipment_request_allocations
  ADD COLUMN IF NOT EXISTS released_outstanding_qty integer NOT NULL DEFAULT 0 CHECK (released_outstanding_qty >= 0),
  ADD COLUMN IF NOT EXISTS installed_active_qty integer NOT NULL DEFAULT 0 CHECK (installed_active_qty >= 0),
  ADD COLUMN IF NOT EXISTS pending_return_released_qty integer NOT NULL DEFAULT 0 CHECK (pending_return_released_qty >= 0),
  ADD COLUMN IF NOT EXISTS pending_return_installed_qty integer NOT NULL DEFAULT 0 CHECK (pending_return_installed_qty >= 0),
  ADD COLUMN IF NOT EXISTS discrepancy_pending_qty integer NOT NULL DEFAULT 0 CHECK (discrepancy_pending_qty >= 0),
  ADD COLUMN IF NOT EXISTS returned_total_qty integer NOT NULL DEFAULT 0 CHECK (returned_total_qty >= 0);

ALTER TABLE public.equipment_request_allocations
  DROP CONSTRAINT IF EXISTS equipment_request_allocations_allocation_status_check;

ALTER TABLE public.equipment_request_allocations
  ADD CONSTRAINT equipment_request_allocations_allocation_status_check
  CHECK (allocation_status IN ('Reserved', 'Released', 'Released Back', 'Returned'));

-- 4C. Update notifications table foreign keys to support return & installation links (optional references)
ALTER TABLE public.notifications
  ADD COLUMN IF NOT EXISTS return_id uuid,
  ADD COLUMN IF NOT EXISTS installation_id uuid;

-- 5. Phase 3 Tables
CREATE TABLE IF NOT EXISTS public.equipment_returns (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  return_ref text NOT NULL UNIQUE,
  status public.equipment_return_status NOT NULL DEFAULT 'Awaiting Security Entry',
  request_id uuid NOT NULL REFERENCES public.equipment_requests(id) ON DELETE RESTRICT,
  request_ref text NOT NULL,
  gate_pass_id uuid NOT NULL REFERENCES public.digital_gate_passes(id) ON DELETE RESTRICT,
  gate_pass_number text NOT NULL,
  original_requester_id uuid NOT NULL REFERENCES public.employees(id) ON DELETE RESTRICT,
  original_requester_name text NOT NULL,
  original_requester_code text NOT NULL,
  department_id uuid NOT NULL REFERENCES public.departments(id) ON DELETE RESTRICT,
  department_code text NOT NULL,
  department_name text NOT NULL,
  client_or_recipient text NOT NULL,
  deployment_site text NOT NULL,
  initiated_by uuid NOT NULL REFERENCES public.employees(id) ON DELETE RESTRICT,
  initiated_by_code text NOT NULL,
  initiated_by_name text NOT NULL,
  initiated_by_role text NOT NULL,
  initiated_at timestamptz NOT NULL DEFAULT now(),
  return_reason text NOT NULL,
  returner_name text NOT NULL,
  returner_contact text NOT NULL DEFAULT '',
  remarks text NOT NULL DEFAULT '',
  has_discrepancy boolean NOT NULL DEFAULT false,
  discrepancy_summary text NOT NULL DEFAULT '',
  security_verified_by uuid REFERENCES public.employees(id) ON DELETE SET NULL,
  security_verified_by_code text,
  security_verified_by_name text,
  security_verified_by_designation text,
  security_verified_at timestamptz,
  stock_confirmed_by uuid REFERENCES public.employees(id) ON DELETE SET NULL,
  stock_confirmed_by_code text,
  stock_confirmed_by_name text,
  stock_confirmed_by_designation text,
  stock_confirmed_at timestamptz,
  completed_at timestamptz,
  cancelled_by uuid REFERENCES public.employees(id) ON DELETE SET NULL,
  cancelled_by_code text,
  cancelled_by_name text,
  cancelled_at timestamptz,
  cancellation_reason text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.equipment_returns
  ADD COLUMN IF NOT EXISTS cancelled_by uuid REFERENCES public.employees(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS cancelled_by_code text,
  ADD COLUMN IF NOT EXISTS cancelled_by_name text,
  ADD COLUMN IF NOT EXISTS cancelled_at timestamptz,
  ADD COLUMN IF NOT EXISTS cancellation_reason text;

CREATE INDEX IF NOT EXISTS idx_equipment_returns_status ON public.equipment_returns(status, initiated_at DESC);
CREATE INDEX IF NOT EXISTS idx_equipment_returns_request ON public.equipment_returns(request_id, initiated_at DESC);
CREATE INDEX IF NOT EXISTS idx_equipment_returns_initiator ON public.equipment_returns(initiated_by, initiated_at DESC);

CREATE TABLE IF NOT EXISTS public.equipment_return_items (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  return_id uuid NOT NULL REFERENCES public.equipment_returns(id) ON DELETE RESTRICT,
  allocation_id uuid NOT NULL REFERENCES public.equipment_request_allocations(id) ON DELETE RESTRICT,
  equipment_item_id uuid NOT NULL REFERENCES public.equipment_items(id) ON DELETE RESTRICT,
  asset_id text NOT NULL,
  equipment_name text NOT NULL,
  tracking_mode public.equipment_tracking_mode NOT NULL,
  kit_serial_number text,
  ut_id text,
  router_serial_number text,
  source_state text NOT NULL CHECK (source_state IN ('Released', 'Installed')),
  initiated_quantity integer NOT NULL CHECK (initiated_quantity >= 1),
  reported_condition public.equipment_condition NOT NULL,
  item_remarks text NOT NULL DEFAULT '',
  security_received_quantity integer CHECK (
    security_received_quantity IS NULL
    OR (security_received_quantity >= 0 AND security_received_quantity <= initiated_quantity)
  ),
  security_serial_verified boolean NOT NULL DEFAULT false,
  security_item_notes text NOT NULL DEFAULT '',
  stock_confirmed_quantity integer CHECK (stock_confirmed_quantity IS NULL OR stock_confirmed_quantity >= 0),
  classified_available_qty integer NOT NULL DEFAULT 0 CHECK (classified_available_qty >= 0),
  classified_maintenance_qty integer NOT NULL DEFAULT 0 CHECK (classified_maintenance_qty >= 0),
  classified_faulty_qty integer NOT NULL DEFAULT 0 CHECK (classified_faulty_qty >= 0),
  actual_condition public.equipment_condition,
  storage_location text,
  available_condition public.equipment_condition,
  available_storage_location text,
  maintenance_condition public.equipment_condition,
  maintenance_storage_location text,
  faulty_condition public.equipment_condition,
  faulty_storage_location text,
  discrepancy_notes text NOT NULL DEFAULT '',
  stock_inspection_notes text NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT uq_return_alloc_source UNIQUE (return_id, allocation_id, source_state)
);

ALTER TABLE public.equipment_return_items
  ADD COLUMN IF NOT EXISTS available_condition public.equipment_condition,
  ADD COLUMN IF NOT EXISTS available_storage_location text,
  ADD COLUMN IF NOT EXISTS maintenance_condition public.equipment_condition,
  ADD COLUMN IF NOT EXISTS maintenance_storage_location text,
  ADD COLUMN IF NOT EXISTS faulty_condition public.equipment_condition,
  ADD COLUMN IF NOT EXISTS faulty_storage_location text;

CREATE INDEX IF NOT EXISTS idx_equipment_return_items_return ON public.equipment_return_items(return_id);
CREATE INDEX IF NOT EXISTS idx_equipment_return_items_item ON public.equipment_return_items(equipment_item_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_equipment_return_items_alloc ON public.equipment_return_items(allocation_id);

CREATE TABLE IF NOT EXISTS public.return_security_verifications (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  return_id uuid NOT NULL UNIQUE REFERENCES public.equipment_returns(id) ON DELETE RESTRICT,
  return_ref text NOT NULL,
  returner_name text NOT NULL,
  returner_id_number text NOT NULL,
  vehicle_registration text NOT NULL,
  verified_total_units integer NOT NULL CHECK (verified_total_units >= 1),
  physical_count_verified boolean NOT NULL CHECK (physical_count_verified = true),
  serial_verification_completed boolean NOT NULL CHECK (serial_verification_completed = true),
  security_confirmed boolean NOT NULL CHECK (security_confirmed = true),
  verified_items jsonb NOT NULL DEFAULT '[]'::jsonb,
  inspection_remarks text NOT NULL DEFAULT '',
  has_quantity_discrepancy boolean NOT NULL DEFAULT false,
  security_officer_id uuid NOT NULL REFERENCES public.employees(id) ON DELETE RESTRICT,
  security_officer_code text NOT NULL,
  security_officer_name text NOT NULL,
  security_officer_designation text NOT NULL,
  entered_at timestamptz NOT NULL DEFAULT now()
);

-- Restricted table storing full returner national / employee identification strictly for Security Officers and Administrators
CREATE TABLE IF NOT EXISTS public.return_security_id_records (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  verification_id uuid NOT NULL UNIQUE REFERENCES public.return_security_verifications(id) ON DELETE RESTRICT,
  return_id uuid NOT NULL UNIQUE REFERENCES public.equipment_returns(id) ON DELETE RESTRICT,
  returner_id_number text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.return_discrepancies (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  discrepancy_ref text NOT NULL UNIQUE,
  return_id uuid NOT NULL REFERENCES public.equipment_returns(id) ON DELETE RESTRICT,
  return_item_id uuid NOT NULL UNIQUE REFERENCES public.equipment_return_items(id) ON DELETE RESTRICT,
  allocation_id uuid NOT NULL REFERENCES public.equipment_request_allocations(id) ON DELETE RESTRICT,
  equipment_item_id uuid NOT NULL REFERENCES public.equipment_items(id) ON DELETE RESTRICT,
  request_id uuid NOT NULL REFERENCES public.equipment_requests(id) ON DELETE RESTRICT,
  asset_id text NOT NULL,
  equipment_name text NOT NULL,
  tracking_mode public.equipment_tracking_mode NOT NULL,
  source_state text NOT NULL CHECK (source_state IN ('Released', 'Installed')),
  security_received_quantity integer NOT NULL CHECK (security_received_quantity >= 1),
  stock_confirmed_quantity integer NOT NULL CHECK (stock_confirmed_quantity >= 0),
  discrepancy_quantity integer NOT NULL CHECK (discrepancy_quantity >= 1),
  status text NOT NULL DEFAULT 'Open' CHECK (status IN ('Open', 'Resolved')),
  reported_by uuid NOT NULL REFERENCES public.employees(id) ON DELETE RESTRICT,
  reported_by_code text NOT NULL,
  reported_by_name text NOT NULL,
  discrepancy_reason text NOT NULL,
  responsible_party text NOT NULL DEFAULT '',
  resolved_by uuid REFERENCES public.employees(id) ON DELETE SET NULL,
  resolved_by_code text,
  resolved_by_name text,
  resolved_at timestamptz,
  resolution_disposition text CHECK (
    resolution_disposition IS NULL
    OR resolution_disposition IN (
      'Recovered to Available',
      'Recovered to Maintenance',
      'Recovered to Faulty'
    )
  ),
  resolution_notes text NOT NULL DEFAULT '',
  resolved_available_qty integer NOT NULL DEFAULT 0 CHECK (resolved_available_qty >= 0),
  resolved_maintenance_qty integer NOT NULL DEFAULT 0 CHECK (resolved_maintenance_qty >= 0),
  resolved_faulty_qty integer NOT NULL DEFAULT 0 CHECK (resolved_faulty_qty >= 0),
  resolved_written_off_qty integer NOT NULL DEFAULT 0 CHECK (resolved_written_off_qty = 0),
  actual_condition public.equipment_condition,
  storage_location text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.return_discrepancies
  DROP CONSTRAINT IF EXISTS return_discrepancies_resolution_disposition_check,
  ADD CONSTRAINT return_discrepancies_resolution_disposition_check CHECK (
    resolution_disposition IS NULL
    OR resolution_disposition IN (
      'Recovered to Available',
      'Recovered to Maintenance',
      'Recovered to Faulty'
    )
  ),
  DROP CONSTRAINT IF EXISTS return_discrepancies_resolved_written_off_qty_check,
  DROP CONSTRAINT IF EXISTS chk_return_discrepancies_no_writeoff,
  ADD CONSTRAINT chk_return_discrepancies_no_writeoff CHECK (resolved_written_off_qty = 0);

CREATE INDEX IF NOT EXISTS idx_return_discrepancies_status ON public.return_discrepancies(status, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_return_discrepancies_return ON public.return_discrepancies(return_id);
CREATE INDEX IF NOT EXISTS idx_return_discrepancies_item ON public.return_discrepancies(equipment_item_id);

CREATE TABLE IF NOT EXISTS public.equipment_installations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  installation_ref text NOT NULL UNIQUE,
  request_id uuid NOT NULL REFERENCES public.equipment_requests(id) ON DELETE RESTRICT,
  request_ref text NOT NULL,
  gate_pass_id uuid NOT NULL REFERENCES public.digital_gate_passes(id) ON DELETE RESTRICT,
  gate_pass_number text NOT NULL,
  client_or_recipient text NOT NULL,
  actual_installation_location text NOT NULL,
  installation_date date NOT NULL,
  activation_date date,
  outcome public.installation_outcome NOT NULL,
  initial_outcome public.installation_outcome NOT NULL DEFAULT 'Completed & Activated',
  technical_remarks text NOT NULL DEFAULT '',
  installer_id uuid NOT NULL REFERENCES public.employees(id) ON DELETE RESTRICT,
  installer_employee_code text NOT NULL,
  installer_name text NOT NULL,
  installer_designation text NOT NULL,
  installer_confirmed boolean NOT NULL CHECK (installer_confirmed = true),
  activation_confirmed_by uuid REFERENCES public.employees(id) ON DELETE SET NULL,
  activation_confirmed_by_code text,
  activation_confirmed_by_name text,
  activation_confirmed_by_designation text,
  activation_confirmed_at timestamptz,
  activation_remarks text NOT NULL DEFAULT '',
  installed_at timestamptz NOT NULL DEFAULT now(),
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT chk_activation_not_before_install CHECK (activation_date IS NULL OR activation_date >= installation_date)
);

ALTER TABLE public.equipment_installations
  ADD COLUMN IF NOT EXISTS initial_outcome public.installation_outcome,
  ADD COLUMN IF NOT EXISTS activation_confirmed_by uuid REFERENCES public.employees(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS activation_confirmed_by_code text,
  ADD COLUMN IF NOT EXISTS activation_confirmed_by_name text,
  ADD COLUMN IF NOT EXISTS activation_confirmed_by_designation text,
  ADD COLUMN IF NOT EXISTS activation_confirmed_at timestamptz,
  ADD COLUMN IF NOT EXISTS activation_remarks text NOT NULL DEFAULT '';

UPDATE public.equipment_installations
SET initial_outcome = outcome
WHERE initial_outcome IS NULL;

ALTER TABLE public.equipment_installations
  DROP CONSTRAINT IF EXISTS chk_installation_outcome_activation;

ALTER TABLE public.equipment_installations
  ADD CONSTRAINT chk_installation_outcome_activation CHECK (
    (outcome = 'Completed & Activated' AND activation_date IS NOT NULL)
    OR (outcome = 'Installed - Pending Activation' AND activation_date IS NULL)
    OR (outcome = 'Partially Commissioned')
  );

CREATE INDEX IF NOT EXISTS idx_equipment_installations_req ON public.equipment_installations(request_id, installed_at DESC);
CREATE INDEX IF NOT EXISTS idx_equipment_installations_installer ON public.equipment_installations(installer_id, installed_at DESC);

CREATE TABLE IF NOT EXISTS public.equipment_installation_items (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  installation_id uuid NOT NULL REFERENCES public.equipment_installations(id) ON DELETE RESTRICT,
  allocation_id uuid NOT NULL REFERENCES public.equipment_request_allocations(id) ON DELETE RESTRICT,
  equipment_item_id uuid NOT NULL REFERENCES public.equipment_items(id) ON DELETE RESTRICT,
  asset_id text NOT NULL,
  equipment_name text NOT NULL,
  tracking_mode public.equipment_tracking_mode NOT NULL,
  kit_serial_number text,
  ut_id text,
  router_serial_number text,
  installed_quantity integer NOT NULL CHECK (installed_quantity >= 1),
  item_notes text NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT uq_installation_allocation UNIQUE (installation_id, allocation_id)
);

CREATE INDEX IF NOT EXISTS idx_equipment_installation_items_item ON public.equipment_installation_items(equipment_item_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_equipment_installation_items_alloc ON public.equipment_installation_items(allocation_id);

CREATE TABLE IF NOT EXISTS public.equipment_installation_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  installation_id uuid NOT NULL REFERENCES public.equipment_installations(id) ON DELETE RESTRICT,
  event_type text NOT NULL CHECK (event_type IN ('INSTALLATION_RECORDED', 'ACTIVATION_CONFIRMED')),
  outcome public.installation_outcome NOT NULL,
  activation_date date,
  actor_id uuid NOT NULL REFERENCES public.employees(id) ON DELETE RESTRICT,
  actor_employee_code text NOT NULL,
  actor_name text NOT NULL,
  actor_designation text NOT NULL,
  notes text NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_equipment_installation_events_inst ON public.equipment_installation_events(installation_id, created_at ASC);

CREATE TABLE IF NOT EXISTS public.return_overdue_alerts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  request_id uuid NOT NULL REFERENCES public.equipment_requests(id) ON DELETE CASCADE,
  expected_return_date date NOT NULL,
  alerted_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT uq_overdue_alert_req_date UNIQUE (request_id, expected_return_date)
);

-- 6. Private Role & Custody Predicates
CREATE OR REPLACE FUNCTION tcems_private.is_technician()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
  SELECT tcems_private.current_employee_role() = 'Technician';
$$;

CREATE OR REPLACE FUNCTION tcems_private.is_phase3_operational_reader()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
  SELECT tcems_private.current_employee_role() IN (
    'Administrator',
    'Technician',
    'Stock Controller',
    'Finance Manager',
    'Managing Director',
    'Security Officer'
  );
$$;

-- 7. Safely initialize Phase 3 allocation counters & live serialized custody on Phase 2B Gate Exit
CREATE OR REPLACE FUNCTION tcems_private.init_allocation_phase3_buckets()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
BEGIN
  IF TG_OP = 'UPDATE'
     AND OLD.allocation_status = 'Reserved'
     AND NEW.allocation_status = 'Released' THEN
    NEW.released_outstanding_qty := NEW.allocated_quantity;
    NEW.installed_active_qty := 0;
    NEW.pending_return_released_qty := 0;
    NEW.pending_return_installed_qty := 0;
    NEW.discrepancy_pending_qty := 0;
    NEW.returned_total_qty := 0;
  ELSIF TG_OP = 'UPDATE'
     AND OLD.allocation_status = 'Reserved'
     AND NEW.allocation_status = 'Released Back' THEN
    NEW.released_outstanding_qty := 0;
    NEW.installed_active_qty := 0;
    NEW.pending_return_released_qty := 0;
    NEW.pending_return_installed_qty := 0;
    NEW.discrepancy_pending_qty := 0;
    NEW.returned_total_qty := 0;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_init_allocation_phase3_buckets ON public.equipment_request_allocations;
CREATE TRIGGER trg_init_allocation_phase3_buckets
  BEFORE UPDATE ON public.equipment_request_allocations
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.init_allocation_phase3_buckets();

CREATE OR REPLACE FUNCTION tcems_private.sync_custody_on_gate_exit()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_req record;
  v_gp_id uuid;
  v_item record;
  v_prev_tx record;
BEGIN
  IF TG_OP = 'UPDATE'
     AND OLD.allocation_status = 'Reserved'
     AND NEW.allocation_status = 'Released'
     AND NEW.tracking_mode = 'serialized' THEN
    SELECT id, requester_id, requester_name, client_or_recipient, delivery_site
    INTO v_req
    FROM public.equipment_requests
    WHERE id = NEW.request_id;

    SELECT id INTO v_gp_id
    FROM public.digital_gate_passes
    WHERE request_id = NEW.request_id
      AND approval_revision = NEW.approval_revision
      AND status IN ('Used', 'Active')
    ORDER BY issued_at DESC
    LIMIT 1;

    SELECT * INTO v_item
    FROM public.equipment_items
    WHERE id = NEW.equipment_item_id;

    IF v_item IS NOT NULL AND v_item.status = 'Released' AND v_req IS NOT NULL THEN
      SELECT rpc_name, allow_workflow_statuses
      INTO v_prev_tx
      FROM tcems_private.inventory_tx_context
      WHERE pid = pg_backend_pid() AND xid = txid_current();

      PERFORM tcems_private.enter_inventory_rpc('gate_exit_custody_sync', true);
      BEGIN
        UPDATE public.equipment_items
        SET deployment_location = v_req.delivery_site,
            current_custodian_type = 'Requester / Field Transit',
            current_custodian_name = format('%s (%s)', v_req.requester_name, v_req.client_or_recipient),
            current_custodian_employee_id = v_req.requester_id,
            active_request_id = v_req.id,
            active_gate_pass_id = COALESCE(v_gp_id, active_gate_pass_id)
        WHERE id = NEW.equipment_item_id;

        IF v_prev_tx.rpc_name IS NOT NULL THEN
          PERFORM tcems_private.enter_inventory_rpc(v_prev_tx.rpc_name, v_prev_tx.allow_workflow_statuses);
        ELSE
          PERFORM tcems_private.exit_inventory_rpc();
        END IF;
      EXCEPTION
        WHEN OTHERS THEN
          IF v_prev_tx.rpc_name IS NOT NULL THEN
            PERFORM tcems_private.enter_inventory_rpc(v_prev_tx.rpc_name, v_prev_tx.allow_workflow_statuses);
          ELSE
            PERFORM tcems_private.exit_inventory_rpc();
          END IF;
          RAISE;
      END;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_sync_custody_on_gate_exit ON public.equipment_request_allocations;
CREATE TRIGGER trg_sync_custody_on_gate_exit
  AFTER UPDATE OF allocation_status ON public.equipment_request_allocations
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.sync_custody_on_gate_exit();

-- 8. Update Equipment Items Write Guard cleanly to allow Phase 3 Shortfall Revert ONLY under explicit RPC context
CREATE OR REPLACE FUNCTION tcems_private.enforce_equipment_item_write_guard()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_caller_uid uuid;
  v_rpc_name text;
  v_allow_workflow boolean;
  v_type record;
  v_next_seq bigint;
BEGIN
  SELECT rpc_name, allow_workflow_statuses
  INTO v_rpc_name, v_allow_workflow
  FROM tcems_private.inventory_tx_context
  WHERE pid = pg_backend_pid() AND xid = txid_current();

  IF v_rpc_name IS NULL THEN
    RAISE EXCEPTION 'Direct mutations to equipment_items are prohibited. Use authorized inventory transactional RPCs so stock movements and audit logs are recorded.';
  END IF;

  IF NOT v_allow_workflow THEN
    v_caller_uid := tcems_private.assert_stock_controller_context();
  ELSE
    v_caller_uid := auth.uid();
  END IF;

  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'Equipment inventory records cannot be deleted; mark status as Faulty instead.';
  END IF;

  NEW.kit_serial_number := NULLIF(trim(COALESCE(NEW.kit_serial_number, '')), '');
  NEW.ut_id := NULLIF(trim(COALESCE(NEW.ut_id, '')), '');
  NEW.router_serial_number := NULLIF(trim(COALESCE(NEW.router_serial_number, '')), '');
  NEW.current_location := trim(COALESCE(NEW.current_location, ''));
  NEW.notes := COALESCE(trim(NEW.notes), '');

  IF NEW.current_location = '' THEN
    RAISE EXCEPTION 'Current location is required for all equipment records.';
  END IF;

  SELECT
    et.id,
    et.category_id,
    et.sku_code,
    et.name,
    et.manufacturer,
    et.model,
    et.tracking_mode,
    et.is_active AS type_is_active,
    et.requires_kit_serial,
    et.requires_ut_id,
    et.requires_router_serial,
    ec.is_active AS category_is_active
  INTO v_type
  FROM public.equipment_types et
  JOIN public.equipment_categories ec ON ec.id = et.category_id
  WHERE et.id = NEW.equipment_type_id;

  IF v_type IS NULL THEN
    RAISE EXCEPTION 'Selected equipment type does not exist.';
  END IF;

  IF TG_OP = 'INSERT' THEN
    IF NOT (v_allow_workflow AND v_rpc_name = 'phase3_batch_partition') THEN
      IF NOT v_type.category_is_active THEN
        RAISE EXCEPTION 'Cannot receive stock under an inactive equipment category.';
      END IF;
      IF NOT v_type.type_is_active THEN
        RAISE EXCEPTION 'Cannot receive stock for an inactive equipment type (%).', v_type.sku_code;
      END IF;
    ELSE
      IF NEW.parent_batch_item_id IS NULL THEN
        RAISE EXCEPTION 'Partitioned inventory batch requires a parent_batch_item_id.';
      END IF;
      IF v_type.tracking_mode <> 'quantity' THEN
        RAISE EXCEPTION 'Batch partitioning is supported only for quantity-based equipment.';
      END IF;
    END IF;

    IF NOT v_allow_workflow AND NEW.status IN ('Reserved', 'Released', 'Installed', 'Pending Return') THEN
      RAISE EXCEPTION 'Manual intake cannot assign workflow status %. Allowed intake statuses: Available, Under Maintenance, Faulty.', NEW.status::text;
    END IF;

    NEW.category_id := v_type.category_id;
    NEW.equipment_name := v_type.name;
    NEW.manufacturer := v_type.manufacturer;
    NEW.model := v_type.model;
    NEW.tracking_mode := v_type.tracking_mode;

    v_next_seq := nextval('tcems_private.equipment_asset_id_seq');
    NEW.asset_id := 'TC-AST-' || lpad(v_next_seq::text, 6, '0');
    NEW.created_by := COALESCE(NEW.created_by, v_caller_uid);
    NEW.updated_by := v_caller_uid;

    IF NEW.tracking_mode = 'serialized' THEN
      IF NEW.quantity <> 1 THEN
        RAISE EXCEPTION 'Individually serialized equipment must have quantity = 1.';
      END IF;
      IF v_type.requires_kit_serial AND NEW.kit_serial_number IS NULL THEN
        RAISE EXCEPTION 'Equipment type % requires a Kit Serial Number.', v_type.sku_code;
      END IF;
      IF v_type.requires_ut_id AND NEW.ut_id IS NULL THEN
        RAISE EXCEPTION 'Equipment type % requires a UT ID.', v_type.sku_code;
      END IF;
      IF v_type.requires_router_serial AND NEW.router_serial_number IS NULL THEN
        RAISE EXCEPTION 'Equipment type % requires a Router Serial Number.', v_type.sku_code;
      END IF;
      IF NEW.kit_serial_number IS NULL AND NEW.ut_id IS NULL AND NEW.router_serial_number IS NULL THEN
        RAISE EXCEPTION 'Serialized equipment requires an appropriate serial identifier.';
      END IF;
    ELSE
      IF NEW.quantity < 1 THEN
        RAISE EXCEPTION 'Quantity-based accessory receipt requires quantity >= 1.';
      END IF;
      NEW.kit_serial_number := NULL;
      NEW.ut_id := NULL;
      NEW.router_serial_number := NULL;
    END IF;

    NEW.available_quantity := CASE WHEN NEW.status = 'Available' THEN NEW.quantity ELSE 0 END;
    NEW.reserved_quantity := CASE WHEN NEW.status = 'Reserved' THEN NEW.quantity ELSE 0 END;
    NEW.released_quantity := CASE WHEN NEW.status = 'Released' THEN NEW.quantity ELSE 0 END;
    NEW.installed_quantity := CASE WHEN NEW.status = 'Installed' THEN NEW.quantity ELSE 0 END;
    NEW.pending_return_quantity := CASE WHEN NEW.status = 'Pending Return' THEN NEW.quantity ELSE 0 END;
    NEW.under_maintenance_quantity := CASE WHEN NEW.status = 'Under Maintenance' THEN NEW.quantity ELSE 0 END;
    NEW.faulty_quantity := CASE WHEN NEW.status = 'Faulty' THEN NEW.quantity ELSE 0 END;

    RETURN NEW;
  END IF;

  IF TG_OP = 'UPDATE' THEN
    IF NEW.id IS DISTINCT FROM OLD.id
       OR NEW.asset_id IS DISTINCT FROM OLD.asset_id
       OR NEW.equipment_type_id IS DISTINCT FROM OLD.equipment_type_id
       OR NEW.tracking_mode IS DISTINCT FROM OLD.tracking_mode
       OR NEW.parent_batch_item_id IS DISTINCT FROM OLD.parent_batch_item_id
       OR NEW.created_at IS DISTINCT FROM OLD.created_at THEN
      RAISE EXCEPTION 'Protected asset identity fields (id, asset_id, equipment_type_id, tracking_mode, parent_batch_item_id, created_at) are immutable.';
    END IF;

    NEW.updated_by := COALESCE(v_caller_uid, NEW.updated_by);

    IF NEW.quantity < 0 THEN
      RAISE EXCEPTION 'Stock quantity cannot become negative.';
    END IF;

    IF NEW.quantity > OLD.quantity AND NOT (v_allow_workflow AND v_rpc_name = 'phase3_batch_partition') THEN
      IF NOT v_type.category_is_active THEN
        RAISE EXCEPTION 'Cannot increase stock under an inactive equipment category.';
      END IF;
      IF NOT v_type.type_is_active THEN
        RAISE EXCEPTION 'Cannot increase stock under an inactive equipment type (%).', v_type.sku_code;
      END IF;
    END IF;

    IF NOT v_allow_workflow THEN
      IF NEW.status IS DISTINCT FROM OLD.status THEN
        IF NEW.status IN ('Reserved', 'Released', 'Installed', 'Pending Return') THEN
          RAISE EXCEPTION 'Manual transition to % is prohibited outside authorized request, approval, and return workflows.', NEW.status::text;
        END IF;
        IF OLD.status IN ('Reserved', 'Released', 'Installed', 'Pending Return') THEN
          RAISE EXCEPTION 'Manual override out of workflow status % is prohibited outside authorized request, approval, and return workflows.', OLD.status::text;
        END IF;
      END IF;

      IF NEW.reserved_quantity IS DISTINCT FROM OLD.reserved_quantity
         OR NEW.released_quantity IS DISTINCT FROM OLD.released_quantity
         OR NEW.installed_quantity IS DISTINCT FROM OLD.installed_quantity
         OR NEW.pending_return_quantity IS DISTINCT FROM OLD.pending_return_quantity THEN
        RAISE EXCEPTION 'Allocation quantities (Reserved, Released, Installed, Pending Return) can only be modified by authorized request, approval, and return workflows.';
      END IF;
    END IF;

    IF NEW.tracking_mode = 'serialized' THEN
      IF NEW.quantity <> 1 THEN
        RAISE EXCEPTION 'Serialized equipment quantity must remain 1.';
      END IF;
      IF v_type.requires_kit_serial AND NEW.kit_serial_number IS NULL THEN
        RAISE EXCEPTION 'Equipment type % requires a Kit Serial Number.', v_type.sku_code;
      END IF;
      IF v_type.requires_ut_id AND NEW.ut_id IS NULL THEN
        RAISE EXCEPTION 'Equipment type % requires a UT ID.', v_type.sku_code;
      END IF;
      IF v_type.requires_router_serial AND NEW.router_serial_number IS NULL THEN
        RAISE EXCEPTION 'Equipment type % requires a Router Serial Number.', v_type.sku_code;
      END IF;
      IF NEW.kit_serial_number IS NULL AND NEW.ut_id IS NULL AND NEW.router_serial_number IS NULL THEN
        RAISE EXCEPTION 'Serialized equipment must retain its required serial identifier.';
      END IF;

      IF NEW.status IS DISTINCT FROM OLD.status THEN
        IF NEW.status = 'Reserved' AND OLD.status <> 'Available' THEN
          RAISE EXCEPTION 'Duplicate allocation blocked: asset % is currently % and cannot be Reserved.', OLD.asset_id, OLD.status::text;
        END IF;
        IF NEW.status = 'Released' AND OLD.status NOT IN ('Available', 'Reserved')
           AND NOT (v_rpc_name IN ('return_shortfall_revert', 'cancel_equipment_return') AND OLD.status = 'Pending Return') THEN
          RAISE EXCEPTION 'Duplicate allocation blocked: asset % is currently % and cannot be Released.', OLD.asset_id, OLD.status::text;
        END IF;
        IF NEW.status = 'Installed' AND OLD.status NOT IN ('Available', 'Reserved', 'Released')
           AND NOT (v_rpc_name IN ('return_shortfall_revert', 'cancel_equipment_return') AND OLD.status = 'Pending Return') THEN
          RAISE EXCEPTION 'Invalid lifecycle transition: asset % cannot move from % to Installed.', OLD.asset_id, OLD.status::text;
        END IF;
        IF NEW.status = 'Pending Return' AND OLD.status NOT IN ('Released', 'Installed') THEN
          RAISE EXCEPTION 'Invalid return transition: asset % is currently % and must be Released or Installed before Pending Return.', OLD.asset_id, OLD.status::text;
        END IF;
      END IF;

      NEW.available_quantity := CASE WHEN NEW.status = 'Available' THEN 1 ELSE 0 END;
      NEW.reserved_quantity := CASE WHEN NEW.status = 'Reserved' THEN 1 ELSE 0 END;
      NEW.released_quantity := CASE WHEN NEW.status = 'Released' THEN 1 ELSE 0 END;
      NEW.installed_quantity := CASE WHEN NEW.status = 'Installed' THEN 1 ELSE 0 END;
      NEW.pending_return_quantity := CASE WHEN NEW.status = 'Pending Return' THEN 1 ELSE 0 END;
      NEW.under_maintenance_quantity := CASE WHEN NEW.status = 'Under Maintenance' THEN 1 ELSE 0 END;
      NEW.faulty_quantity := CASE WHEN NEW.status = 'Faulty' THEN 1 ELSE 0 END;
    ELSE
      NEW.kit_serial_number := NULL;
      NEW.ut_id := NULL;
      NEW.router_serial_number := NULL;

      IF NEW.quantity = 0
         OR NEW.available_quantity > 0
         OR NEW.reserved_quantity > 0
         OR NEW.released_quantity > 0
         OR NEW.installed_quantity > 0
         OR NEW.pending_return_quantity > 0 THEN
        NEW.status := 'Available';
      END IF;
    END IF;

    RETURN NEW;
  END IF;

  RETURN NEW;
END;
$$;

-- 9. Backfill Phase 3 Lifecycle Quantities & Custody for Existing Released Allocations (e.g., TC-REQ-000011 / TC-GP-000003)
--    Executes strictly inside BOTH authorized workflow_tx_context and inventory_tx_context.
DO $$
DECLARE
  v_alloc record;
  v_req record;
  v_gp record;
BEGIN
  PERFORM tcems_private.enter_workflow_rpc('phase3_migration_backfill');
  PERFORM tcems_private.enter_inventory_rpc('phase3_migration_backfill', true);
  BEGIN
    UPDATE public.equipment_request_allocations
    SET released_outstanding_qty = allocated_quantity,
        installed_active_qty = 0,
        pending_return_released_qty = 0,
        pending_return_installed_qty = 0,
        discrepancy_pending_qty = 0,
        returned_total_qty = 0
    WHERE allocation_status = 'Released'
      AND (
        released_outstanding_qty
        + installed_active_qty
        + pending_return_released_qty
        + pending_return_installed_qty
        + discrepancy_pending_qty
        + returned_total_qty
      ) = 0;

    FOR v_alloc IN
      SELECT a.*
      FROM public.equipment_request_allocations a
      JOIN public.equipment_items ei ON ei.id = a.equipment_item_id
      WHERE a.allocation_status = 'Released'
        AND a.tracking_mode = 'serialized'
        AND ei.status = 'Released'
        AND ei.active_request_id IS NULL
    LOOP
      SELECT r.id, r.requester_id, r.requester_name, r.client_or_recipient, r.delivery_site
      INTO v_req
      FROM public.equipment_requests r
      WHERE r.id = v_alloc.request_id;

      SELECT g.id
      INTO v_gp
      FROM public.digital_gate_passes g
      WHERE g.request_id = v_alloc.request_id
        AND g.approval_revision = v_alloc.approval_revision
        AND g.status = 'Used'
      ORDER BY g.issued_at DESC
      LIMIT 1;

      UPDATE public.equipment_items
      SET deployment_location = v_req.delivery_site,
          current_custodian_type = 'Requester / Field Transit',
          current_custodian_name = format('%s (%s)', v_req.requester_name, v_req.client_or_recipient),
          current_custodian_employee_id = v_req.requester_id,
          active_request_id = v_req.id,
          active_gate_pass_id = v_gp.id
      WHERE id = v_alloc.equipment_item_id;
    END LOOP;

    PERFORM tcems_private.exit_inventory_rpc();
    PERFORM tcems_private.exit_workflow_rpc();
  EXCEPTION
    WHEN OTHERS THEN
      PERFORM tcems_private.exit_inventory_rpc();
      PERFORM tcems_private.exit_workflow_rpc();
      RAISE;
  END;
END $$;

ALTER TABLE public.equipment_request_allocations
  DROP CONSTRAINT IF EXISTS chk_allocation_quantity_conservation;

ALTER TABLE public.equipment_request_allocations
  ADD CONSTRAINT chk_allocation_quantity_conservation CHECK (
    (
      allocation_status IN ('Reserved', 'Released Back')
      AND released_outstanding_qty = 0
      AND installed_active_qty = 0
      AND pending_return_released_qty = 0
      AND pending_return_installed_qty = 0
      AND discrepancy_pending_qty = 0
      AND returned_total_qty = 0
    )
    OR
    (
      allocation_status IN ('Released', 'Returned')
      AND allocated_quantity = (
        released_outstanding_qty
        + installed_active_qty
        + pending_return_released_qty
        + pending_return_installed_qty
        + discrepancy_pending_qty
        + returned_total_qty
      )
      AND (
        allocation_status <> 'Returned'
        OR (
          returned_total_qty = allocated_quantity
          AND released_outstanding_qty = 0
          AND installed_active_qty = 0
          AND pending_return_released_qty = 0
          AND pending_return_installed_qty = 0
          AND discrepancy_pending_qty = 0
        )
      )
    )
  );

-- 10. Triggers for Phase 3 Table Protection & Immutability
DROP TRIGGER IF EXISTS trg_equipment_returns_updated_at ON public.equipment_returns;
CREATE TRIGGER trg_equipment_returns_updated_at
  BEFORE UPDATE ON public.equipment_returns
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.set_updated_at();

DROP TRIGGER IF EXISTS trg_equipment_returns_tx_guard ON public.equipment_returns;
CREATE TRIGGER trg_equipment_returns_tx_guard
  BEFORE INSERT OR UPDATE OR DELETE ON public.equipment_returns
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.enforce_workflow_tx_context();

DROP TRIGGER IF EXISTS trg_equipment_return_items_tx_guard ON public.equipment_return_items;
CREATE TRIGGER trg_equipment_return_items_tx_guard
  BEFORE INSERT OR UPDATE OR DELETE ON public.equipment_return_items
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.enforce_workflow_tx_context();

DROP TRIGGER IF EXISTS trg_return_security_verifications_tx_guard ON public.return_security_verifications;
CREATE TRIGGER trg_return_security_verifications_tx_guard
  BEFORE INSERT ON public.return_security_verifications
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.enforce_workflow_tx_context();

DROP TRIGGER IF EXISTS trg_return_security_verifications_immutable ON public.return_security_verifications;
CREATE TRIGGER trg_return_security_verifications_immutable
  BEFORE UPDATE OR DELETE ON public.return_security_verifications
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.block_workflow_history_mutation();

DROP TRIGGER IF EXISTS trg_return_security_id_records_tx_guard ON public.return_security_id_records;
CREATE TRIGGER trg_return_security_id_records_tx_guard
  BEFORE INSERT ON public.return_security_id_records
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.enforce_workflow_tx_context();

DROP TRIGGER IF EXISTS trg_return_security_id_records_immutable ON public.return_security_id_records;
CREATE TRIGGER trg_return_security_id_records_immutable
  BEFORE UPDATE OR DELETE ON public.return_security_id_records
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.block_workflow_history_mutation();

DROP TRIGGER IF EXISTS trg_return_discrepancies_updated_at ON public.return_discrepancies;
CREATE TRIGGER trg_return_discrepancies_updated_at
  BEFORE UPDATE ON public.return_discrepancies
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.set_updated_at();

DROP TRIGGER IF EXISTS trg_return_discrepancies_tx_guard ON public.return_discrepancies;
CREATE TRIGGER trg_return_discrepancies_tx_guard
  BEFORE INSERT OR UPDATE OR DELETE ON public.return_discrepancies
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.enforce_workflow_tx_context();

DROP TRIGGER IF EXISTS trg_equipment_installations_tx_guard ON public.equipment_installations;
CREATE TRIGGER trg_equipment_installations_tx_guard
  BEFORE INSERT ON public.equipment_installations
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.enforce_workflow_tx_context();

CREATE OR REPLACE FUNCTION tcems_private.guard_equipment_installation_mutation()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_rpc_name text;
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'Equipment installation records are strictly immutable and cannot be deleted.';
  END IF;

  SELECT rpc_name INTO v_rpc_name
  FROM tcems_private.workflow_tx_context
  WHERE pid = pg_backend_pid() AND xid = txid_current();

  IF v_rpc_name = 'confirm_installation_activation'
     AND OLD.outcome = 'Installed - Pending Activation'
     AND NEW.outcome = 'Completed & Activated'
     AND NEW.id IS NOT DISTINCT FROM OLD.id
     AND NEW.installation_ref IS NOT DISTINCT FROM OLD.installation_ref
     AND NEW.request_id IS NOT DISTINCT FROM OLD.request_id
     AND NEW.request_ref IS NOT DISTINCT FROM OLD.request_ref
     AND NEW.gate_pass_id IS NOT DISTINCT FROM OLD.gate_pass_id
     AND NEW.gate_pass_number IS NOT DISTINCT FROM OLD.gate_pass_number
     AND NEW.client_or_recipient IS NOT DISTINCT FROM OLD.client_or_recipient
     AND NEW.actual_installation_location IS NOT DISTINCT FROM OLD.actual_installation_location
     AND NEW.installation_date IS NOT DISTINCT FROM OLD.installation_date
     AND NEW.initial_outcome IS NOT DISTINCT FROM OLD.initial_outcome
     AND NEW.technical_remarks IS NOT DISTINCT FROM OLD.technical_remarks
     AND NEW.installer_id IS NOT DISTINCT FROM OLD.installer_id
     AND NEW.installer_employee_code IS NOT DISTINCT FROM OLD.installer_employee_code
     AND NEW.installer_name IS NOT DISTINCT FROM OLD.installer_name
     AND NEW.installer_designation IS NOT DISTINCT FROM OLD.installer_designation
     AND NEW.installer_confirmed IS NOT DISTINCT FROM OLD.installer_confirmed
     AND NEW.installed_at IS NOT DISTINCT FROM OLD.installed_at
     AND NEW.created_at IS NOT DISTINCT FROM OLD.created_at THEN
    RETURN NEW;
  END IF;

  RAISE EXCEPTION 'Baseline equipment installation records are immutable; only pending activations may be confirmed via confirm_installation_activation.';
END;
$$;

DROP TRIGGER IF EXISTS trg_equipment_installations_immutable ON public.equipment_installations;
CREATE TRIGGER trg_equipment_installations_immutable
  BEFORE UPDATE OR DELETE ON public.equipment_installations
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.guard_equipment_installation_mutation();

DROP TRIGGER IF EXISTS trg_equipment_installation_items_tx_guard ON public.equipment_installation_items;
CREATE TRIGGER trg_equipment_installation_items_tx_guard
  BEFORE INSERT ON public.equipment_installation_items
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.enforce_workflow_tx_context();

DROP TRIGGER IF EXISTS trg_equipment_installation_items_immutable ON public.equipment_installation_items;
CREATE TRIGGER trg_equipment_installation_items_immutable
  BEFORE UPDATE OR DELETE ON public.equipment_installation_items
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.block_workflow_history_mutation();

DROP TRIGGER IF EXISTS trg_equipment_installation_events_tx_guard ON public.equipment_installation_events;
CREATE TRIGGER trg_equipment_installation_events_tx_guard
  BEFORE INSERT ON public.equipment_installation_events
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.enforce_workflow_tx_context();

DROP TRIGGER IF EXISTS trg_equipment_installation_events_immutable ON public.equipment_installation_events;
CREATE TRIGGER trg_equipment_installation_events_immutable
  BEFORE UPDATE OR DELETE ON public.equipment_installation_events
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.block_workflow_history_mutation();

-- Protect Phase 3 notification reference columns during recipient read-state updates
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
     AND NEW.return_id IS NOT DISTINCT FROM OLD.return_id
     AND NEW.installation_id IS NOT DISTINCT FROM OLD.installation_id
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

-- 11. Private Inventory Lifecycle Transition Helpers for Phase 3
CREATE OR REPLACE FUNCTION tcems_private.transition_serialized_phase3(
  p_item_id uuid,
  p_expected_status public.equipment_status,
  p_to_status public.equipment_status,
  p_movement_type public.stock_movement_type,
  p_reason text,
  p_actor_id uuid,
  p_rpc_name text DEFAULT 'phase3_serialized_transition',
  p_new_location text DEFAULT NULL,
  p_new_condition public.equipment_condition DEFAULT NULL,
  p_deployment_location text DEFAULT NULL,
  p_custodian_type text DEFAULT NULL,
  p_custodian_name text DEFAULT NULL,
  p_custodian_employee_id uuid DEFAULT NULL,
  p_active_request_id uuid DEFAULT NULL,
  p_active_gate_pass_id uuid DEFAULT NULL,
  p_clear_deployment boolean DEFAULT false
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
  v_next_location text;
  v_next_condition public.equipment_condition;
BEGIN
  SELECT * INTO v_existing
  FROM public.equipment_items
  WHERE id = p_item_id
  FOR UPDATE;

  IF v_existing IS NULL THEN
    RAISE EXCEPTION 'Equipment item not found.';
  END IF;
  IF v_existing.tracking_mode <> 'serialized' THEN
    RAISE EXCEPTION 'Serialized lifecycle helper called on quantity batch %.', v_existing.asset_id;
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

  v_next_location := COALESCE(NULLIF(trim(COALESCE(p_new_location, '')), ''), v_existing.current_location);
  v_next_condition := COALESCE(p_new_condition, v_existing.condition);

  PERFORM tcems_private.enter_inventory_rpc(p_rpc_name, true);

  BEGIN
    UPDATE public.equipment_items
    SET status = p_to_status,
        current_location = v_next_location,
        condition = v_next_condition,
        deployment_location = CASE
          WHEN p_clear_deployment THEN NULL
          WHEN p_deployment_location IS NOT NULL THEN NULLIF(trim(p_deployment_location), '')
          ELSE deployment_location
        END,
        current_custodian_type = COALESCE(NULLIF(trim(COALESCE(p_custodian_type, '')), ''), current_custodian_type),
        current_custodian_name = CASE
          WHEN p_clear_deployment AND p_custodian_name IS NULL THEN NULL
          WHEN p_custodian_name IS NOT NULL THEN NULLIF(trim(p_custodian_name), '')
          ELSE current_custodian_name
        END,
        current_custodian_employee_id = CASE
          WHEN p_clear_deployment THEN NULL
          WHEN p_custodian_employee_id IS NOT NULL THEN p_custodian_employee_id
          ELSE current_custodian_employee_id
        END,
        active_request_id = CASE
          WHEN p_clear_deployment THEN NULL
          WHEN p_active_request_id IS NOT NULL THEN p_active_request_id
          ELSE active_request_id
        END,
        active_gate_pass_id = CASE
          WHEN p_clear_deployment THEN NULL
          WHEN p_active_gate_pass_id IS NOT NULL THEN p_active_gate_pass_id
          ELSE active_gate_pass_id
        END,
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

CREATE OR REPLACE FUNCTION tcems_private.transition_quantity_phase3(
  p_item_id uuid,
  p_from_status public.equipment_status,
  p_to_status public.equipment_status,
  p_quantity integer,
  p_movement_type public.stock_movement_type,
  p_reason text,
  p_actor_id uuid,
  p_new_location text DEFAULT NULL,
  p_new_condition public.equipment_condition DEFAULT NULL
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
  v_avail integer;
  v_res integer;
  v_rel integer;
  v_inst integer;
  v_pret integer;
  v_maint integer;
  v_faulty integer;
  v_next_status public.equipment_status;
BEGIN
  IF p_quantity IS NULL OR p_quantity <= 0 THEN
    RAISE EXCEPTION 'Transition quantity must be a positive integer.';
  END IF;

  SELECT * INTO v_existing
  FROM public.equipment_items
  WHERE id = p_item_id
  FOR UPDATE;

  IF v_existing IS NULL THEN
    RAISE EXCEPTION 'Equipment item not found.';
  END IF;
  IF v_existing.tracking_mode <> 'quantity' THEN
    RAISE EXCEPTION 'Quantity lifecycle helper called on serialized asset %.', v_existing.asset_id;
  END IF;

  v_avail := v_existing.available_quantity;
  v_res := v_existing.reserved_quantity;
  v_rel := v_existing.released_quantity;
  v_inst := v_existing.installed_quantity;
  v_pret := v_existing.pending_return_quantity;
  v_maint := v_existing.under_maintenance_quantity;
  v_faulty := v_existing.faulty_quantity;

  CASE p_from_status
    WHEN 'Released' THEN
      IF v_rel < p_quantity THEN RAISE EXCEPTION 'Insufficient Released units on % (% < %).', v_existing.asset_id, v_rel, p_quantity; END IF;
      v_rel := v_rel - p_quantity;
    WHEN 'Installed' THEN
      IF v_inst < p_quantity THEN RAISE EXCEPTION 'Insufficient Installed units on % (% < %).', v_existing.asset_id, v_inst, p_quantity; END IF;
      v_inst := v_inst - p_quantity;
    WHEN 'Pending Return' THEN
      IF v_pret < p_quantity THEN RAISE EXCEPTION 'Insufficient Pending Return units on % (% < %).', v_existing.asset_id, v_pret, p_quantity; END IF;
      v_pret := v_pret - p_quantity;
    ELSE
      RAISE EXCEPTION 'Unsupported Phase 3 source quantity status: %', p_from_status::text;
  END CASE;

  CASE p_to_status
    WHEN 'Available' THEN v_avail := v_avail + p_quantity;
    WHEN 'Released' THEN v_rel := v_rel + p_quantity;
    WHEN 'Installed' THEN v_inst := v_inst + p_quantity;
    WHEN 'Pending Return' THEN v_pret := v_pret + p_quantity;
    WHEN 'Under Maintenance' THEN v_maint := v_maint + p_quantity;
    WHEN 'Faulty' THEN v_faulty := v_faulty + p_quantity;
    ELSE
      RAISE EXCEPTION 'Unsupported Phase 3 target quantity status: %', p_to_status::text;
  END CASE;

  IF (v_avail + v_res + v_rel + v_inst + v_pret + v_maint + v_faulty) = 0
     OR v_avail > 0 OR v_res > 0 OR v_rel > 0 OR v_inst > 0 OR v_pret > 0 THEN
    v_next_status := 'Available';
  ELSIF v_maint > 0 THEN
    v_next_status := 'Under Maintenance';
  ELSE
    v_next_status := 'Faulty';
  END IF;

  IF p_actor_id IS NOT NULL THEN
    SELECT email, role::text INTO v_actor_email, v_actor_role
    FROM public.employees WHERE id = p_actor_id;
  END IF;
  v_actor_email := COALESCE(v_actor_email, 'system@tconnect.internal');
  v_actor_role := COALESCE(v_actor_role, 'Workflow Engine');

  PERFORM tcems_private.enter_inventory_rpc('phase3_quantity_transition', true);

  BEGIN
    -- Never overwrite parent batch condition or warehouse storage location during workflow bucket updates
    UPDATE public.equipment_items
    SET available_quantity = v_avail,
        reserved_quantity = v_res,
        released_quantity = v_rel,
        installed_quantity = v_inst,
        pending_return_quantity = v_pret,
        under_maintenance_quantity = v_maint,
        faulty_quantity = v_faulty,
        status = v_next_status,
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
      p_from_status,
      p_to_status,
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

-- Safe batch partitioning on quantity returns / discrepancy recovery:
-- Reintegrates directly into parent batch ONLY when target is 'Available' AND condition & location match parent.
-- Any Under Maintenance, Faulty, or differing condition/location is partitioned into a tracked child batch.
CREATE OR REPLACE FUNCTION tcems_private.settle_quantity_return_phase3(
  p_item_id uuid,
  p_to_status public.equipment_status,
  p_quantity integer,
  p_movement_type public.stock_movement_type,
  p_reason text,
  p_actor_id uuid,
  p_storage_location text,
  p_actual_condition public.equipment_condition
)
RETURNS public.equipment_items
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_parent public.equipment_items;
  v_updated_parent public.equipment_items;
  v_child public.equipment_items;
  v_root_parent_id uuid;
  v_clean_loc text;
  v_actor_email text;
  v_actor_role text;
  v_next_parent_pret integer;
  v_next_parent_qty integer;
  v_next_parent_status public.equipment_status;
  v_avail_delta integer;
  v_maint_delta integer;
  v_faulty_delta integer;
BEGIN
  IF p_quantity IS NULL OR p_quantity <= 0 THEN
    RAISE EXCEPTION 'Return settlement quantity must be a positive integer.';
  END IF;
  IF p_to_status NOT IN ('Available', 'Under Maintenance', 'Faulty') THEN
    RAISE EXCEPTION 'Return settlement target status must be Available, Under Maintenance, or Faulty.';
  END IF;
  IF p_actual_condition IS NULL THEN
    RAISE EXCEPTION 'Actual condition is required for return settlement.';
  END IF;
  IF p_to_status = 'Available' AND p_actual_condition = 'Damaged' THEN
    RAISE EXCEPTION 'Damaged equipment cannot be restored to Available stock.';
  END IF;

  v_clean_loc := trim(COALESCE(p_storage_location, ''));
  IF length(v_clean_loc) < 2 THEN
    RAISE EXCEPTION 'Warehouse storage location is required for return settlement.';
  END IF;

  SELECT * INTO v_parent
  FROM public.equipment_items
  WHERE id = p_item_id
  FOR UPDATE;

  IF v_parent IS NULL THEN
    RAISE EXCEPTION 'Equipment batch not found.';
  END IF;
  IF v_parent.tracking_mode <> 'quantity' THEN
    RAISE EXCEPTION 'Batch partition helper called on serialized asset %.', v_parent.asset_id;
  END IF;
  IF v_parent.pending_return_quantity < p_quantity THEN
    RAISE EXCEPTION 'Insufficient Pending Return units on % (% < %).', v_parent.asset_id, v_parent.pending_return_quantity, p_quantity;
  END IF;

  -- Direct reintegration into parent batch ONLY when Available + matching condition + matching storage location
  IF p_to_status = 'Available'
     AND p_actual_condition = v_parent.condition
     AND lower(v_clean_loc) = lower(trim(v_parent.current_location)) THEN
    RETURN tcems_private.transition_quantity_phase3(
      v_parent.id,
      'Pending Return',
      'Available',
      p_quantity,
      p_movement_type,
      p_reason,
      p_actor_id,
      NULL,
      NULL
    );
  END IF;

  IF p_actor_id IS NOT NULL THEN
    SELECT email, role::text INTO v_actor_email, v_actor_role
    FROM public.employees WHERE id = p_actor_id;
  END IF;
  v_actor_email := COALESCE(v_actor_email, 'system@tconnect.internal');
  v_actor_role := COALESCE(v_actor_role, 'Workflow Engine');

  v_root_parent_id := COALESCE(v_parent.parent_batch_item_id, v_parent.id);
  v_next_parent_pret := v_parent.pending_return_quantity - p_quantity;
  v_next_parent_qty := v_parent.quantity - p_quantity;

  IF v_next_parent_qty = 0
     OR v_parent.available_quantity > 0
     OR v_parent.reserved_quantity > 0
     OR v_parent.released_quantity > 0
     OR v_parent.installed_quantity > 0
     OR v_next_parent_pret > 0 THEN
    v_next_parent_status := 'Available';
  ELSIF v_parent.under_maintenance_quantity > 0 THEN
    v_next_parent_status := 'Under Maintenance';
  ELSE
    v_next_parent_status := 'Faulty';
  END IF;

  v_avail_delta := CASE WHEN p_to_status = 'Available' THEN p_quantity ELSE 0 END;
  v_maint_delta := CASE WHEN p_to_status = 'Under Maintenance' THEN p_quantity ELSE 0 END;
  v_faulty_delta := CASE WHEN p_to_status = 'Faulty' THEN p_quantity ELSE 0 END;

  PERFORM tcems_private.enter_inventory_rpc('phase3_batch_partition', true);

  BEGIN
    -- 1. Partition units out of parent batch without mutating parent condition or warehouse location
    UPDATE public.equipment_items
    SET quantity = v_next_parent_qty,
        pending_return_quantity = v_next_parent_pret,
        status = v_next_parent_status,
        updated_by = p_actor_id
    WHERE id = v_parent.id
    RETURNING * INTO v_updated_parent;

    INSERT INTO public.stock_movements (
      equipment_item_id, asset_id, movement_type, quantity_delta, quantity_after,
      previous_status, new_status, previous_location, new_location,
      previous_condition, new_condition, performed_by, performed_by_email, performed_by_role, reason
    ) VALUES (
      v_updated_parent.id, v_updated_parent.asset_id, 'BATCH_PARTITIONED_OUT', -p_quantity, v_updated_parent.quantity,
      'Pending Return', p_to_status, v_parent.current_location, v_clean_loc,
      v_parent.condition, p_actual_condition, p_actor_id, v_actor_email, v_actor_role,
      format('Partitioned %s unit(s) out as %s (%s) to %s — %s', p_quantity, p_to_status::text, p_actual_condition::text, v_clean_loc, p_reason)
    );

    -- 2. Merge into matching child partition or create a new tracked batch record
    SELECT * INTO v_child
    FROM public.equipment_items
    WHERE parent_batch_item_id = v_root_parent_id
      AND tracking_mode = 'quantity'
      AND status = p_to_status
      AND condition = p_actual_condition
      AND lower(trim(current_location)) = lower(v_clean_loc)
    ORDER BY created_at ASC
    LIMIT 1
    FOR UPDATE;

    IF v_child IS NULL THEN
      INSERT INTO public.equipment_items (
        equipment_type_id, category_id, equipment_name, manufacturer, model, tracking_mode,
        condition, current_location, date_received, quantity, status, notes,
        parent_batch_item_id, created_by, updated_by
      ) VALUES (
        v_parent.equipment_type_id, v_parent.category_id, v_parent.equipment_name, v_parent.manufacturer, v_parent.model, 'quantity',
        p_actual_condition, v_clean_loc, v_parent.date_received, p_quantity, p_to_status,
        format('Partitioned from %s (%s).', v_parent.asset_id, p_reason),
        v_root_parent_id, p_actor_id, p_actor_id
      )
      RETURNING * INTO v_child;
    ELSE
      UPDATE public.equipment_items
      SET quantity = quantity + p_quantity,
          available_quantity = available_quantity + v_avail_delta,
          under_maintenance_quantity = under_maintenance_quantity + v_maint_delta,
          faulty_quantity = faulty_quantity + v_faulty_delta,
          status = p_to_status,
          updated_by = p_actor_id
      WHERE id = v_child.id
      RETURNING * INTO v_child;
    END IF;

    INSERT INTO public.stock_movements (
      equipment_item_id, asset_id, movement_type, quantity_delta, quantity_after,
      previous_status, new_status, previous_location, new_location,
      previous_condition, new_condition, performed_by, performed_by_email, performed_by_role, reason
    ) VALUES (
      v_child.id, v_child.asset_id, p_movement_type, p_quantity, v_child.quantity,
      'Pending Return', p_to_status, v_parent.current_location, v_child.current_location,
      v_parent.condition, v_child.condition, p_actor_id, v_actor_email, v_actor_role,
      format('Partitioned from %s: %s', v_parent.asset_id, p_reason)
    );

    PERFORM tcems_private.exit_inventory_rpc();
    RETURN v_child;
  EXCEPTION
    WHEN OTHERS THEN
      PERFORM tcems_private.exit_inventory_rpc();
      RAISE;
  END;
END;
$$;

CREATE OR REPLACE FUNCTION tcems_private.write_off_quantity_pending_return(
  p_item_id uuid,
  p_quantity integer,
  p_reason text,
  p_actor_id uuid
)
RETURNS public.equipment_items
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
BEGIN
  RAISE EXCEPTION 'Permanent equipment write-off is disabled: T-Connect has not authorized a write-off policy. Missing equipment must remain in controlled discrepancy reconciliation (Pending Return) until physically recovered or resolved under a future authorized policy.';
END;
$$;

-- 12. Phase 3 Transactional Workflow RPCs

-- 12A. Initiate Equipment Return (Original Requester OR Authorized Technician)
--      Supports full & partial returns against Released or eligible Installed equipment.
--      Atomically locks allocations & inventory to prevent duplicate or over-quantity returns.
CREATE OR REPLACE FUNCTION public.initiate_equipment_return(
  p_request_id uuid,
  p_return_reason text,
  p_returner_name text,
  p_returner_contact text DEFAULT '',
  p_remarks text DEFAULT '',
  p_items jsonb DEFAULT '[]'::jsonb
)
RETURNS public.equipment_returns
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_actor public.employees;
  v_req public.equipment_requests;
  v_gp public.digital_gate_passes;
  v_ret public.equipment_returns;
  v_alloc public.equipment_request_allocations;
  v_item public.equipment_items;
  v_entry jsonb;
  v_alloc_id uuid;
  v_source_state text;
  v_qty integer;
  v_cond public.equipment_condition;
  v_item_remarks text;
  v_pair_key text;
  v_pair_keys text[] := ARRAY[]::text[];
  v_alloc_ids uuid[] := ARRAY[]::uuid[];
  v_item_ids uuid[] := ARRAY[]::uuid[];
  v_next_seq bigint;
  v_ret_ref text;
  v_total_units integer := 0;
  v_clean_reason text;
  v_clean_returner text;
  v_deploy_site text;
BEGIN
  v_actor := tcems_private.assert_authenticated_employee_context();
  v_clean_reason := trim(COALESCE(p_return_reason, ''));
  v_clean_returner := trim(COALESCE(p_returner_name, ''));

  IF p_request_id IS NULL THEN
    RAISE EXCEPTION 'Original equipment request identifier is required.';
  END IF;
  IF length(v_clean_reason) < 3 THEN
    RAISE EXCEPTION 'Return reason is required (minimum 3 characters).';
  END IF;
  IF length(v_clean_returner) < 2 THEN
    RAISE EXCEPTION 'Returner name is required.';
  END IF;
  IF p_items IS NULL OR jsonb_typeof(p_items) IS DISTINCT FROM 'array' OR jsonb_array_length(p_items) = 0 THEN
    RAISE EXCEPTION 'Select at least one equipment item and return quantity.';
  END IF;

  -- Validate item array before acquiring locks
  FOR v_entry IN SELECT * FROM jsonb_array_elements(p_items)
  LOOP
    IF jsonb_typeof(v_entry) IS DISTINCT FROM 'object' THEN
      RAISE EXCEPTION 'Each return item must be a valid JSON object.';
    END IF;
    IF COALESCE(v_entry->>'allocation_id', '') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$' THEN
      RAISE EXCEPTION 'Return item references an invalid allocation_id.';
    END IF;
    v_source_state := trim(COALESCE(v_entry->>'source_state', 'Released'));
    IF v_source_state NOT IN ('Released', 'Installed') THEN
      RAISE EXCEPTION 'Return source_state must be Released or Installed.';
    END IF;
    IF COALESCE(v_entry->>'returned_quantity', '') !~ '^[0-9]+$' THEN
      RAISE EXCEPTION 'Return quantity must be a positive integer.';
    END IF;
    v_qty := (v_entry->>'returned_quantity')::integer;
    IF v_qty < 1 THEN
      RAISE EXCEPTION 'Return quantity must be at least 1.';
    END IF;
    IF COALESCE(v_entry->>'reported_condition', '') = '' THEN
      RAISE EXCEPTION 'Reported equipment condition is required for each returned item.';
    END IF;
    v_cond := (v_entry->>'reported_condition')::public.equipment_condition;

    v_alloc_id := (v_entry->>'allocation_id')::uuid;
    v_pair_key := v_alloc_id::text || ':' || v_source_state;
    IF v_pair_key = ANY(v_pair_keys) THEN
      RAISE EXCEPTION 'Duplicate allocation/source entry in equipment return submission.';
    END IF;
    v_pair_keys := array_append(v_pair_keys, v_pair_key);
    IF NOT (v_alloc_id = ANY(v_alloc_ids)) THEN
      v_alloc_ids := array_append(v_alloc_ids, v_alloc_id);
    END IF;
  END LOOP;

  -- Canonical Lock Order Step 1: equipment_requests
  SELECT * INTO v_req
  FROM public.equipment_requests
  WHERE id = p_request_id
  FOR UPDATE;

  IF v_req IS NULL THEN
    RAISE EXCEPTION 'Original equipment request not found.';
  END IF;
  IF v_req.requester_id <> v_actor.id AND v_actor.role <> 'Technician' THEN
    RAISE EXCEPTION 'Permission denied: only the original requester or an authorized Technician can initiate equipment returns.';
  END IF;
  IF v_req.status <> 'Released' THEN
    RAISE EXCEPTION 'Return blocked: request % is currently % and has not been released through Security Gate Exit.', v_req.request_ref, v_req.status::text;
  END IF;

  -- Canonical Lock Order Step 2: digital_gate_passes
  SELECT * INTO v_gp
  FROM public.digital_gate_passes
  WHERE request_id = v_req.id
    AND approval_revision = v_req.approval_revision
    AND status = 'Used'
  ORDER BY issued_at DESC
  LIMIT 1
  FOR UPDATE;

  IF v_gp IS NULL THEN
    RAISE EXCEPTION 'No verified Used Digital Gate Pass found for request %.', v_req.request_ref;
  END IF;

  PERFORM tcems_private.enter_workflow_rpc('initiate_equipment_return');

  BEGIN
    -- Canonical Lock Order Step 6: equipment_request_allocations (ordered by equipment_item_id, id)
    PERFORM id
    FROM public.equipment_request_allocations
    WHERE id = ANY(v_alloc_ids)
    ORDER BY equipment_item_id ASC, id ASC
    FOR UPDATE;

    SELECT ARRAY(
      SELECT DISTINCT equipment_item_id
      FROM public.equipment_request_allocations
      WHERE id = ANY(v_alloc_ids)
      ORDER BY equipment_item_id ASC
    ) INTO v_item_ids;

    IF v_item_ids IS NOT NULL AND array_length(v_item_ids, 1) > 0 THEN
      -- Canonical Lock Order Step 8: equipment_items
      PERFORM id
      FROM public.equipment_items
      WHERE id = ANY(v_item_ids)
      ORDER BY id ASC
      FOR UPDATE;
    END IF;

    -- Determine latest deployment site if installed, otherwise original delivery_site
    SELECT COALESCE(
      (SELECT i.actual_installation_location
       FROM public.equipment_installations i
       WHERE i.request_id = v_req.id
       ORDER BY i.installed_at DESC
       LIMIT 1),
      v_req.delivery_site
    ) INTO v_deploy_site;

    v_next_seq := nextval('tcems_private.equipment_return_ref_seq');
    v_ret_ref := 'TC-RET-' || lpad(v_next_seq::text, 6, '0');

    INSERT INTO public.equipment_returns (
      return_ref,
      status,
      request_id,
      request_ref,
      gate_pass_id,
      gate_pass_number,
      original_requester_id,
      original_requester_name,
      original_requester_code,
      department_id,
      department_code,
      department_name,
      client_or_recipient,
      deployment_site,
      initiated_by,
      initiated_by_code,
      initiated_by_name,
      initiated_by_role,
      return_reason,
      returner_name,
      returner_contact,
      remarks
    ) VALUES (
      v_ret_ref,
      'Awaiting Security Entry',
      v_req.id,
      v_req.request_ref,
      v_gp.id,
      v_gp.gate_pass_number,
      v_req.requester_id,
      v_req.requester_name,
      v_req.requester_employee_code,
      v_req.department_id,
      v_req.department_code,
      v_req.department_name,
      v_req.client_or_recipient,
      v_deploy_site,
      v_actor.id,
      v_actor.employee_code,
      v_actor.full_name,
      v_actor.role::text,
      v_clean_reason,
      v_clean_returner,
      trim(COALESCE(p_returner_contact, '')),
      trim(COALESCE(p_remarks, ''))
    )
    RETURNING * INTO v_ret;

    FOR v_entry IN SELECT * FROM jsonb_array_elements(p_items)
    LOOP
      v_alloc_id := (v_entry->>'allocation_id')::uuid;
      v_source_state := trim(COALESCE(v_entry->>'source_state', 'Released'));
      v_qty := (v_entry->>'returned_quantity')::integer;
      v_cond := (v_entry->>'reported_condition')::public.equipment_condition;
      v_item_remarks := trim(COALESCE(v_entry->>'item_remarks', ''));

      SELECT * INTO v_alloc
      FROM public.equipment_request_allocations
      WHERE id = v_alloc_id
        AND request_id = v_req.id
        AND approval_revision = v_gp.approval_revision;

      IF v_alloc IS NULL THEN
        RAISE EXCEPTION 'Return allocation does not belong to released request %.', v_req.request_ref;
      END IF;
      IF v_alloc.allocation_status <> 'Released' THEN
        RAISE EXCEPTION 'Duplicate or invalid return blocked: allocation for % is currently %.', v_alloc.asset_id, v_alloc.allocation_status;
      END IF;

      SELECT * INTO v_item
      FROM public.equipment_items
      WHERE id = v_alloc.equipment_item_id;

      IF v_source_state = 'Released' THEN
        IF v_qty > v_alloc.released_outstanding_qty THEN
          RAISE EXCEPTION 'Duplicate or over-quantity return blocked on %: requested % Released unit(s), only % outstanding.', v_alloc.asset_id, v_qty, v_alloc.released_outstanding_qty;
        END IF;
        UPDATE public.equipment_request_allocations
        SET released_outstanding_qty = released_outstanding_qty - v_qty,
            pending_return_released_qty = pending_return_released_qty + v_qty
        WHERE id = v_alloc.id;
      ELSE
        IF v_qty > v_alloc.installed_active_qty THEN
          RAISE EXCEPTION 'Duplicate or over-quantity return blocked on %: requested % Installed unit(s), only % currently installed.', v_alloc.asset_id, v_qty, v_alloc.installed_active_qty;
        END IF;
        UPDATE public.equipment_request_allocations
        SET installed_active_qty = installed_active_qty - v_qty,
            pending_return_installed_qty = pending_return_installed_qty + v_qty
        WHERE id = v_alloc.id;
      END IF;

      IF v_item.tracking_mode = 'serialized' THEN
        IF v_qty <> 1 THEN
          RAISE EXCEPTION 'Serialized asset % must have return quantity = 1.', v_item.asset_id;
        END IF;
        PERFORM tcems_private.transition_serialized_phase3(
          v_item.id,
          v_source_state::public.equipment_status,
          'Pending Return',
          'RETURN_INITIATED',
          format('%s (%s / %s) — Return initiated from %s by %s: %s', v_ret.return_ref, v_req.request_ref, v_gp.gate_pass_number, v_source_state, v_actor.employee_code, v_clean_reason),
          v_actor.id,
          'initiate_equipment_return',
          NULL,
          NULL,
          NULL,
          'Return Transit',
          v_clean_returner,
          v_actor.id,
          v_req.id,
          v_gp.id,
          false
        );
      ELSE
        PERFORM tcems_private.transition_quantity_phase3(
          v_item.id,
          v_source_state::public.equipment_status,
          'Pending Return',
          v_qty,
          'RETURN_INITIATED',
          format('%s (%s / %s) — Return initiated for %s %s unit(s) by %s', v_ret.return_ref, v_req.request_ref, v_gp.gate_pass_number, v_qty, v_source_state, v_actor.employee_code),
          v_actor.id,
          NULL,
          NULL
        );
      END IF;

      INSERT INTO public.equipment_return_items (
        return_id,
        allocation_id,
        equipment_item_id,
        asset_id,
        equipment_name,
        tracking_mode,
        kit_serial_number,
        ut_id,
        router_serial_number,
        source_state,
        initiated_quantity,
        reported_condition,
        item_remarks
      ) VALUES (
        v_ret.id,
        v_alloc.id,
        v_alloc.equipment_item_id,
        v_alloc.asset_id,
        v_alloc.equipment_name,
        v_alloc.tracking_mode,
        v_alloc.kit_serial_number,
        v_alloc.ut_id,
        v_alloc.router_serial_number,
        v_source_state,
        v_qty,
        v_cond,
        v_item_remarks
      );

      v_total_units := v_total_units + v_qty;
    END LOOP;

    INSERT INTO public.audit_logs (
      actor_id, actor_email, actor_role, target_department_id, action, summary, new_values
    ) VALUES (
      v_actor.id,
      v_actor.email,
      v_actor.role::text,
      v_req.department_id,
      'EQUIPMENT_RETURN_INITIATED',
      format('%s (%s) initiated equipment return %s for %s (%s unit(s) via %s).', v_actor.full_name, v_actor.employee_code, v_ret.return_ref, v_req.request_ref, v_total_units, v_gp.gate_pass_number),
      jsonb_build_object(
        'return_ref', v_ret.return_ref,
        'request_ref', v_req.request_ref,
        'gate_pass_number', v_gp.gate_pass_number,
        'total_units', v_total_units,
        'return_reason', v_clean_reason
      )
    );

    -- Notify Security Officer ONLY (Finance & MD are notified only after Security & Stock confirmation complete)
    PERFORM tcems_private.notify_role_recipients(
      ARRAY['Security Officer']::public.tcems_role[],
      NULL,
      'RETURN_INITIATED',
      format('Incoming Return Verification: %s', v_ret.return_ref),
      format('%s initiated return %s (%s unit(s)) from %s against %s / %s. Awaiting Security gate entry verification.', v_actor.full_name, v_ret.return_ref, v_total_units, v_req.client_or_recipient, v_req.request_ref, v_gp.gate_pass_number),
      v_req.id,
      v_gp.id
    );

    UPDATE public.notifications
    SET return_id = v_ret.id
    WHERE request_id = v_req.id
      AND type = 'RETURN_INITIATED'
      AND return_id IS NULL;

    PERFORM tcems_private.exit_workflow_rpc();
    RETURN v_ret;
  EXCEPTION
    WHEN OTHERS THEN
      PERFORM tcems_private.exit_workflow_rpc();
      RAISE;
  END;
END;
$$;

-- 12B. Security Officer Entry Verification (Awaiting Security Entry -> Awaiting Stock Confirmation)
--      Enforces full returner ID privacy (masked in return_security_verifications, full only in return_security_id_records).
--      Requires explicit JSON boolean true for physical_verified and serial_verified (NULL-safe).
--      Reverts gate count shortfall back to original Released/Installed state with discrepancy logging.
CREATE OR REPLACE FUNCTION public.verify_equipment_return_security(
  p_return_id uuid,
  p_returner_name text,
  p_returner_id_number text,
  p_vehicle_registration text,
  p_verified_items jsonb,
  p_security_confirmed boolean,
  p_inspection_remarks text DEFAULT ''
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_actor public.employees;
  v_ret_req_id uuid;
  v_req public.equipment_requests;
  v_ret public.equipment_returns;
  v_updated_ret public.equipment_returns;
  v_ver public.return_security_verifications;
  v_ret_item public.equipment_return_items;
  v_alloc public.equipment_request_allocations;
  v_item public.equipment_items;
  v_entry jsonb;
  v_seen_ids uuid[] := ARRAY[]::uuid[];
  v_entry_id uuid;
  v_recv_qty integer;
  v_shortfall integer;
  v_phys_ok boolean;
  v_ser_ok boolean;
  v_item_notes text;
  v_match_found boolean;
  v_expected_items integer := 0;
  v_verified_total integer := 0;
  v_has_discrepancy boolean := false;
  v_discrepancy_parts text[] := ARRAY[]::text[];
  v_sanitized_items jsonb := '[]'::jsonb;
  v_clean_id text;
  v_masked_id text;
  v_clean_returner text;
  v_clean_vehicle text;
  v_item_ids uuid[];
  v_entered_at timestamptz := now();
BEGIN
  v_actor := tcems_private.assert_authenticated_employee_context();

  IF v_actor.role <> 'Security Officer' THEN
    RAISE EXCEPTION 'Permission denied: only Security Officers can verify incoming returned equipment at the gate.';
  END IF;
  IF p_return_id IS NULL THEN
    RAISE EXCEPTION 'Return identifier is required.';
  END IF;

  v_clean_returner := trim(COALESCE(p_returner_name, ''));
  v_clean_id := upper(trim(COALESCE(p_returner_id_number, '')));
  v_clean_vehicle := upper(trim(COALESCE(p_vehicle_registration, '')));

  IF length(v_clean_returner) < 2 THEN
    RAISE EXCEPTION 'Returner full name is required.';
  END IF;
  IF length(v_clean_id) < 2 THEN
    RAISE EXCEPTION 'Returner employee or national ID number is required.';
  END IF;
  IF length(v_clean_vehicle) < 2 THEN
    RAISE EXCEPTION 'Vehicle registration is required.';
  END IF;
  IF p_security_confirmed IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'Security Officer confirmation is required before logging return entry.';
  END IF;
  IF p_verified_items IS NULL OR jsonb_typeof(p_verified_items) IS DISTINCT FROM 'array' OR jsonb_array_length(p_verified_items) = 0 THEN
    RAISE EXCEPTION 'Return physical count and serial verification checklist is required.';
  END IF;

  v_masked_id := tcems_private.mask_collector_id(v_clean_id);

  FOR v_entry IN SELECT * FROM jsonb_array_elements(p_verified_items)
  LOOP
    IF jsonb_typeof(v_entry) IS DISTINCT FROM 'object' THEN
      RAISE EXCEPTION 'Each verified return entry must be a valid JSON object.';
    END IF;
    IF COALESCE(v_entry->>'return_item_id', '') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$' THEN
      RAISE EXCEPTION 'Verified return entry contains an invalid return_item_id.';
    END IF;
    IF NOT (v_entry ? 'received_quantity')
       OR jsonb_typeof(v_entry->'received_quantity') IS DISTINCT FROM 'number'
       OR (v_entry->>'received_quantity') !~ '^[0-9]+$' THEN
      RAISE EXCEPTION 'Received quantity must be a non-negative integer.';
    END IF;
    IF jsonb_typeof(v_entry->'physical_verified') IS DISTINCT FROM 'boolean'
       OR (v_entry->>'physical_verified')::boolean IS DISTINCT FROM true THEN
      RAISE EXCEPTION 'Physical count verification confirmation (explicit boolean true) is required.';
    END IF;
    IF (v_entry ? 'serial_verified')
       AND jsonb_typeof(v_entry->'serial_verified') IS DISTINCT FROM 'boolean' THEN
      RAISE EXCEPTION 'Serial verification confirmation must be an explicit JSON boolean.';
    END IF;
    v_entry_id := (v_entry->>'return_item_id')::uuid;
    IF v_entry_id = ANY(v_seen_ids) THEN
      RAISE EXCEPTION 'Duplicate return_item_id in Security entry verification checklist.';
    END IF;
    v_seen_ids := array_append(v_seen_ids, v_entry_id);
  END LOOP;

  SELECT request_id INTO v_ret_req_id
  FROM public.equipment_returns
  WHERE id = p_return_id;

  IF v_ret_req_id IS NULL THEN
    RAISE EXCEPTION 'Equipment return record not found.';
  END IF;

  -- Canonical Lock Order Step 1: equipment_requests
  SELECT * INTO v_req
  FROM public.equipment_requests
  WHERE id = v_ret_req_id
  FOR UPDATE;

  -- Canonical Lock Order Step 3: equipment_returns
  SELECT * INTO v_ret
  FROM public.equipment_returns
  WHERE id = p_return_id
  FOR UPDATE;

  IF v_ret IS NULL THEN
    RAISE EXCEPTION 'Equipment return record not found.';
  END IF;
  IF v_ret.status <> 'Awaiting Security Entry' THEN
    RAISE EXCEPTION 'Duplicate entry verification blocked: return % is currently %.', v_ret.return_ref, v_ret.status::text;
  END IF;
  IF EXISTS (SELECT 1 FROM public.return_security_verifications WHERE return_id = v_ret.id) THEN
    RAISE EXCEPTION 'Duplicate entry verification blocked: Security entry already recorded for %.', v_ret.return_ref;
  END IF;

  PERFORM tcems_private.enter_workflow_rpc('verify_equipment_return_security');

  BEGIN
    -- Canonical Lock Order Step 6: equipment_request_allocations
    PERFORM id
    FROM public.equipment_request_allocations
    WHERE id IN (SELECT allocation_id FROM public.equipment_return_items WHERE return_id = v_ret.id)
    ORDER BY equipment_item_id ASC, id ASC
    FOR UPDATE;

    -- Canonical Lock Order Step 7: equipment_return_items
    PERFORM id
    FROM public.equipment_return_items
    WHERE return_id = v_ret.id
    ORDER BY equipment_item_id ASC, id ASC
    FOR UPDATE;

    -- Canonical Lock Order Step 8: equipment_items
    SELECT ARRAY(
      SELECT DISTINCT equipment_item_id
      FROM public.equipment_return_items
      WHERE return_id = v_ret.id
      ORDER BY equipment_item_id ASC
    ) INTO v_item_ids;

    IF v_item_ids IS NOT NULL AND array_length(v_item_ids, 1) > 0 THEN
      PERFORM id
      FROM public.equipment_items
      WHERE id = ANY(v_item_ids)
      ORDER BY id ASC
      FOR UPDATE;
    END IF;

    FOR v_ret_item IN
      SELECT *
      FROM public.equipment_return_items
      WHERE return_id = v_ret.id
      ORDER BY equipment_item_id ASC, id ASC
    LOOP
      v_expected_items := v_expected_items + 1;
      v_match_found := false;

      FOR v_entry IN SELECT * FROM jsonb_array_elements(p_verified_items)
      LOOP
        IF (v_entry->>'return_item_id')::uuid = v_ret_item.id THEN
          v_match_found := true;
          v_recv_qty := (v_entry->>'received_quantity')::integer;
          v_phys_ok := (jsonb_typeof(v_entry->'physical_verified') = 'boolean')
            AND ((v_entry->>'physical_verified')::boolean IS NOT DISTINCT FROM true);
          v_ser_ok := (jsonb_typeof(v_entry->'serial_verified') = 'boolean')
            AND ((v_entry->>'serial_verified')::boolean IS NOT DISTINCT FROM true);
          v_item_notes := trim(COALESCE(NULLIF(v_entry->>'notes', ''), NULLIF(v_entry->>'item_notes', ''), ''));

          IF v_recv_qty > v_ret_item.initiated_quantity THEN
            RAISE EXCEPTION 'Security received quantity (%) on % cannot exceed initiated return quantity (%).', v_recv_qty, v_ret_item.asset_id, v_ret_item.initiated_quantity;
          END IF;
          IF v_phys_ok IS DISTINCT FROM true THEN
            RAISE EXCEPTION 'Physical count verification confirmation is required for %.', v_ret_item.asset_id;
          END IF;
          IF v_ret_item.tracking_mode = 'serialized' AND v_recv_qty > 0 AND (v_ser_ok IS DISTINCT FROM true) THEN
            RAISE EXCEPTION 'Serial number verification confirmation is required for serialized asset %.', v_ret_item.asset_id;
          END IF;

          IF v_recv_qty < v_ret_item.initiated_quantity THEN
            v_shortfall := v_ret_item.initiated_quantity - v_recv_qty;
            v_has_discrepancy := true;
            v_discrepancy_parts := array_append(
              v_discrepancy_parts,
              format('%s: initiated %s, Security received %s (shortfall %s reverted to %s)', v_ret_item.asset_id, v_ret_item.initiated_quantity, v_recv_qty, v_shortfall, v_ret_item.source_state)
            );

            SELECT * INTO v_alloc FROM public.equipment_request_allocations WHERE id = v_ret_item.allocation_id;
            SELECT * INTO v_item FROM public.equipment_items WHERE id = v_ret_item.equipment_item_id;

            IF v_ret_item.source_state = 'Released' THEN
              UPDATE public.equipment_request_allocations
              SET pending_return_released_qty = pending_return_released_qty - v_shortfall,
                  released_outstanding_qty = released_outstanding_qty + v_shortfall
              WHERE id = v_alloc.id;
            ELSE
              UPDATE public.equipment_request_allocations
              SET pending_return_installed_qty = pending_return_installed_qty - v_shortfall,
                  installed_active_qty = installed_active_qty + v_shortfall
              WHERE id = v_alloc.id;
            END IF;

            IF v_item.tracking_mode = 'serialized' THEN
              PERFORM tcems_private.transition_serialized_phase3(
                v_item.id,
                'Pending Return',
                v_ret_item.source_state::public.equipment_status,
                'RETURN_SHORTFALL_REVERTED',
                format('%s — Shortfall at Security gate (%s not received); reverted to %s', v_ret.return_ref, v_ret_item.asset_id, v_ret_item.source_state),
                v_actor.id,
                'return_shortfall_revert',
                NULL,
                NULL,
                NULL,
                CASE WHEN v_ret_item.source_state = 'Installed' THEN 'Client Site' ELSE 'Requester / Field Transit' END,
                v_req.client_or_recipient,
                v_req.requester_id,
                v_req.id,
                v_ret.gate_pass_id,
                false
              );
            ELSE
              PERFORM tcems_private.transition_quantity_phase3(
                v_item.id,
                'Pending Return',
                v_ret_item.source_state::public.equipment_status,
                v_shortfall,
                'RETURN_SHORTFALL_REVERTED',
                format('%s — Gate shortfall of %s unit(s) reverted to %s', v_ret.return_ref, v_shortfall, v_ret_item.source_state),
                v_actor.id,
                NULL,
                NULL
              );
            END IF;
          END IF;

          UPDATE public.equipment_return_items
          SET security_received_quantity = v_recv_qty,
              security_serial_verified = CASE WHEN v_ret_item.tracking_mode = 'serialized' AND v_recv_qty > 0 THEN true ELSE v_ser_ok END,
              security_item_notes = v_item_notes,
              discrepancy_notes = CASE
                WHEN v_recv_qty < v_ret_item.initiated_quantity THEN format('Security gate shortfall: initiated %s, received %s.', v_ret_item.initiated_quantity, v_recv_qty)
                ELSE discrepancy_notes
              END
          WHERE id = v_ret_item.id;

          v_verified_total := v_verified_total + v_recv_qty;
          v_sanitized_items := v_sanitized_items || jsonb_build_array(
            jsonb_build_object(
              'return_item_id', v_ret_item.id,
              'received_quantity', v_recv_qty,
              'physical_verified', true,
              'serial_verified', CASE WHEN v_ret_item.tracking_mode = 'serialized' AND v_recv_qty > 0 THEN true ELSE v_ser_ok END
            )
          );
        END IF;
      END LOOP;

      IF NOT v_match_found THEN
        RAISE EXCEPTION 'Return item % is missing from Security physical count verification.', v_ret_item.asset_id;
      END IF;
    END LOOP;

    IF v_expected_items = 0 OR v_expected_items <> array_length(v_seen_ids, 1) THEN
      RAISE EXCEPTION 'Security checklist does not match the equipment items on return %.', v_ret.return_ref;
    END IF;
    IF v_verified_total < 1 THEN
      RAISE EXCEPTION 'At least 1 unit must be physically received at the gate to complete Security Entry Verification.';
    END IF;

    INSERT INTO public.return_security_verifications (
      return_id,
      return_ref,
      returner_name,
      returner_id_number,
      vehicle_registration,
      verified_total_units,
      physical_count_verified,
      serial_verification_completed,
      security_confirmed,
      verified_items,
      inspection_remarks,
      has_quantity_discrepancy,
      security_officer_id,
      security_officer_code,
      security_officer_name,
      security_officer_designation,
      entered_at
    ) VALUES (
      v_ret.id,
      v_ret.return_ref,
      v_clean_returner,
      v_masked_id,
      v_clean_vehicle,
      v_verified_total,
      true,
      true,
      true,
      v_sanitized_items,
      trim(COALESCE(p_inspection_remarks, '')),
      v_has_discrepancy,
      v_actor.id,
      v_actor.employee_code,
      v_actor.full_name,
      format('%s (%s)', v_actor.job_title, v_actor.role::text),
      v_entered_at
    )
    RETURNING * INTO v_ver;

    -- Store full returner national/employee ID strictly in Security/Admin-restricted table
    INSERT INTO public.return_security_id_records (
      verification_id,
      return_id,
      returner_id_number
    ) VALUES (
      v_ver.id,
      v_ret.id,
      v_clean_id
    );

    UPDATE public.equipment_returns
    SET status = 'Awaiting Stock Confirmation',
        has_discrepancy = v_has_discrepancy,
        discrepancy_summary = array_to_string(v_discrepancy_parts, '; '),
        security_verified_by = v_actor.id,
        security_verified_by_code = v_actor.employee_code,
        security_verified_by_name = v_actor.full_name,
        security_verified_by_designation = format('%s (%s)', v_actor.job_title, v_actor.role::text),
        security_verified_at = v_entered_at
    WHERE id = v_ret.id
    RETURNING * INTO v_updated_ret;

    INSERT INTO public.audit_logs (
      actor_id, actor_email, actor_role, target_department_id, action, summary, previous_values, new_values
    ) VALUES (
      v_actor.id,
      v_actor.email,
      v_actor.role::text,
      v_req.department_id,
      'RETURN_SECURITY_VERIFIED',
      format('Security Officer %s (%s) verified entry for %s (%s unit(s) returned by %s, ID %s, Vehicle %s).', v_actor.full_name, v_actor.employee_code, v_ret.return_ref, v_verified_total, v_clean_returner, v_masked_id, v_clean_vehicle),
      jsonb_build_object('status', 'Awaiting Security Entry'),
      jsonb_build_object(
        'return_ref', v_ret.return_ref,
        'status', 'Awaiting Stock Confirmation',
        'returner_name', v_clean_returner,
        'returner_id_masked', v_masked_id,
        'vehicle_registration', v_clean_vehicle,
        'verified_total_units', v_verified_total,
        'has_quantity_discrepancy', v_has_discrepancy
      )
    );

    -- Notify Stock Controller (Finance Manager & MD are notified ONLY after Stock Controller completes receipt)
    PERFORM tcems_private.notify_role_recipients(
      ARRAY['Stock Controller']::public.tcems_role[],
      NULL,
      'RETURN_SECURITY_VERIFIED',
      format('Return Ready for Stock Receipt: %s', v_ret.return_ref),
      format('Security Officer %s verified entry for %s (%s unit(s), Vehicle %s). Inspect condition and confirm warehouse receipt.', v_actor.full_name, v_ret.return_ref, v_verified_total, v_clean_vehicle),
      v_req.id,
      v_ret.gate_pass_id
    );

    UPDATE public.notifications
    SET return_id = v_ret.id
    WHERE request_id = v_req.id
      AND type = 'RETURN_SECURITY_VERIFIED'
      AND return_id IS NULL;

    PERFORM tcems_private.exit_workflow_rpc();
    RETURN jsonb_build_object(
      'return', to_jsonb(v_updated_ret),
      'verification', to_jsonb(v_ver)
    );
  EXCEPTION
    WHEN OTHERS THEN
      PERFORM tcems_private.exit_workflow_rpc();
      RAISE;
  END;
END;
$$;

-- 12B-2. Cancel Pending Return strictly BEFORE Security Entry Verification
--        Allowed only for the return initiator or an Administrator, with mandatory reason.
CREATE OR REPLACE FUNCTION public.cancel_equipment_return(
  p_return_id uuid,
  p_reason text
)
RETURNS public.equipment_returns
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_actor public.employees;
  v_ret_req_id uuid;
  v_req public.equipment_requests;
  v_ret public.equipment_returns;
  v_updated_ret public.equipment_returns;
  v_ret_item public.equipment_return_items;
  v_alloc public.equipment_request_allocations;
  v_item public.equipment_items;
  v_clean_reason text;
  v_item_ids uuid[];
  v_cancelled_at timestamptz := now();
BEGIN
  v_actor := tcems_private.assert_authenticated_employee_context();

  IF p_return_id IS NULL THEN
    RAISE EXCEPTION 'Return identifier is required.';
  END IF;

  v_clean_reason := trim(COALESCE(p_reason, ''));
  IF length(v_clean_reason) < 3 THEN
    RAISE EXCEPTION 'Cancellation reason is required (minimum 3 characters).';
  END IF;

  SELECT request_id INTO v_ret_req_id
  FROM public.equipment_returns
  WHERE id = p_return_id;

  IF v_ret_req_id IS NULL THEN
    RAISE EXCEPTION 'Equipment return record not found.';
  END IF;

  -- Canonical Lock Order Step 1: equipment_requests
  SELECT * INTO v_req
  FROM public.equipment_requests
  WHERE id = v_ret_req_id
  FOR UPDATE;

  -- Canonical Lock Order Step 3: equipment_returns
  SELECT * INTO v_ret
  FROM public.equipment_returns
  WHERE id = p_return_id
  FOR UPDATE;

  IF v_ret IS NULL THEN
    RAISE EXCEPTION 'Equipment return record not found.';
  END IF;
  IF v_ret.initiated_by <> v_actor.id AND v_actor.role <> 'Administrator' THEN
    RAISE EXCEPTION 'Permission denied: only the return initiator or an Administrator can cancel a pending return.';
  END IF;
  IF v_ret.status <> 'Awaiting Security Entry'
     OR EXISTS (SELECT 1 FROM public.return_security_verifications WHERE return_id = v_ret.id) THEN
    RAISE EXCEPTION 'Return cancellation blocked: return % is currently % and cannot be cancelled after Security Entry Verification.', v_ret.return_ref, v_ret.status::text;
  END IF;

  PERFORM tcems_private.enter_workflow_rpc('cancel_equipment_return');

  BEGIN
    -- Canonical Lock Order Step 6: equipment_request_allocations
    PERFORM id
    FROM public.equipment_request_allocations
    WHERE id IN (SELECT allocation_id FROM public.equipment_return_items WHERE return_id = v_ret.id)
    ORDER BY equipment_item_id ASC, id ASC
    FOR UPDATE;

    -- Canonical Lock Order Step 7: equipment_return_items
    PERFORM id
    FROM public.equipment_return_items
    WHERE return_id = v_ret.id
    ORDER BY equipment_item_id ASC, id ASC
    FOR UPDATE;

    -- Canonical Lock Order Step 8: equipment_items
    SELECT ARRAY(
      SELECT DISTINCT equipment_item_id
      FROM public.equipment_return_items
      WHERE return_id = v_ret.id
      ORDER BY equipment_item_id ASC
    ) INTO v_item_ids;

    IF v_item_ids IS NOT NULL AND array_length(v_item_ids, 1) > 0 THEN
      PERFORM id
      FROM public.equipment_items
      WHERE id = ANY(v_item_ids)
      ORDER BY id ASC
      FOR UPDATE;
    END IF;

    FOR v_ret_item IN
      SELECT *
      FROM public.equipment_return_items
      WHERE return_id = v_ret.id
      ORDER BY equipment_item_id ASC, id ASC
    LOOP
      SELECT * INTO v_alloc FROM public.equipment_request_allocations WHERE id = v_ret_item.allocation_id;
      SELECT * INTO v_item FROM public.equipment_items WHERE id = v_ret_item.equipment_item_id;

      IF v_ret_item.source_state = 'Released' THEN
        UPDATE public.equipment_request_allocations
        SET pending_return_released_qty = pending_return_released_qty - v_ret_item.initiated_quantity,
            released_outstanding_qty = released_outstanding_qty + v_ret_item.initiated_quantity
        WHERE id = v_alloc.id;
      ELSE
        UPDATE public.equipment_request_allocations
        SET pending_return_installed_qty = pending_return_installed_qty - v_ret_item.initiated_quantity,
            installed_active_qty = installed_active_qty + v_ret_item.initiated_quantity
        WHERE id = v_alloc.id;
      END IF;

      IF v_item.tracking_mode = 'serialized' THEN
        PERFORM tcems_private.transition_serialized_phase3(
          v_item.id,
          'Pending Return',
          v_ret_item.source_state::public.equipment_status,
          'RETURN_CANCELLED',
          format('%s — Return cancelled prior to gate entry by %s: %s', v_ret.return_ref, v_actor.employee_code, v_clean_reason),
          v_actor.id,
          'cancel_equipment_return',
          NULL,
          NULL,
          NULL,
          CASE WHEN v_ret_item.source_state = 'Installed' THEN 'Client Site' ELSE 'Requester / Field Transit' END,
          v_req.client_or_recipient,
          v_req.requester_id,
          v_req.id,
          v_ret.gate_pass_id,
          false
        );
      ELSE
        PERFORM tcems_private.transition_quantity_phase3(
          v_item.id,
          'Pending Return',
          v_ret_item.source_state::public.equipment_status,
          v_ret_item.initiated_quantity,
          'RETURN_CANCELLED',
          format('%s — Return cancelled prior to gate entry (%s unit(s) restored to %s): %s', v_ret.return_ref, v_ret_item.initiated_quantity, v_ret_item.source_state, v_clean_reason),
          v_actor.id,
          NULL,
          NULL
        );
      END IF;
    END LOOP;

    UPDATE public.equipment_returns
    SET status = 'Cancelled',
        cancelled_by = v_actor.id,
        cancelled_by_code = v_actor.employee_code,
        cancelled_by_name = v_actor.full_name,
        cancelled_at = v_cancelled_at,
        cancellation_reason = v_clean_reason
    WHERE id = v_ret.id
    RETURNING * INTO v_updated_ret;

    INSERT INTO public.audit_logs (
      actor_id, actor_email, actor_role, target_department_id, action, summary, previous_values, new_values
    ) VALUES (
      v_actor.id,
      v_actor.email,
      v_actor.role::text,
      v_req.department_id,
      'EQUIPMENT_RETURN_CANCELLED',
      format('%s (%s) cancelled pending return %s (%s): %s', v_actor.full_name, v_actor.employee_code, v_ret.return_ref, v_req.request_ref, v_clean_reason),
      jsonb_build_object('status', 'Awaiting Security Entry'),
      jsonb_build_object(
        'return_ref', v_ret.return_ref,
        'status', 'Cancelled',
        'cancellation_reason', v_clean_reason
      )
    );

    PERFORM tcems_private.notify_role_recipients(
      ARRAY['Security Officer']::public.tcems_role[],
      v_actor.id,
      'RETURN_CANCELLED',
      format('Pending Return Cancelled: %s', v_ret.return_ref),
      format('%s cancelled pending return %s (%s) before gate entry. Reason: %s', v_actor.full_name, v_ret.return_ref, v_req.request_ref, v_clean_reason),
      v_req.id,
      v_ret.gate_pass_id
    );

    IF v_ret.initiated_by <> v_actor.id THEN
      PERFORM tcems_private.notify_single_recipient(
        v_ret.initiated_by,
        'RETURN_CANCELLED',
        format('Equipment Return Cancelled: %s', v_ret.return_ref),
        format('%s cancelled your pending return %s (%s). Reason: %s', v_actor.full_name, v_ret.return_ref, v_req.request_ref, v_clean_reason),
        v_req.id,
        v_ret.gate_pass_id
      );
    END IF;

    IF v_ret.original_requester_id <> v_actor.id AND v_ret.original_requester_id <> v_ret.initiated_by THEN
      PERFORM tcems_private.notify_single_recipient(
        v_ret.original_requester_id,
        'RETURN_CANCELLED',
        format('Equipment Return Cancelled: %s', v_ret.return_ref),
        format('%s cancelled pending return %s (%s). Reason: %s', v_actor.full_name, v_ret.return_ref, v_req.request_ref, v_clean_reason),
        v_req.id,
        v_ret.gate_pass_id
      );
    END IF;

    UPDATE public.notifications
    SET return_id = v_ret.id
    WHERE request_id = v_req.id
      AND type = 'RETURN_CANCELLED'
      AND return_id IS NULL;

    PERFORM tcems_private.exit_workflow_rpc();
    RETURN v_updated_ret;
  EXCEPTION
    WHEN OTHERS THEN
      PERFORM tcems_private.exit_workflow_rpc();
      RAISE;
  END;
END;
$$;

-- 12C. Stock Controller Receipt Confirmation & Mixed/Split Classification
--      Restores availability ONLY after Stock Controller confirmation.
--      Partitions quantity batches when Under Maintenance, Faulty, or condition/location differs from parent.
--      Holds Security-to-Warehouse shortfalls in Pending Return (return_discrepancies + discrepancy_pending_qty)
--      instead of reverting Security-received items to Released/Installed.
--      Frees uq_active_serialized_allocation (status -> 'Returned') only when allocation fully settled.
--      Notifies Finance Manager & Managing Director ONLY after both Security & Stock confirmation complete.
CREATE OR REPLACE FUNCTION public.confirm_equipment_return_receipt(
  p_return_id uuid,
  p_confirmed_items jsonb,
  p_inspection_notes text DEFAULT ''
)
RETURNS public.equipment_returns
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_actor public.employees;
  v_ret_req_id uuid;
  v_req public.equipment_requests;
  v_ret public.equipment_returns;
  v_updated_ret public.equipment_returns;
  v_ret_item public.equipment_return_items;
  v_alloc public.equipment_request_allocations;
  v_item public.equipment_items;
  v_entry jsonb;
  v_seen_ids uuid[] := ARRAY[]::uuid[];
  v_entry_id uuid;
  v_avail_qty integer;
  v_maint_qty integer;
  v_faulty_qty integer;
  v_classified_total integer;
  v_shortfall integer;
  v_actual_cond public.equipment_condition;
  v_storage_loc text;
  v_avail_cond public.equipment_condition;
  v_avail_loc text;
  v_maint_cond public.equipment_condition;
  v_maint_loc text;
  v_faulty_cond public.equipment_condition;
  v_faulty_loc text;
  v_selected_cond public.equipment_condition;
  v_selected_loc text;
  v_fallback_cond_txt text;
  v_fallback_loc_txt text;
  v_bucket_cond_txt text;
  v_bucket_loc_txt text;
  v_item_disc text;
  v_item_notes text;
  v_match_found boolean;
  v_expected_items integer := 0;
  v_has_discrepancy boolean := false;
  v_discrepancy_parts text[] := ARRAY[]::text[];
  v_item_ids uuid[];
  v_target_status public.equipment_status;
  v_mov_type public.stock_movement_type;
  v_total_avail integer := 0;
  v_total_maint integer := 0;
  v_total_faulty integer := 0;
  v_total_shortfall integer := 0;
  v_from_rel integer;
  v_from_inst integer;
  v_disc_seq bigint;
  v_disc_ref text;
  v_completed_at timestamptz := now();
BEGIN
  v_actor := tcems_private.assert_authenticated_employee_context();

  IF v_actor.role <> 'Stock Controller' THEN
    RAISE EXCEPTION 'Permission denied: only Stock Controllers can confirm warehouse return receipt and classify equipment.';
  END IF;
  IF p_return_id IS NULL THEN
    RAISE EXCEPTION 'Return identifier is required.';
  END IF;
  IF p_confirmed_items IS NULL OR jsonb_typeof(p_confirmed_items) IS DISTINCT FROM 'array' OR jsonb_array_length(p_confirmed_items) = 0 THEN
    RAISE EXCEPTION 'Stock Controller inspection classification is required for each received return item.';
  END IF;

  FOR v_entry IN SELECT * FROM jsonb_array_elements(p_confirmed_items)
  LOOP
    IF jsonb_typeof(v_entry) IS DISTINCT FROM 'object' THEN
      RAISE EXCEPTION 'Each stock confirmation entry must be a valid JSON object.';
    END IF;
    IF COALESCE(v_entry->>'return_item_id', '') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$' THEN
      RAISE EXCEPTION 'Stock confirmation entry contains an invalid return_item_id.';
    END IF;
    IF COALESCE(v_entry->>'available_qty', '0') !~ '^[0-9]+$'
       OR COALESCE(v_entry->>'under_maintenance_qty', '0') !~ '^[0-9]+$'
       OR COALESCE(v_entry->>'faulty_qty', '0') !~ '^[0-9]+$' THEN
      RAISE EXCEPTION 'Classification quantities (Available, Under Maintenance, Faulty) must be non-negative integers.';
    END IF;

    v_avail_qty := COALESCE((v_entry->>'available_qty')::integer, 0);
    v_maint_qty := COALESCE((v_entry->>'under_maintenance_qty')::integer, 0);
    v_faulty_qty := COALESCE((v_entry->>'faulty_qty')::integer, 0);
    v_classified_total := v_avail_qty + v_maint_qty + v_faulty_qty;

    v_fallback_cond_txt := NULLIF(trim(COALESCE(v_entry->>'actual_condition', '')), '');
    v_fallback_loc_txt := trim(COALESCE(v_entry->>'storage_location', ''));

    IF v_avail_qty > 0 THEN
      v_bucket_cond_txt := COALESCE(NULLIF(trim(COALESCE(v_entry->>'available_condition', '')), ''), v_fallback_cond_txt);
      v_bucket_loc_txt := COALESCE(NULLIF(trim(COALESCE(v_entry->>'available_location', '')), ''), NULLIF(v_fallback_loc_txt, ''));
      IF v_bucket_cond_txt IS NULL THEN
        RAISE EXCEPTION 'Actual inspected condition is required for Available return units.';
      END IF;
      v_avail_cond := v_bucket_cond_txt::public.equipment_condition;
      IF length(COALESCE(v_bucket_loc_txt, '')) < 2 THEN
        RAISE EXCEPTION 'Warehouse storage location is required for Available return units.';
      END IF;
    END IF;

    IF v_maint_qty > 0 THEN
      v_bucket_cond_txt := COALESCE(NULLIF(trim(COALESCE(v_entry->>'maintenance_condition', '')), ''), v_fallback_cond_txt);
      v_bucket_loc_txt := COALESCE(NULLIF(trim(COALESCE(v_entry->>'maintenance_location', '')), ''), NULLIF(v_fallback_loc_txt, ''));
      IF v_bucket_cond_txt IS NULL THEN
        RAISE EXCEPTION 'Actual inspected condition is required for Under Maintenance return units.';
      END IF;
      v_maint_cond := v_bucket_cond_txt::public.equipment_condition;
      IF length(COALESCE(v_bucket_loc_txt, '')) < 2 THEN
        RAISE EXCEPTION 'Warehouse storage location is required for Under Maintenance return units.';
      END IF;
    END IF;

    IF v_faulty_qty > 0 THEN
      v_bucket_cond_txt := COALESCE(NULLIF(trim(COALESCE(v_entry->>'faulty_condition', '')), ''), v_fallback_cond_txt);
      v_bucket_loc_txt := COALESCE(NULLIF(trim(COALESCE(v_entry->>'faulty_location', '')), ''), NULLIF(v_fallback_loc_txt, ''));
      IF v_bucket_cond_txt IS NULL THEN
        RAISE EXCEPTION 'Actual inspected condition is required for Faulty return units.';
      END IF;
      v_faulty_cond := v_bucket_cond_txt::public.equipment_condition;
      IF length(COALESCE(v_bucket_loc_txt, '')) < 2 THEN
        RAISE EXCEPTION 'Warehouse storage location is required for Faulty return units.';
      END IF;
    END IF;

    IF v_classified_total = 0 THEN
      IF v_fallback_cond_txt IS NULL THEN
        RAISE EXCEPTION 'Actual inspected condition is required for each returned item.';
      END IF;
      v_actual_cond := v_fallback_cond_txt::public.equipment_condition;
      IF length(v_fallback_loc_txt) < 2 THEN
        RAISE EXCEPTION 'Warehouse storage location is required for each confirmed return item.';
      END IF;
    END IF;

    v_entry_id := (v_entry->>'return_item_id')::uuid;
    IF v_entry_id = ANY(v_seen_ids) THEN
      RAISE EXCEPTION 'Duplicate return_item_id in Stock Controller receipt confirmation.';
    END IF;
    v_seen_ids := array_append(v_seen_ids, v_entry_id);
  END LOOP;

  SELECT request_id INTO v_ret_req_id
  FROM public.equipment_returns
  WHERE id = p_return_id;

  IF v_ret_req_id IS NULL THEN
    RAISE EXCEPTION 'Equipment return record not found.';
  END IF;

  -- Canonical Lock Order Step 1: equipment_requests
  SELECT * INTO v_req
  FROM public.equipment_requests
  WHERE id = v_ret_req_id
  FOR UPDATE;

  -- Canonical Lock Order Step 3: equipment_returns
  SELECT * INTO v_ret
  FROM public.equipment_returns
  WHERE id = p_return_id
  FOR UPDATE;

  IF v_ret IS NULL THEN
    RAISE EXCEPTION 'Equipment return record not found.';
  END IF;
  IF v_ret.status <> 'Awaiting Stock Confirmation' THEN
    RAISE EXCEPTION 'Sequential return workflow enforced: return % is currently % and requires Security Entry Verification before Stock Controller confirmation.', v_ret.return_ref, v_ret.status::text;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.return_security_verifications WHERE return_id = v_ret.id) THEN
    RAISE EXCEPTION 'Security Entry Verification record is missing for return %.', v_ret.return_ref;
  END IF;

  v_has_discrepancy := v_ret.has_discrepancy;
  IF length(trim(COALESCE(v_ret.discrepancy_summary, ''))) > 0 THEN
    v_discrepancy_parts := array_append(v_discrepancy_parts, v_ret.discrepancy_summary);
  END IF;

  PERFORM tcems_private.enter_workflow_rpc('confirm_equipment_return_receipt');

  BEGIN
    -- Canonical Lock Order Step 6: equipment_request_allocations
    PERFORM id
    FROM public.equipment_request_allocations
    WHERE id IN (SELECT allocation_id FROM public.equipment_return_items WHERE return_id = v_ret.id)
    ORDER BY equipment_item_id ASC, id ASC
    FOR UPDATE;

    -- Canonical Lock Order Step 7: equipment_return_items
    PERFORM id
    FROM public.equipment_return_items
    WHERE return_id = v_ret.id
    ORDER BY equipment_item_id ASC, id ASC
    FOR UPDATE;

    -- Canonical Lock Order Step 8: equipment_items
    SELECT ARRAY(
      SELECT DISTINCT equipment_item_id
      FROM public.equipment_return_items
      WHERE return_id = v_ret.id
      ORDER BY equipment_item_id ASC
    ) INTO v_item_ids;

    IF v_item_ids IS NOT NULL AND array_length(v_item_ids, 1) > 0 THEN
      PERFORM id
      FROM public.equipment_items
      WHERE id = ANY(v_item_ids)
      ORDER BY id ASC
      FOR UPDATE;
    END IF;

    FOR v_ret_item IN
      SELECT *
      FROM public.equipment_return_items
      WHERE return_id = v_ret.id
        AND COALESCE(security_received_quantity, 0) > 0
      ORDER BY equipment_item_id ASC, id ASC
    LOOP
      v_expected_items := v_expected_items + 1;
      v_match_found := false;

      FOR v_entry IN SELECT * FROM jsonb_array_elements(p_confirmed_items)
      LOOP
        IF (v_entry->>'return_item_id')::uuid = v_ret_item.id THEN
          v_match_found := true;
          v_avail_qty := COALESCE((v_entry->>'available_qty')::integer, 0);
          v_maint_qty := COALESCE((v_entry->>'under_maintenance_qty')::integer, 0);
          v_faulty_qty := COALESCE((v_entry->>'faulty_qty')::integer, 0);
          v_classified_total := v_avail_qty + v_maint_qty + v_faulty_qty;

          v_fallback_cond_txt := NULLIF(trim(COALESCE(v_entry->>'actual_condition', '')), '');
          v_fallback_loc_txt := trim(COALESCE(v_entry->>'storage_location', ''));

          v_avail_cond := CASE
            WHEN v_avail_qty > 0 THEN COALESCE(NULLIF(trim(COALESCE(v_entry->>'available_condition', '')), ''), v_fallback_cond_txt)::public.equipment_condition
            ELSE NULL
          END;
          v_avail_loc := CASE
            WHEN v_avail_qty > 0 THEN COALESCE(NULLIF(trim(COALESCE(v_entry->>'available_location', '')), ''), NULLIF(v_fallback_loc_txt, ''))
            ELSE NULL
          END;

          v_maint_cond := CASE
            WHEN v_maint_qty > 0 THEN COALESCE(NULLIF(trim(COALESCE(v_entry->>'maintenance_condition', '')), ''), v_fallback_cond_txt)::public.equipment_condition
            ELSE NULL
          END;
          v_maint_loc := CASE
            WHEN v_maint_qty > 0 THEN COALESCE(NULLIF(trim(COALESCE(v_entry->>'maintenance_location', '')), ''), NULLIF(v_fallback_loc_txt, ''))
            ELSE NULL
          END;

          v_faulty_cond := CASE
            WHEN v_faulty_qty > 0 THEN COALESCE(NULLIF(trim(COALESCE(v_entry->>'faulty_condition', '')), ''), v_fallback_cond_txt)::public.equipment_condition
            ELSE NULL
          END;
          v_faulty_loc := CASE
            WHEN v_faulty_qty > 0 THEN COALESCE(NULLIF(trim(COALESCE(v_entry->>'faulty_location', '')), ''), NULLIF(v_fallback_loc_txt, ''))
            ELSE NULL
          END;

          v_actual_cond := COALESCE(
            v_avail_cond,
            v_maint_cond,
            v_faulty_cond,
            CASE WHEN v_fallback_cond_txt IS NOT NULL THEN v_fallback_cond_txt::public.equipment_condition ELSE NULL END
          );
          v_storage_loc := COALESCE(v_avail_loc, v_maint_loc, v_faulty_loc, NULLIF(v_fallback_loc_txt, ''));

          v_item_disc := trim(COALESCE(v_entry->>'discrepancy_notes', ''));
          v_item_notes := trim(COALESCE(v_entry->>'inspection_notes', ''));

          IF v_classified_total > v_ret_item.security_received_quantity THEN
            RAISE EXCEPTION 'Classified total (%) on % exceeds Security-received quantity (%).', v_classified_total, v_ret_item.asset_id, v_ret_item.security_received_quantity;
          END IF;

          IF v_avail_qty > 0 AND v_avail_cond = 'Damaged' THEN
            RAISE EXCEPTION 'Damaged equipment blocked: % has units inspected as Damaged and cannot be classified as Available. Classify as Faulty or Under Maintenance.', v_ret_item.asset_id;
          END IF;

          IF v_classified_total < v_ret_item.security_received_quantity AND length(v_item_disc) < 3 THEN
            RAISE EXCEPTION 'Discrepancy notes (minimum 3 characters) are required when warehouse received quantity (%) differs from Security count (%).', v_classified_total, v_ret_item.security_received_quantity;
          END IF;

          IF v_avail_qty > 0 AND v_avail_cond IS DISTINCT FROM v_ret_item.reported_condition THEN
            v_has_discrepancy := true;
            v_discrepancy_parts := array_append(
              v_discrepancy_parts,
              format('%s Available condition mismatch (reported %s, inspected %s)', v_ret_item.asset_id, v_ret_item.reported_condition::text, v_avail_cond::text)
            );
          END IF;
          IF v_maint_qty > 0 AND v_maint_cond IS DISTINCT FROM v_ret_item.reported_condition THEN
            v_has_discrepancy := true;
            v_discrepancy_parts := array_append(
              v_discrepancy_parts,
              format('%s Under Maintenance condition mismatch (reported %s, inspected %s)', v_ret_item.asset_id, v_ret_item.reported_condition::text, v_maint_cond::text)
            );
          END IF;
          IF v_faulty_qty > 0 AND v_faulty_cond IS DISTINCT FROM v_ret_item.reported_condition THEN
            v_has_discrepancy := true;
            v_discrepancy_parts := array_append(
              v_discrepancy_parts,
              format('%s Faulty condition mismatch (reported %s, inspected %s)', v_ret_item.asset_id, v_ret_item.reported_condition::text, v_faulty_cond::text)
            );
          END IF;
          IF length(v_item_disc) > 0 THEN
            v_has_discrepancy := true;
            v_discrepancy_parts := array_append(v_discrepancy_parts, format('%s: %s', v_ret_item.asset_id, v_item_disc));
          END IF;

          SELECT * INTO v_alloc FROM public.equipment_request_allocations WHERE id = v_ret_item.allocation_id;
          SELECT * INTO v_item FROM public.equipment_items WHERE id = v_ret_item.equipment_item_id;

          -- Warehouse shortfall vs Security gate count:
          -- Security already verified physical entry at the gate, so shortfall units MUST NOT revert
          -- back to Released/Installed. Hold them in Pending Return under return_discrepancies.
          v_shortfall := v_ret_item.security_received_quantity - v_classified_total;
          IF v_shortfall > 0 THEN
            v_has_discrepancy := true;
            v_total_shortfall := v_total_shortfall + v_shortfall;
            v_disc_seq := nextval('tcems_private.return_discrepancy_ref_seq');
            v_disc_ref := 'TC-DISC-' || lpad(v_disc_seq::text, 6, '0');

            IF v_ret_item.source_state = 'Released' THEN
              UPDATE public.equipment_request_allocations
              SET pending_return_released_qty = pending_return_released_qty - v_shortfall,
                  discrepancy_pending_qty = discrepancy_pending_qty + v_shortfall
              WHERE id = v_alloc.id;
            ELSE
              UPDATE public.equipment_request_allocations
              SET pending_return_installed_qty = pending_return_installed_qty - v_shortfall,
                  discrepancy_pending_qty = discrepancy_pending_qty + v_shortfall
              WHERE id = v_alloc.id;
            END IF;

            INSERT INTO public.return_discrepancies (
              discrepancy_ref,
              return_id,
              return_item_id,
              allocation_id,
              equipment_item_id,
              request_id,
              asset_id,
              equipment_name,
              tracking_mode,
              source_state,
              security_received_quantity,
              stock_confirmed_quantity,
              discrepancy_quantity,
              status,
              reported_by,
              reported_by_code,
              reported_by_name,
              discrepancy_reason,
              responsible_party
            ) VALUES (
              v_disc_ref,
              v_ret.id,
              v_ret_item.id,
              v_alloc.id,
              v_item.id,
              v_req.id,
              v_ret_item.asset_id,
              v_ret_item.equipment_name,
              v_ret_item.tracking_mode,
              v_ret_item.source_state,
              v_ret_item.security_received_quantity,
              v_classified_total,
              v_shortfall,
              'Open',
              v_actor.id,
              v_actor.employee_code,
              v_actor.full_name,
              v_item_disc,
              v_ret.returner_name
            );

            v_discrepancy_parts := array_append(
              v_discrepancy_parts,
              format('%s (%s): Security received %s, warehouse confirmed %s (%s unit(s) held in Pending Return)', v_disc_ref, v_ret_item.asset_id, v_ret_item.security_received_quantity, v_classified_total, v_shortfall)
            );

            PERFORM tcems_private.enter_inventory_rpc('confirm_return_discrepancy_hold', true);
            BEGIN
              IF v_item.tracking_mode = 'serialized' THEN
                UPDATE public.equipment_items
                SET current_custodian_type = 'Return Discrepancy Hold',
                    current_custodian_name = format('Discrepancy Hold (%s)', v_disc_ref),
                    updated_by = v_actor.id
                WHERE id = v_item.id;
              END IF;

              INSERT INTO public.stock_movements (
                equipment_item_id, asset_id, movement_type, quantity_delta, quantity_after,
                previous_status, new_status, previous_location, new_location,
                previous_condition, new_condition, performed_by, performed_by_email, performed_by_role, reason
              ) VALUES (
                v_item.id, v_item.asset_id, 'RETURN_DISCREPANCY_HELD', 0, v_item.quantity,
                'Pending Return', 'Pending Return', v_item.current_location, v_item.current_location,
                v_item.condition, v_item.condition, v_actor.id, v_actor.email, v_actor.role::text,
                format('%s (%s) — %s unit(s) received at gate but missing from warehouse count; held in Pending Return: %s', v_disc_ref, v_ret.return_ref, v_shortfall, v_item_disc)
              );

              PERFORM tcems_private.exit_inventory_rpc();
            EXCEPTION
              WHEN OTHERS THEN
                PERFORM tcems_private.exit_inventory_rpc();
                RAISE;
            END;
          END IF;

          IF v_classified_total > 0 THEN
            IF v_item.tracking_mode = 'serialized' THEN
              IF v_classified_total <> 1 THEN
                RAISE EXCEPTION 'Serialized asset % must be classified into exactly one status (Available, Under Maintenance, or Faulty).', v_item.asset_id;
              END IF;
              IF v_avail_qty = 1 THEN
                v_target_status := 'Available';
                v_mov_type := 'RETURN_TO_AVAILABLE';
                v_selected_cond := v_avail_cond;
                v_selected_loc := v_avail_loc;
              ELSIF v_maint_qty = 1 THEN
                v_target_status := 'Under Maintenance';
                v_mov_type := 'RETURN_TO_MAINTENANCE';
                v_selected_cond := v_maint_cond;
                v_selected_loc := v_maint_loc;
              ELSE
                v_target_status := 'Faulty';
                v_mov_type := 'RETURN_TO_FAULTY';
                v_selected_cond := v_faulty_cond;
                v_selected_loc := v_faulty_loc;
              END IF;

              PERFORM tcems_private.transition_serialized_phase3(
                v_item.id,
                'Pending Return',
                v_target_status,
                v_mov_type,
                format('%s — Stock Controller %s confirmed return receipt as %s (%s) at %s', v_ret.return_ref, v_actor.employee_code, v_target_status::text, v_selected_cond::text, v_selected_loc),
                v_actor.id,
                'confirm_equipment_return_receipt',
                v_selected_loc,
                v_selected_cond,
                NULL,
                CASE
                  WHEN v_target_status = 'Available' THEN 'Warehouse'
                  WHEN v_target_status = 'Under Maintenance' THEN 'Maintenance Bay'
                  ELSE 'Faulty / Quarantine'
                END,
                v_selected_loc,
                NULL,
                NULL,
                NULL,
                true
              );
            ELSE
              IF v_avail_qty > 0 THEN
                PERFORM tcems_private.settle_quantity_return_phase3(
                  v_item.id,
                  'Available',
                  v_avail_qty,
                  'RETURN_TO_AVAILABLE',
                  format('%s — Confirmed %s unit(s) Available (%s) at %s', v_ret.return_ref, v_avail_qty, v_avail_cond::text, v_avail_loc),
                  v_actor.id,
                  v_avail_loc,
                  v_avail_cond
                );
              END IF;
              IF v_maint_qty > 0 THEN
                PERFORM tcems_private.settle_quantity_return_phase3(
                  v_item.id,
                  'Under Maintenance',
                  v_maint_qty,
                  'RETURN_TO_MAINTENANCE',
                  format('%s — Classified %s unit(s) Under Maintenance (%s) at %s', v_ret.return_ref, v_maint_qty, v_maint_cond::text, v_maint_loc),
                  v_actor.id,
                  v_maint_loc,
                  v_maint_cond
                );
              END IF;
              IF v_faulty_qty > 0 THEN
                PERFORM tcems_private.settle_quantity_return_phase3(
                  v_item.id,
                  'Faulty',
                  v_faulty_qty,
                  'RETURN_TO_FAULTY',
                  format('%s — Classified %s unit(s) Faulty (%s) at %s', v_ret.return_ref, v_faulty_qty, v_faulty_cond::text, v_faulty_loc),
                  v_actor.id,
                  v_faulty_loc,
                  v_faulty_cond
                );
              END IF;
            END IF;

            -- Update allocation counters & release uq_active_serialized_allocation when fully settled
            v_from_rel := CASE WHEN v_ret_item.source_state = 'Released' THEN v_classified_total ELSE 0 END;
            v_from_inst := CASE WHEN v_ret_item.source_state = 'Installed' THEN v_classified_total ELSE 0 END;

            UPDATE public.equipment_request_allocations
            SET pending_return_released_qty = pending_return_released_qty - v_from_rel,
                pending_return_installed_qty = pending_return_installed_qty - v_from_inst,
                returned_total_qty = returned_total_qty + v_classified_total,
                allocation_status = CASE
                  WHEN (returned_total_qty + v_classified_total) >= allocated_quantity THEN 'Returned'
                  ELSE allocation_status
                END
            WHERE id = v_alloc.id;
          END IF;

          UPDATE public.equipment_return_items
          SET stock_confirmed_quantity = v_classified_total,
              classified_available_qty = v_avail_qty,
              classified_maintenance_qty = v_maint_qty,
              classified_faulty_qty = v_faulty_qty,
              actual_condition = v_actual_cond,
              storage_location = v_storage_loc,
              available_condition = v_avail_cond,
              available_storage_location = v_avail_loc,
              maintenance_condition = v_maint_cond,
              maintenance_storage_location = v_maint_loc,
              faulty_condition = v_faulty_cond,
              faulty_storage_location = v_faulty_loc,
              discrepancy_notes = trim(both '; ' from concat_ws('; ', NULLIF(discrepancy_notes, ''), NULLIF(v_item_disc, ''))),
              stock_inspection_notes = v_item_notes
          WHERE id = v_ret_item.id;

          v_total_avail := v_total_avail + v_avail_qty;
          v_total_maint := v_total_maint + v_maint_qty;
          v_total_faulty := v_total_faulty + v_faulty_qty;
        END IF;
      END LOOP;

      IF NOT v_match_found THEN
        RAISE EXCEPTION 'Received return item % is missing from Stock Controller confirmation.', v_ret_item.asset_id;
      END IF;
    END LOOP;

    IF v_expected_items = 0 OR v_expected_items <> array_length(v_seen_ids, 1) THEN
      RAISE EXCEPTION 'Stock Controller confirmation entries do not match Security-verified return items for %.', v_ret.return_ref;
    END IF;

    UPDATE public.equipment_returns
    SET status = CASE WHEN v_has_discrepancy THEN 'Completed with Discrepancy'::public.equipment_return_status ELSE 'Completed'::public.equipment_return_status END,
        has_discrepancy = v_has_discrepancy,
        discrepancy_summary = array_to_string(v_discrepancy_parts, '; '),
        stock_confirmed_by = v_actor.id,
        stock_confirmed_by_code = v_actor.employee_code,
        stock_confirmed_by_name = v_actor.full_name,
        stock_confirmed_by_designation = format('%s (%s)', v_actor.job_title, v_actor.role::text),
        stock_confirmed_at = v_completed_at,
        completed_at = v_completed_at,
        remarks = CASE
          WHEN length(trim(COALESCE(p_inspection_notes, ''))) > 0
            THEN trim(both ' | ' from concat_ws(' | ', NULLIF(remarks, ''), 'Stock Inspection: ' || trim(p_inspection_notes)))
          ELSE remarks
        END
    WHERE id = v_ret.id
    RETURNING * INTO v_updated_ret;

    INSERT INTO public.audit_logs (
      actor_id, actor_email, actor_role, target_department_id, action, summary, previous_values, new_values
    ) VALUES (
      v_actor.id,
      v_actor.email,
      v_actor.role::text,
      v_req.department_id,
      'RETURN_STOCK_CONFIRMED',
      format('Stock Controller %s (%s) confirmed return %s (Available: %s, Maintenance: %s, Faulty: %s, Discrepancy Hold: %s).', v_actor.full_name, v_actor.employee_code, v_ret.return_ref, v_total_avail, v_total_maint, v_total_faulty, v_total_shortfall),
      jsonb_build_object('status', 'Awaiting Stock Confirmation'),
      jsonb_build_object(
        'return_ref', v_ret.return_ref,
        'status', v_updated_ret.status::text,
        'available_qty', v_total_avail,
        'under_maintenance_qty', v_total_maint,
        'faulty_qty', v_total_faulty,
        'discrepancy_hold_qty', v_total_shortfall,
        'has_discrepancy', v_has_discrepancy
      )
    );

    IF v_has_discrepancy THEN
      INSERT INTO public.audit_logs (
        actor_id, actor_email, actor_role, target_department_id, action, summary, new_values
      ) VALUES (
        v_actor.id,
        v_actor.email,
        v_actor.role::text,
        v_req.department_id,
        'RETURN_DISCREPANCY_RECORDED',
        format('Return discrepancy recorded on %s (%s): %s', v_ret.return_ref, v_req.request_ref, v_updated_ret.discrepancy_summary),
        jsonb_build_object('return_ref', v_ret.return_ref, 'discrepancy_summary', v_updated_ret.discrepancy_summary, 'discrepancy_hold_qty', v_total_shortfall)
      );
    END IF;

    -- Notify Finance Manager & Managing Director ONLY now that Security AND Stock confirmation are complete
    PERFORM tcems_private.notify_role_recipients(
      ARRAY['Finance Manager', 'Managing Director']::public.tcems_role[],
      NULL,
      CASE WHEN v_has_discrepancy THEN 'RETURN_DISCREPANCY'::public.notification_type ELSE 'RETURN_COMPLETED'::public.notification_type END,
      format('Equipment Return Completed: %s', v_ret.return_ref),
      format(
        'Return %s (%s / %s) verified by Security (%s) and confirmed by Stock Controller (%s). Classified: %s Available, %s Under Maintenance, %s Faulty%s.%s',
        v_ret.return_ref,
        v_req.request_ref,
        v_ret.gate_pass_number,
        COALESCE(v_ret.security_verified_by_name, 'Security'),
        v_actor.full_name,
        v_total_avail,
        v_total_maint,
        v_total_faulty,
        CASE WHEN v_total_shortfall > 0 THEN format(', %s Held in Pending Return Discrepancy', v_total_shortfall) ELSE '' END,
        CASE WHEN v_has_discrepancy THEN ' Discrepancy: ' || v_updated_ret.discrepancy_summary ELSE '' END
      ),
      v_req.id,
      v_ret.gate_pass_id
    );

    -- Notify original requester & return initiator
    PERFORM tcems_private.notify_single_recipient(
      v_ret.original_requester_id,
      CASE WHEN v_has_discrepancy THEN 'RETURN_DISCREPANCY'::public.notification_type ELSE 'RETURN_COMPLETED'::public.notification_type END,
      format('Return Confirmed in Warehouse: %s', v_ret.return_ref),
      format('Your equipment return %s (%s) was received by Stock Controller %s (%s Available, %s Maintenance, %s Faulty%s).', v_ret.return_ref, v_req.request_ref, v_actor.full_name, v_total_avail, v_total_maint, v_total_faulty, CASE WHEN v_total_shortfall > 0 THEN format(', %s Held in Discrepancy', v_total_shortfall) ELSE '' END),
      v_req.id,
      v_ret.gate_pass_id
    );

    IF v_ret.initiated_by <> v_ret.original_requester_id THEN
      PERFORM tcems_private.notify_single_recipient(
        v_ret.initiated_by,
        CASE WHEN v_has_discrepancy THEN 'RETURN_DISCREPANCY'::public.notification_type ELSE 'RETURN_COMPLETED'::public.notification_type END,
        format('Return Confirmed in Warehouse: %s', v_ret.return_ref),
        format('Equipment return %s (%s) was received by Stock Controller %s (%s Available, %s Maintenance, %s Faulty%s).', v_ret.return_ref, v_req.request_ref, v_actor.full_name, v_total_avail, v_total_maint, v_total_faulty, CASE WHEN v_total_shortfall > 0 THEN format(', %s Held in Discrepancy', v_total_shortfall) ELSE '' END),
        v_req.id,
        v_ret.gate_pass_id
      );
    END IF;

    IF v_has_discrepancy THEN
      PERFORM tcems_private.notify_role_recipients(
        ARRAY['Administrator', 'Security Officer']::public.tcems_role[],
        v_actor.id,
        'RETURN_DISCREPANCY',
        format('Return Discrepancy Alert: %s', v_ret.return_ref),
        format('Discrepancy recorded on %s (%s): %s', v_ret.return_ref, v_req.request_ref, v_updated_ret.discrepancy_summary),
        v_req.id,
        v_ret.gate_pass_id
      );
    END IF;

    UPDATE public.notifications
    SET return_id = v_ret.id
    WHERE request_id = v_req.id
      AND type IN ('RETURN_COMPLETED', 'RETURN_DISCREPANCY')
      AND return_id IS NULL;

    PERFORM tcems_private.exit_workflow_rpc();
    RETURN v_updated_ret;
  EXCEPTION
    WHEN OTHERS THEN
      PERFORM tcems_private.exit_workflow_rpc();
      RAISE;
  END;
END;
$$;

-- 12C-2. Resolve Open Warehouse Return Discrepancy (Stock Controller OR Administrator only)
--        Finalizes items held in Pending Return strictly via physical recovery (write-offs disabled pending T-Connect policy).
CREATE OR REPLACE FUNCTION public.resolve_return_discrepancy(
  p_discrepancy_id uuid,
  p_disposition text,
  p_resolution_notes text,
  p_actual_condition public.equipment_condition DEFAULT NULL,
  p_storage_location text DEFAULT NULL
)
RETURNS public.return_discrepancies
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_actor public.employees;
  v_disc_req_id uuid;
  v_req public.equipment_requests;
  v_ret public.equipment_returns;
  v_disc public.return_discrepancies;
  v_updated_disc public.return_discrepancies;
  v_alloc public.equipment_request_allocations;
  v_item public.equipment_items;
  v_clean_notes text;
  v_clean_loc text;
  v_target_status public.equipment_status;
  v_mov_type public.stock_movement_type;
  v_resolved_at timestamptz := now();
  v_avail_qty integer := 0;
  v_maint_qty integer := 0;
  v_faulty_qty integer := 0;
BEGIN
  v_actor := tcems_private.assert_authenticated_employee_context();

  IF v_actor.role NOT IN ('Stock Controller', 'Administrator') THEN
    RAISE EXCEPTION 'Permission denied: only Stock Controllers or Administrators can resolve warehouse return discrepancies.';
  END IF;
  IF p_discrepancy_id IS NULL THEN
    RAISE EXCEPTION 'Discrepancy identifier is required.';
  END IF;
  IF p_disposition = 'Confirmed Lost / Written Off' THEN
    RAISE EXCEPTION 'Permanent equipment write-off is disabled: T-Connect has not authorized a write-off policy. Missing equipment must remain in controlled discrepancy reconciliation (Pending Return) until physically recovered or resolved under a future authorized policy.';
  END IF;
  IF COALESCE(p_disposition, '') NOT IN (
    'Recovered to Available',
    'Recovered to Maintenance',
    'Recovered to Faulty'
  ) THEN
    RAISE EXCEPTION 'Invalid discrepancy resolution disposition: %.', COALESCE(p_disposition, '');
  END IF;

  v_clean_notes := trim(COALESCE(p_resolution_notes, ''));
  IF length(v_clean_notes) < 3 THEN
    RAISE EXCEPTION 'Resolution notes are required (minimum 3 characters).';
  END IF;

  v_clean_loc := trim(COALESCE(p_storage_location, ''));

  IF p_actual_condition IS NULL THEN
    RAISE EXCEPTION 'Actual inspected condition is required when recovering discrepancy equipment.';
  END IF;
  IF length(v_clean_loc) < 2 THEN
    RAISE EXCEPTION 'Warehouse storage location is required when recovering discrepancy equipment.';
  END IF;
  IF p_disposition = 'Recovered to Available' AND p_actual_condition = 'Damaged' THEN
    RAISE EXCEPTION 'Damaged equipment blocked: Damaged items cannot be recovered to Available stock.';
  END IF;

  SELECT request_id INTO v_disc_req_id
  FROM public.return_discrepancies
  WHERE id = p_discrepancy_id;

  IF v_disc_req_id IS NULL THEN
    RAISE EXCEPTION 'Return discrepancy record not found.';
  END IF;

  -- Canonical Lock Order Step 1: equipment_requests
  SELECT * INTO v_req
  FROM public.equipment_requests
  WHERE id = v_disc_req_id
  FOR UPDATE;

  -- Canonical Lock Order Step 3: equipment_returns
  SELECT * INTO v_ret
  FROM public.equipment_returns
  WHERE id = (SELECT return_id FROM public.return_discrepancies WHERE id = p_discrepancy_id)
  FOR UPDATE;

  -- Lock discrepancy record
  SELECT * INTO v_disc
  FROM public.return_discrepancies
  WHERE id = p_discrepancy_id
  FOR UPDATE;

  IF v_disc.status <> 'Open' THEN
    RAISE EXCEPTION 'Return discrepancy % is already resolved.', v_disc.discrepancy_ref;
  END IF;

  PERFORM tcems_private.enter_workflow_rpc('resolve_return_discrepancy');

  BEGIN
    -- Canonical Lock Order Step 6: equipment_request_allocations
    SELECT * INTO v_alloc
    FROM public.equipment_request_allocations
    WHERE id = v_disc.allocation_id
    FOR UPDATE;

    -- Canonical Lock Order Step 7: equipment_return_items
    PERFORM id
    FROM public.equipment_return_items
    WHERE id = v_disc.return_item_id
    FOR UPDATE;

    -- Canonical Lock Order Step 8: equipment_items
    SELECT * INTO v_item
    FROM public.equipment_items
    WHERE id = v_disc.equipment_item_id
    FOR UPDATE;

    IF v_alloc.discrepancy_pending_qty < v_disc.discrepancy_quantity THEN
      RAISE EXCEPTION 'Discrepancy allocation balance mismatch on % (% < %).', v_disc.discrepancy_ref, v_alloc.discrepancy_pending_qty, v_disc.discrepancy_quantity;
    END IF;

    IF p_disposition = 'Recovered to Available' THEN
      v_target_status := 'Available';
      v_mov_type := 'RETURN_TO_AVAILABLE';
      v_avail_qty := v_disc.discrepancy_quantity;
    ELSIF p_disposition = 'Recovered to Maintenance' THEN
      v_target_status := 'Under Maintenance';
      v_mov_type := 'RETURN_TO_MAINTENANCE';
      v_maint_qty := v_disc.discrepancy_quantity;
    ELSE
      v_target_status := 'Faulty';
      v_mov_type := 'RETURN_TO_FAULTY';
      v_faulty_qty := v_disc.discrepancy_quantity;
    END IF;

    IF v_item.tracking_mode = 'serialized' THEN
      PERFORM tcems_private.transition_serialized_phase3(
        v_item.id,
        'Pending Return',
        v_target_status,
        v_mov_type,
        format('%s (%s) — Discrepancy resolved (%s) at %s: %s', v_disc.discrepancy_ref, v_ret.return_ref, p_disposition, v_clean_loc, v_clean_notes),
        v_actor.id,
        'resolve_return_discrepancy',
        v_clean_loc,
        p_actual_condition,
        NULL,
        CASE
          WHEN v_target_status = 'Available' THEN 'Warehouse'
          WHEN v_target_status = 'Under Maintenance' THEN 'Maintenance Bay'
          ELSE 'Faulty / Quarantine'
        END,
        v_clean_loc,
        NULL,
        NULL,
        NULL,
        true
      );
    ELSE
      PERFORM tcems_private.settle_quantity_return_phase3(
        v_item.id,
        v_target_status,
        v_disc.discrepancy_quantity,
        v_mov_type,
        format('%s (%s) — Discrepancy resolved (%s): %s', v_disc.discrepancy_ref, v_ret.return_ref, p_disposition, v_clean_notes),
        v_actor.id,
        v_clean_loc,
        p_actual_condition
      );
    END IF;

    UPDATE public.equipment_return_items
    SET stock_confirmed_quantity = COALESCE(stock_confirmed_quantity, 0) + v_disc.discrepancy_quantity,
        classified_available_qty = classified_available_qty + v_avail_qty,
        classified_maintenance_qty = classified_maintenance_qty + v_maint_qty,
        classified_faulty_qty = classified_faulty_qty + v_faulty_qty,
        actual_condition = COALESCE(actual_condition, p_actual_condition),
        storage_location = COALESCE(NULLIF(storage_location, ''), v_clean_loc),
        available_condition = CASE WHEN v_avail_qty > 0 THEN COALESCE(available_condition, p_actual_condition) ELSE available_condition END,
        available_storage_location = CASE WHEN v_avail_qty > 0 THEN COALESCE(NULLIF(available_storage_location, ''), v_clean_loc) ELSE available_storage_location END,
        maintenance_condition = CASE WHEN v_maint_qty > 0 THEN COALESCE(maintenance_condition, p_actual_condition) ELSE maintenance_condition END,
        maintenance_storage_location = CASE WHEN v_maint_qty > 0 THEN COALESCE(NULLIF(maintenance_storage_location, ''), v_clean_loc) ELSE maintenance_storage_location END,
        faulty_condition = CASE WHEN v_faulty_qty > 0 THEN COALESCE(faulty_condition, p_actual_condition) ELSE faulty_condition END,
        faulty_storage_location = CASE WHEN v_faulty_qty > 0 THEN COALESCE(NULLIF(faulty_storage_location, ''), v_clean_loc) ELSE faulty_storage_location END,
        discrepancy_notes = trim(both '; ' from concat_ws('; ', NULLIF(discrepancy_notes, ''), format('%s Resolved (%s): %s', v_disc.discrepancy_ref, p_disposition, v_clean_notes)))
    WHERE id = v_disc.return_item_id;

    UPDATE public.equipment_request_allocations
    SET discrepancy_pending_qty = discrepancy_pending_qty - v_disc.discrepancy_quantity,
        returned_total_qty = returned_total_qty + v_disc.discrepancy_quantity,
        allocation_status = CASE
          WHEN (returned_total_qty + v_disc.discrepancy_quantity) >= allocated_quantity THEN 'Returned'
          ELSE allocation_status
        END
    WHERE id = v_alloc.id;

    UPDATE public.return_discrepancies
    SET status = 'Resolved',
        resolved_by = v_actor.id,
        resolved_by_code = v_actor.employee_code,
        resolved_by_name = v_actor.full_name,
        resolved_at = v_resolved_at,
        resolution_disposition = p_disposition,
        resolution_notes = v_clean_notes,
        resolved_available_qty = v_avail_qty,
        resolved_maintenance_qty = v_maint_qty,
        resolved_faulty_qty = v_faulty_qty,
        resolved_written_off_qty = 0,
        actual_condition = p_actual_condition,
        storage_location = v_clean_loc
    WHERE id = v_disc.id
    RETURNING * INTO v_updated_disc;

    INSERT INTO public.audit_logs (
      actor_id, actor_email, actor_role, target_department_id, action, summary, previous_values, new_values
    ) VALUES (
      v_actor.id,
      v_actor.email,
      v_actor.role::text,
      v_req.department_id,
      'RETURN_DISCREPANCY_RESOLVED',
      format('%s (%s) resolved return discrepancy %s (%s on %s) as %s (%s unit(s)): %s', v_actor.full_name, v_actor.employee_code, v_disc.discrepancy_ref, v_disc.asset_id, v_ret.return_ref, p_disposition, v_disc.discrepancy_quantity, v_clean_notes),
      jsonb_build_object('status', 'Open', 'discrepancy_quantity', v_disc.discrepancy_quantity),
      jsonb_build_object(
        'discrepancy_ref', v_disc.discrepancy_ref,
        'status', 'Resolved',
        'resolution_disposition', p_disposition,
        'resolved_available_qty', v_avail_qty,
        'resolved_maintenance_qty', v_maint_qty,
        'resolved_faulty_qty', v_faulty_qty,
        'resolved_written_off_qty', 0
      )
    );

    PERFORM tcems_private.notify_role_recipients(
      ARRAY['Stock Controller', 'Finance Manager', 'Managing Director', 'Administrator']::public.tcems_role[],
      v_actor.id,
      'RETURN_DISCREPANCY_RESOLVED',
      format('Return Discrepancy Resolved: %s', v_disc.discrepancy_ref),
      format('%s resolved %s (%s on %s) as %s (%s unit(s)): %s', v_actor.full_name, v_disc.discrepancy_ref, v_disc.asset_id, v_ret.return_ref, p_disposition, v_disc.discrepancy_quantity, v_clean_notes),
      v_req.id,
      v_ret.gate_pass_id
    );

    IF v_ret.original_requester_id <> v_actor.id THEN
      PERFORM tcems_private.notify_single_recipient(
        v_ret.original_requester_id,
        'RETURN_DISCREPANCY_RESOLVED',
        format('Return Discrepancy Resolved: %s', v_disc.discrepancy_ref),
        format('Return discrepancy %s (%s on %s) was resolved as %s.', v_disc.discrepancy_ref, v_disc.asset_id, v_ret.return_ref, p_disposition),
        v_req.id,
        v_ret.gate_pass_id
      );
    END IF;

    UPDATE public.notifications
    SET return_id = v_ret.id
    WHERE request_id = v_req.id
      AND type = 'RETURN_DISCREPANCY_RESOLVED'
      AND return_id IS NULL;

    PERFORM tcems_private.exit_workflow_rpc();
    RETURN v_updated_disc;
  EXCEPTION
    WHEN OTHERS THEN
      PERFORM tcems_private.exit_workflow_rpc();
      RAISE;
  END;
END;
$$;

-- 12D. Technician Installation & Activation Close-out (Released -> Installed)
--      Supports partial installations, prevents overlapping installation/return quantities,
--      rejects future dates and inconsistent outcome/activation pairs,
--      records distinct deployment location, and preserves immutable baseline + event history.
CREATE OR REPLACE FUNCTION public.record_equipment_installation(
  p_request_id uuid,
  p_installation_date date,
  p_activation_date date DEFAULT NULL,
  p_actual_installation_location text DEFAULT '',
  p_outcome public.installation_outcome DEFAULT 'Completed & Activated',
  p_technical_remarks text DEFAULT '',
  p_installer_confirmed boolean DEFAULT false,
  p_items jsonb DEFAULT '[]'::jsonb
)
RETURNS public.equipment_installations
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_actor public.employees;
  v_req public.equipment_requests;
  v_gp public.digital_gate_passes;
  v_inst public.equipment_installations;
  v_alloc public.equipment_request_allocations;
  v_item public.equipment_items;
  v_entry jsonb;
  v_alloc_id uuid;
  v_qty integer;
  v_item_notes text;
  v_seen_ids uuid[] := ARRAY[]::uuid[];
  v_item_ids uuid[] := ARRAY[]::uuid[];
  v_next_seq bigint;
  v_inst_ref text;
  v_clean_loc text;
  v_clean_remarks text;
  v_total_units integer := 0;
BEGIN
  v_actor := tcems_private.assert_authenticated_employee_context();

  IF v_actor.role <> 'Technician' THEN
    RAISE EXCEPTION 'Permission denied: only authorized Technicians can record equipment installation completion.';
  END IF;
  IF p_request_id IS NULL THEN
    RAISE EXCEPTION 'Original equipment request identifier is required.';
  END IF;
  IF p_installation_date IS NULL THEN
    RAISE EXCEPTION 'Installation date is required.';
  END IF;
  IF p_installation_date > CURRENT_DATE THEN
    RAISE EXCEPTION 'Installation date cannot be in the future.';
  END IF;
  IF p_activation_date IS NOT NULL AND p_activation_date > CURRENT_DATE THEN
    RAISE EXCEPTION 'Activation date cannot be in the future.';
  END IF;
  IF p_activation_date IS NOT NULL AND p_activation_date < p_installation_date THEN
    RAISE EXCEPTION 'Activation date cannot be earlier than installation date.';
  END IF;
  IF p_outcome = 'Completed & Activated' AND p_activation_date IS NULL THEN
    RAISE EXCEPTION 'Activation date is required when installation outcome is Completed & Activated.';
  END IF;
  IF p_outcome = 'Installed - Pending Activation' AND p_activation_date IS NOT NULL THEN
    RAISE EXCEPTION 'Activation date must be omitted when installation outcome is Installed - Pending Activation.';
  END IF;

  v_clean_loc := trim(COALESCE(p_actual_installation_location, ''));
  IF length(v_clean_loc) < 2 THEN
    RAISE EXCEPTION 'Actual installation location is required.';
  END IF;
  IF p_installer_confirmed IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'Digital installer confirmation is required before completing installation close-out.';
  END IF;
  IF p_items IS NULL OR jsonb_typeof(p_items) IS DISTINCT FROM 'array' OR jsonb_array_length(p_items) = 0 THEN
    RAISE EXCEPTION 'Select at least one released equipment item and installed quantity.';
  END IF;

  v_clean_remarks := trim(COALESCE(p_technical_remarks, ''));

  FOR v_entry IN SELECT * FROM jsonb_array_elements(p_items)
  LOOP
    IF jsonb_typeof(v_entry) IS DISTINCT FROM 'object' THEN
      RAISE EXCEPTION 'Each installation item must be a valid JSON object.';
    END IF;
    IF COALESCE(v_entry->>'allocation_id', '') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$' THEN
      RAISE EXCEPTION 'Installation item references an invalid allocation_id.';
    END IF;
    IF COALESCE(v_entry->>'installed_quantity', '') !~ '^[0-9]+$' THEN
      RAISE EXCEPTION 'Installed quantity must be a positive integer.';
    END IF;
    v_alloc_id := (v_entry->>'allocation_id')::uuid;
    v_qty := (v_entry->>'installed_quantity')::integer;
    IF v_qty < 1 THEN
      RAISE EXCEPTION 'Installed quantity must be at least 1.';
    END IF;
    IF v_alloc_id = ANY(v_seen_ids) THEN
      RAISE EXCEPTION 'Duplicate allocation_id in installation close-out submission.';
    END IF;
    v_seen_ids := array_append(v_seen_ids, v_alloc_id);
  END LOOP;

  -- Canonical Lock Order Step 1: equipment_requests
  SELECT * INTO v_req
  FROM public.equipment_requests
  WHERE id = p_request_id
  FOR UPDATE;

  IF v_req IS NULL THEN
    RAISE EXCEPTION 'Equipment request not found.';
  END IF;
  IF v_req.status <> 'Released' THEN
    RAISE EXCEPTION 'Installation close-out blocked: request % is currently % and must be Released first.', v_req.request_ref, v_req.status::text;
  END IF;

  -- Canonical Lock Order Step 2: digital_gate_passes
  SELECT * INTO v_gp
  FROM public.digital_gate_passes
  WHERE request_id = v_req.id
    AND approval_revision = v_req.approval_revision
    AND status = 'Used'
  ORDER BY issued_at DESC
  LIMIT 1
  FOR UPDATE;

  IF v_gp IS NULL THEN
    RAISE EXCEPTION 'No verified Used Digital Gate Pass found for request %.', v_req.request_ref;
  END IF;

  PERFORM tcems_private.enter_workflow_rpc('record_equipment_installation');

  BEGIN
    -- Canonical Lock Order Step 6: equipment_request_allocations
    PERFORM id
    FROM public.equipment_request_allocations
    WHERE id = ANY(v_seen_ids)
    ORDER BY equipment_item_id ASC, id ASC
    FOR UPDATE;

    SELECT ARRAY(
      SELECT DISTINCT equipment_item_id
      FROM public.equipment_request_allocations
      WHERE id = ANY(v_seen_ids)
      ORDER BY equipment_item_id ASC
    ) INTO v_item_ids;

    IF v_item_ids IS NOT NULL AND array_length(v_item_ids, 1) > 0 THEN
      -- Canonical Lock Order Step 8: equipment_items
      PERFORM id
      FROM public.equipment_items
      WHERE id = ANY(v_item_ids)
      ORDER BY id ASC
      FOR UPDATE;
    END IF;

    v_next_seq := nextval('tcems_private.equipment_installation_ref_seq');
    v_inst_ref := 'TC-INST-' || lpad(v_next_seq::text, 6, '0');

    INSERT INTO public.equipment_installations (
      installation_ref,
      request_id,
      request_ref,
      gate_pass_id,
      gate_pass_number,
      client_or_recipient,
      actual_installation_location,
      installation_date,
      activation_date,
      outcome,
      initial_outcome,
      technical_remarks,
      installer_id,
      installer_employee_code,
      installer_name,
      installer_designation,
      installer_confirmed,
      activation_confirmed_by,
      activation_confirmed_by_code,
      activation_confirmed_by_name,
      activation_confirmed_by_designation,
      activation_confirmed_at,
      activation_remarks
    ) VALUES (
      v_inst_ref,
      v_req.id,
      v_req.request_ref,
      v_gp.id,
      v_gp.gate_pass_number,
      v_req.client_or_recipient,
      v_clean_loc,
      p_installation_date,
      p_activation_date,
      p_outcome,
      p_outcome,
      v_clean_remarks,
      v_actor.id,
      v_actor.employee_code,
      v_actor.full_name,
      format('%s (%s)', v_actor.job_title, v_actor.role::text),
      true,
      CASE WHEN p_outcome = 'Completed & Activated' THEN v_actor.id ELSE NULL END,
      CASE WHEN p_outcome = 'Completed & Activated' THEN v_actor.employee_code ELSE NULL END,
      CASE WHEN p_outcome = 'Completed & Activated' THEN v_actor.full_name ELSE NULL END,
      CASE WHEN p_outcome = 'Completed & Activated' THEN format('%s (%s)', v_actor.job_title, v_actor.role::text) ELSE NULL END,
      CASE WHEN p_outcome = 'Completed & Activated' THEN now() ELSE NULL END,
      CASE WHEN p_outcome = 'Completed & Activated' THEN v_clean_remarks ELSE '' END
    )
    RETURNING * INTO v_inst;

    INSERT INTO public.equipment_installation_events (
      installation_id,
      event_type,
      outcome,
      activation_date,
      actor_id,
      actor_employee_code,
      actor_name,
      actor_designation,
      notes
    ) VALUES (
      v_inst.id,
      'INSTALLATION_RECORDED',
      p_outcome,
      p_activation_date,
      v_actor.id,
      v_actor.employee_code,
      v_actor.full_name,
      format('%s (%s)', v_actor.job_title, v_actor.role::text),
      v_clean_remarks
    );

    FOR v_entry IN SELECT * FROM jsonb_array_elements(p_items)
    LOOP
      v_alloc_id := (v_entry->>'allocation_id')::uuid;
      v_qty := (v_entry->>'installed_quantity')::integer;
      v_item_notes := trim(COALESCE(v_entry->>'item_notes', ''));

      SELECT * INTO v_alloc
      FROM public.equipment_request_allocations
      WHERE id = v_alloc_id
        AND request_id = v_req.id
        AND approval_revision = v_gp.approval_revision;

      IF v_alloc IS NULL THEN
        RAISE EXCEPTION 'Allocation does not belong to released request %.', v_req.request_ref;
      END IF;
      IF v_alloc.allocation_status <> 'Released' THEN
        RAISE EXCEPTION 'Installation blocked: allocation for % has status %.', v_alloc.asset_id, v_alloc.allocation_status;
      END IF;
      IF v_qty > v_alloc.released_outstanding_qty THEN
        RAISE EXCEPTION 'Overlapping installation/return quantity blocked on %: attempted to install % unit(s), only % outstanding Released unit(s) remain.', v_alloc.asset_id, v_qty, v_alloc.released_outstanding_qty;
      END IF;

      SELECT * INTO v_item FROM public.equipment_items WHERE id = v_alloc.equipment_item_id;

      UPDATE public.equipment_request_allocations
      SET released_outstanding_qty = released_outstanding_qty - v_qty,
          installed_active_qty = installed_active_qty + v_qty
      WHERE id = v_alloc.id;

      IF v_item.tracking_mode = 'serialized' THEN
        IF v_qty <> 1 THEN
          RAISE EXCEPTION 'Serialized asset % must have installed quantity = 1.', v_item.asset_id;
        END IF;
        PERFORM tcems_private.transition_serialized_phase3(
          v_item.id,
          'Released',
          'Installed',
          'EQUIPMENT_INSTALLED',
          format('%s (%s / %s) — Installed at %s (%s) by Technician %s', v_inst.installation_ref, v_req.request_ref, v_gp.gate_pass_number, v_clean_loc, p_outcome::text, v_actor.employee_code),
          v_actor.id,
          'record_equipment_installation',
          NULL,
          NULL,
          v_clean_loc,
          'Client Site',
          v_req.client_or_recipient,
          v_actor.id,
          v_req.id,
          v_gp.id,
          false
        );
      ELSE
        PERFORM tcems_private.transition_quantity_phase3(
          v_item.id,
          'Released',
          'Installed',
          v_qty,
          'EQUIPMENT_INSTALLED',
          format('%s (%s / %s) — Installed %s unit(s) at %s by %s', v_inst.installation_ref, v_req.request_ref, v_gp.gate_pass_number, v_qty, v_clean_loc, v_actor.employee_code),
          v_actor.id,
          NULL,
          NULL
        );
      END IF;

      INSERT INTO public.equipment_installation_items (
        installation_id,
        allocation_id,
        equipment_item_id,
        asset_id,
        equipment_name,
        tracking_mode,
        kit_serial_number,
        ut_id,
        router_serial_number,
        installed_quantity,
        item_notes
      ) VALUES (
        v_inst.id,
        v_alloc.id,
        v_alloc.equipment_item_id,
        v_alloc.asset_id,
        v_alloc.equipment_name,
        v_alloc.tracking_mode,
        v_alloc.kit_serial_number,
        v_alloc.ut_id,
        v_alloc.router_serial_number,
        v_qty,
        v_item_notes
      );

      v_total_units := v_total_units + v_qty;
    END LOOP;

    INSERT INTO public.audit_logs (
      actor_id, actor_email, actor_role, target_department_id, action, summary, new_values
    ) VALUES (
      v_actor.id,
      v_actor.email,
      v_actor.role::text,
      v_req.department_id,
      'EQUIPMENT_INSTALLED',
      format('Technician %s (%s) recorded installation %s for %s (%s unit(s) at %s · %s).', v_actor.full_name, v_actor.employee_code, v_inst.installation_ref, v_req.request_ref, v_total_units, v_clean_loc, p_outcome::text),
      jsonb_build_object(
        'installation_ref', v_inst.installation_ref,
        'request_ref', v_req.request_ref,
        'gate_pass_number', v_gp.gate_pass_number,
        'location', v_clean_loc,
        'outcome', p_outcome::text,
        'total_units', v_total_units
      )
    );

    PERFORM tcems_private.notify_single_recipient(
      v_req.requester_id,
      'EQUIPMENT_INSTALLED',
      format('Installation Recorded: %s', v_inst.installation_ref),
      format('Technician %s recorded %s for %s (%s unit(s) at %s · %s).', v_actor.full_name, v_inst.installation_ref, v_req.request_ref, v_total_units, v_clean_loc, p_outcome::text),
      v_req.id,
      v_gp.id
    );

    PERFORM tcems_private.notify_role_recipients(
      ARRAY['Stock Controller', 'Finance Manager', 'Managing Director']::public.tcems_role[],
      v_actor.id,
      'EQUIPMENT_INSTALLED',
      format('Installation Completed: %s', v_inst.installation_ref),
      format('Technician %s completed installation %s (%s unit(s) for %s at %s · %s).', v_actor.full_name, v_inst.installation_ref, v_total_units, v_req.client_or_recipient, v_clean_loc, p_outcome::text),
      v_req.id,
      v_gp.id
    );

    UPDATE public.notifications
    SET installation_id = v_inst.id
    WHERE request_id = v_req.id
      AND type = 'EQUIPMENT_INSTALLED'
      AND installation_id IS NULL;

    PERFORM tcems_private.exit_workflow_rpc();
    RETURN v_inst;
  EXCEPTION
    WHEN OTHERS THEN
      PERFORM tcems_private.exit_workflow_rpc();
      RAISE;
  END;
END;
$$;

-- 12D-2. Technician Activation Confirmation (Installed - Pending Activation -> Completed & Activated)
--        Preserves immutable baseline installation record and appends an ACTIVATION_CONFIRMED event.
CREATE OR REPLACE FUNCTION public.confirm_installation_activation(
  p_installation_id uuid,
  p_activation_date date,
  p_activation_remarks text DEFAULT ''
)
RETURNS public.equipment_installations
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_actor public.employees;
  v_inst_req_id uuid;
  v_req public.equipment_requests;
  v_inst public.equipment_installations;
  v_updated_inst public.equipment_installations;
  v_clean_remarks text;
  v_confirmed_at timestamptz := now();
BEGIN
  v_actor := tcems_private.assert_authenticated_employee_context();

  IF v_actor.role <> 'Technician' THEN
    RAISE EXCEPTION 'Permission denied: only authorized Technicians can confirm equipment activation.';
  END IF;
  IF p_installation_id IS NULL THEN
    RAISE EXCEPTION 'Installation identifier is required.';
  END IF;
  IF p_activation_date IS NULL THEN
    RAISE EXCEPTION 'Activation date is required.';
  END IF;
  IF p_activation_date > CURRENT_DATE THEN
    RAISE EXCEPTION 'Activation date cannot be in the future.';
  END IF;

  v_clean_remarks := trim(COALESCE(p_activation_remarks, ''));

  SELECT request_id INTO v_inst_req_id
  FROM public.equipment_installations
  WHERE id = p_installation_id;

  IF v_inst_req_id IS NULL THEN
    RAISE EXCEPTION 'Installation record not found.';
  END IF;

  -- Canonical Lock Order Step 1: equipment_requests
  SELECT * INTO v_req
  FROM public.equipment_requests
  WHERE id = v_inst_req_id
  FOR UPDATE;

  SELECT * INTO v_inst
  FROM public.equipment_installations
  WHERE id = p_installation_id
  FOR UPDATE;

  IF v_inst IS NULL THEN
    RAISE EXCEPTION 'Installation record not found.';
  END IF;
  IF v_inst.outcome <> 'Installed - Pending Activation' THEN
    RAISE EXCEPTION 'Activation confirmation blocked: installation % has outcome % and is not pending activation.', v_inst.installation_ref, v_inst.outcome::text;
  END IF;
  IF p_activation_date < v_inst.installation_date THEN
    RAISE EXCEPTION 'Activation date cannot be earlier than installation date (%).', v_inst.installation_date::text;
  END IF;

  PERFORM tcems_private.enter_workflow_rpc('confirm_installation_activation');

  BEGIN
    UPDATE public.equipment_installations
    SET outcome = 'Completed & Activated',
        activation_date = p_activation_date,
        activation_confirmed_by = v_actor.id,
        activation_confirmed_by_code = v_actor.employee_code,
        activation_confirmed_by_name = v_actor.full_name,
        activation_confirmed_by_designation = format('%s (%s)', v_actor.job_title, v_actor.role::text),
        activation_confirmed_at = v_confirmed_at,
        activation_remarks = v_clean_remarks
    WHERE id = v_inst.id
    RETURNING * INTO v_updated_inst;

    INSERT INTO public.equipment_installation_events (
      installation_id,
      event_type,
      outcome,
      activation_date,
      actor_id,
      actor_employee_code,
      actor_name,
      actor_designation,
      notes
    ) VALUES (
      v_inst.id,
      'ACTIVATION_CONFIRMED',
      'Completed & Activated',
      p_activation_date,
      v_actor.id,
      v_actor.employee_code,
      v_actor.full_name,
      format('%s (%s)', v_actor.job_title, v_actor.role::text),
      v_clean_remarks
    );

    INSERT INTO public.audit_logs (
      actor_id, actor_email, actor_role, target_department_id, action, summary, previous_values, new_values
    ) VALUES (
      v_actor.id,
      v_actor.email,
      v_actor.role::text,
      v_req.department_id,
      'EQUIPMENT_ACTIVATED',
      format('Technician %s (%s) confirmed activation for %s (%s at %s) on %s.', v_actor.full_name, v_actor.employee_code, v_inst.installation_ref, v_req.request_ref, v_inst.actual_installation_location, p_activation_date::text),
      jsonb_build_object('outcome', 'Installed - Pending Activation', 'activation_date', NULL),
      jsonb_build_object('installation_ref', v_inst.installation_ref, 'outcome', 'Completed & Activated', 'activation_date', p_activation_date)
    );

    PERFORM tcems_private.notify_single_recipient(
      v_req.requester_id,
      'EQUIPMENT_ACTIVATED',
      format('Equipment Activated: %s', v_inst.installation_ref),
      format('Technician %s confirmed activation for %s (%s at %s) on %s.', v_actor.full_name, v_inst.installation_ref, v_req.request_ref, v_inst.actual_installation_location, p_activation_date::text),
      v_req.id,
      v_inst.gate_pass_id
    );

    PERFORM tcems_private.notify_role_recipients(
      ARRAY['Stock Controller', 'Finance Manager', 'Managing Director']::public.tcems_role[],
      v_actor.id,
      'EQUIPMENT_ACTIVATED',
      format('Equipment Activated: %s', v_inst.installation_ref),
      format('Technician %s confirmed service activation on %s (%s at %s) effective %s.', v_actor.full_name, v_inst.installation_ref, v_req.client_or_recipient, v_inst.actual_installation_location, p_activation_date::text),
      v_req.id,
      v_inst.gate_pass_id
    );

    UPDATE public.notifications
    SET installation_id = v_inst.id
    WHERE request_id = v_req.id
      AND type = 'EQUIPMENT_ACTIVATED'
      AND installation_id IS NULL;

    PERFORM tcems_private.exit_workflow_rpc();
    RETURN v_updated_inst;
  EXCEPTION
    WHEN OTHERS THEN
      PERFORM tcems_private.exit_workflow_rpc();
      RAISE;
  END;
END;
$$;

-- 12E. Least-Privilege Read RPCs for Eligible Allocations, Outstanding/Overdue Views,
--      Overdue Alert Synchronization, and Extended Digital Equipment Passport
CREATE OR REPLACE FUNCTION public.get_phase3_eligible_allocations()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_actor public.employees;
  v_rows jsonb;
BEGIN
  v_actor := tcems_private.assert_authenticated_employee_context();

  SELECT COALESCE(jsonb_agg(row_obj ORDER BY released_at DESC NULLS LAST, asset_id ASC), '[]'::jsonb)
  INTO v_rows
  FROM (
    SELECT jsonb_build_object(
      'allocation_id', a.id,
      'request_id', r.id,
      'request_ref', r.request_ref,
      'gate_pass_id', gp.id,
      'gate_pass_number', gp.gate_pass_number,
      'requester_id', r.requester_id,
      'requester_name', r.requester_name,
      'requester_employee_code', r.requester_employee_code,
      'requester_email', r.requester_email,
      'requester_phone', r.requester_phone,
      'department_id', r.department_id,
      'department_code', r.department_code,
      'department_name', r.department_name,
      'client_or_recipient', r.client_or_recipient,
      'delivery_site', r.delivery_site,
      'commercial_status', r.commercial_status::text,
      'purpose', r.purpose::text,
      'expected_return_date', r.expected_return_date,
      'released_at', a.released_at,
      'equipment_item_id', a.equipment_item_id,
      'asset_id', a.asset_id,
      'equipment_name', a.equipment_name,
      'tracking_mode', a.tracking_mode::text,
      'kit_serial_number', a.kit_serial_number,
      'ut_id', a.ut_id,
      'router_serial_number', a.router_serial_number,
      'verified_condition', a.verified_condition::text,
      'warehouse_location', a.warehouse_location,
      'allocation_status', a.allocation_status,
      'allocated_quantity', a.allocated_quantity,
      'released_outstanding_qty', a.released_outstanding_qty,
      'installed_active_qty', a.installed_active_qty,
      'pending_return_released_qty', a.pending_return_released_qty,
      'pending_return_installed_qty', a.pending_return_installed_qty,
      'discrepancy_pending_qty', a.discrepancy_pending_qty,
      'returned_total_qty', a.returned_total_qty,
      'total_returnable_qty', (a.released_outstanding_qty + a.installed_active_qty),
      'deployment_location', CASE
        WHEN a.allocation_status = 'Returned'
          OR (a.released_outstanding_qty + a.installed_active_qty + a.pending_return_released_qty + a.pending_return_installed_qty + a.discrepancy_pending_qty) = 0
          THEN NULL
        ELSE COALESCE(
          (SELECT i.actual_installation_location
           FROM public.equipment_installation_items ii
           JOIN public.equipment_installations i ON i.id = ii.installation_id
           WHERE ii.allocation_id = a.id
           ORDER BY i.installed_at DESC
           LIMIT 1),
          CASE WHEN ei.tracking_mode = 'serialized' THEN NULLIF(ei.deployment_location, '') ELSE NULL END,
          r.delivery_site
        )
      END,
      'is_permanent_deployment', (
        r.purpose NOT IN ('Trial/Demo', 'Repair/RMA', 'Other')
        AND r.commercial_status NOT IN ('Trial', 'Rental')
      ),
      'is_return_expected', (
        (
          r.purpose IN ('Trial/Demo', 'Repair/RMA', 'Other')
          OR r.commercial_status IN ('Trial', 'Rental')
          OR r.expected_return_date IS NOT NULL
        )
        AND NOT (
          a.released_outstanding_qty = 0
          AND a.pending_return_released_qty = 0
          AND a.pending_return_installed_qty = 0
          AND a.discrepancy_pending_qty = 0
          AND a.installed_active_qty > 0
          AND r.purpose NOT IN ('Trial/Demo', 'Repair/RMA', 'Other')
          AND r.commercial_status NOT IN ('Trial', 'Rental')
        )
        AND (a.released_outstanding_qty + a.installed_active_qty + a.pending_return_released_qty + a.pending_return_installed_qty + a.discrepancy_pending_qty) > 0
      ),
      'is_overdue', (
        r.expected_return_date IS NOT NULL
        AND r.expected_return_date < CURRENT_DATE
        AND (
          a.released_outstanding_qty
          + CASE
              WHEN r.purpose IN ('Trial/Demo', 'Repair/RMA', 'Other') OR r.commercial_status IN ('Trial', 'Rental')
                THEN a.installed_active_qty
              ELSE 0
            END
        ) > 0
      )
    ) AS row_obj,
    a.released_at,
    a.asset_id
    FROM public.equipment_request_allocations a
    JOIN public.equipment_requests r ON r.id = a.request_id
    JOIN public.equipment_items ei ON ei.id = a.equipment_item_id
    JOIN LATERAL (
      SELECT g.id, g.gate_pass_number
      FROM public.digital_gate_passes g
      WHERE g.request_id = r.id
        AND g.approval_revision = a.approval_revision
        AND g.status = 'Used'
      ORDER BY g.issued_at DESC
      LIMIT 1
    ) gp ON true
    WHERE r.status = 'Released'
      AND a.approval_revision = r.approval_revision
      AND a.allocation_status IN ('Released', 'Returned')
      AND (
        r.requester_id = v_actor.id
        OR tcems_private.is_phase3_operational_reader()
      )
  ) sub;

  RETURN COALESCE(v_rows, '[]'::jsonb);
END;
$$;

CREATE OR REPLACE FUNCTION public.get_outstanding_equipment_overview()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_actor public.employees;
  v_allocations jsonb;
  v_faulty_items jsonb := '[]'::jsonb;
  v_open_discrepancies jsonb := '[]'::jsonb;
  v_returns_awaiting_sec integer := 0;
  v_returns_awaiting_stock integer := 0;
  v_open_discrepancies_count integer := 0;
BEGIN
  v_actor := tcems_private.assert_authenticated_employee_context();
  v_allocations := public.get_phase3_eligible_allocations();

  IF tcems_private.is_phase3_operational_reader() THEN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'id', ei.id,
      'asset_id', ei.asset_id,
      'parent_batch_item_id', ei.parent_batch_item_id,
      'equipment_name', ei.equipment_name,
      'manufacturer', ei.manufacturer,
      'model', ei.model,
      'tracking_mode', ei.tracking_mode::text,
      'kit_serial_number', ei.kit_serial_number,
      'ut_id', ei.ut_id,
      'router_serial_number', ei.router_serial_number,
      'condition', ei.condition::text,
      'status', ei.status::text,
      'current_location', ei.current_location,
      'quantity', ei.quantity,
      'faulty_quantity', ei.faulty_quantity,
      'under_maintenance_quantity', ei.under_maintenance_quantity,
      'updated_at', ei.updated_at
    ) ORDER BY ei.updated_at DESC), '[]'::jsonb)
    INTO v_faulty_items
    FROM public.equipment_items ei
    WHERE ei.quantity > 0
      AND (
        ei.faulty_quantity > 0
        OR ei.under_maintenance_quantity > 0
        OR ei.status IN ('Faulty', 'Under Maintenance')
      );

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'id', d.id,
      'discrepancy_ref', d.discrepancy_ref,
      'return_id', d.return_id,
      'return_ref', er.return_ref,
      'request_ref', r.request_ref,
      'equipment_item_id', d.equipment_item_id,
      'asset_id', d.asset_id,
      'equipment_name', d.equipment_name,
      'tracking_mode', d.tracking_mode::text,
      'source_state', d.source_state,
      'security_received_quantity', d.security_received_quantity,
      'stock_confirmed_quantity', d.stock_confirmed_quantity,
      'discrepancy_quantity', d.discrepancy_quantity,
      'status', d.status,
      'reported_by_name', d.reported_by_name,
      'discrepancy_reason', d.discrepancy_reason,
      'responsible_party', d.responsible_party,
      'created_at', d.created_at
    ) ORDER BY d.created_at DESC), '[]'::jsonb)
    INTO v_open_discrepancies
    FROM public.return_discrepancies d
    JOIN public.equipment_returns er ON er.id = d.return_id
    JOIN public.equipment_requests r ON r.id = d.request_id
    WHERE d.status = 'Open';

    v_open_discrepancies_count := jsonb_array_length(v_open_discrepancies);
  END IF;

  SELECT
    count(*) FILTER (WHERE status = 'Awaiting Security Entry')::integer,
    count(*) FILTER (WHERE status = 'Awaiting Stock Confirmation')::integer
  INTO v_returns_awaiting_sec, v_returns_awaiting_stock
  FROM public.equipment_returns
  WHERE original_requester_id = v_actor.id
     OR initiated_by = v_actor.id
     OR tcems_private.is_phase3_operational_reader();

  RETURN jsonb_build_object(
    'allocations', v_allocations,
    'faultyAndMaintenanceItems', v_faulty_items,
    'openDiscrepancies', v_open_discrepancies,
    'openDiscrepanciesCount', COALESCE(v_open_discrepancies_count, 0),
    'returnsAwaitingSecurityCount', COALESCE(v_returns_awaiting_sec, 0),
    'returnsAwaitingStockCount', COALESCE(v_returns_awaiting_stock, 0)
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.sync_overdue_return_notifications()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_actor public.employees;
  v_row record;
  v_inserted_count integer := 0;
BEGIN
  v_actor := tcems_private.assert_authenticated_employee_context();

  PERFORM tcems_private.enter_workflow_rpc('sync_overdue_return_notifications');

  BEGIN
    FOR v_row IN
      SELECT
        r.id AS request_id,
        r.request_ref,
        r.requester_id,
        r.requester_name,
        r.department_id,
        r.client_or_recipient,
        r.expected_return_date,
        SUM(
          a.released_outstanding_qty
          + CASE
              WHEN r.purpose IN ('Trial/Demo', 'Repair/RMA', 'Other') OR r.commercial_status IN ('Trial', 'Rental')
                THEN a.installed_active_qty
              ELSE 0
            END
        )::integer AS overdue_qty
      FROM public.equipment_requests r
      JOIN public.equipment_request_allocations a
        ON a.request_id = r.id
       AND a.approval_revision = r.approval_revision
       AND a.allocation_status = 'Released'
      WHERE r.status = 'Released'
        AND r.expected_return_date IS NOT NULL
        AND r.expected_return_date < CURRENT_DATE
      GROUP BY r.id, r.request_ref, r.requester_id, r.requester_name, r.department_id, r.client_or_recipient, r.expected_return_date
      HAVING SUM(
        a.released_outstanding_qty
        + CASE
            WHEN r.purpose IN ('Trial/Demo', 'Repair/RMA', 'Other') OR r.commercial_status IN ('Trial', 'Rental')
              THEN a.installed_active_qty
            ELSE 0
          END
      ) > 0
    LOOP
      INSERT INTO public.return_overdue_alerts (request_id, expected_return_date)
      VALUES (v_row.request_id, v_row.expected_return_date)
      ON CONFLICT (request_id, expected_return_date) DO NOTHING;

      IF FOUND THEN
        v_inserted_count := v_inserted_count + 1;

        PERFORM tcems_private.notify_single_recipient(
          v_row.requester_id,
          'RETURN_OVERDUE',
          format('Overdue Return Alert: %s', v_row.request_ref),
          format('%s unit(s) issued to %s were due back on %s. Initiate an equipment return immediately.', v_row.overdue_qty, v_row.client_or_recipient, v_row.expected_return_date::text),
          v_row.request_id,
          NULL
        );

        PERFORM tcems_private.notify_role_recipients(
          ARRAY['Stock Controller', 'Finance Manager', 'Managing Director']::public.tcems_role[],
          v_row.requester_id,
          'RETURN_OVERDUE',
          format('Overdue Equipment Return: %s', v_row.request_ref),
          format('%s (%s unit(s) for %s) passed expected return date %s without completed return.', v_row.request_ref, v_row.overdue_qty, v_row.client_or_recipient, v_row.expected_return_date::text),
          v_row.request_id,
          NULL
        );

        INSERT INTO public.audit_logs (
          actor_id, actor_email, actor_role, target_department_id, action, summary, new_values
        ) VALUES (
          v_actor.id,
          v_actor.email,
          v_actor.role::text,
          v_row.department_id,
          'OVERDUE_RETURN_ALERTED',
          format('Overdue return alert triggered for %s (%s unit(s) due %s).', v_row.request_ref, v_row.overdue_qty, v_row.expected_return_date::text),
          jsonb_build_object(
            'request_ref', v_row.request_ref,
            'expected_return_date', v_row.expected_return_date,
            'overdue_qty', v_row.overdue_qty
          )
        );
      END IF;
    END LOOP;

    PERFORM tcems_private.exit_workflow_rpc();
    RETURN v_inserted_count;
  EXCEPTION
    WHEN OTHERS THEN
      PERFORM tcems_private.exit_workflow_rpc();
      RAISE;
  END;
END;
$$;

CREATE OR REPLACE FUNCTION public.get_equipment_passport_details(p_item_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_actor public.employees;
  v_ei public.equipment_items;
  v_item jsonb;
  v_movements jsonb;
  v_allocations jsonb;
  v_installations jsonb;
  v_returns jsonb;
  v_discrepancies jsonb;
  v_field_custodies jsonb;
  v_partitioned_batches jsonb;
  v_parent_asset_id text;
  v_active_custody jsonb;
  v_has_open_discrepancy boolean := false;
  v_resolved_deployment_loc text;
  v_intended_dest text;
  v_active_req_ref text;
  v_active_gp_num text;
  v_custodian_type text;
  v_custodian_name text;
BEGIN
  v_actor := tcems_private.assert_authenticated_employee_context();

  IF NOT tcems_private.is_phase3_operational_reader() THEN
    RAISE EXCEPTION 'Permission denied: Digital Equipment Passport access requires inventory oversight or operational role.';
  END IF;
  IF p_item_id IS NULL THEN
    RAISE EXCEPTION 'Equipment item identifier is required.';
  END IF;

  SELECT * INTO v_ei
  FROM public.equipment_items
  WHERE id = p_item_id;

  IF v_ei IS NULL THEN
    RAISE EXCEPTION 'Equipment asset not found.';
  END IF;

  IF v_ei.parent_batch_item_id IS NOT NULL THEN
    SELECT asset_id INTO v_parent_asset_id
    FROM public.equipment_items
    WHERE id = v_ei.parent_batch_item_id;
  END IF;

  SELECT jsonb_build_object(
    'id', ei.id,
    'asset_id', ei.asset_id,
    'parent_batch_item_id', ei.parent_batch_item_id,
    'parent_asset_id', v_parent_asset_id,
    'equipment_type_id', ei.equipment_type_id,
    'category_id', ei.category_id,
    'equipment_name', ei.equipment_name,
    'manufacturer', ei.manufacturer,
    'model', ei.model,
    'tracking_mode', ei.tracking_mode::text,
    'kit_serial_number', ei.kit_serial_number,
    'ut_id', ei.ut_id,
    'router_serial_number', ei.router_serial_number,
    'condition', ei.condition::text,
    'current_location', ei.current_location,
    'deployment_location', CASE
      WHEN ei.tracking_mode = 'serialized' AND ei.status IN ('Available', 'Reserved', 'Under Maintenance', 'Faulty') THEN NULL
      WHEN ei.tracking_mode = 'quantity' AND (ei.released_quantity + ei.installed_quantity + ei.pending_return_quantity) = 0 THEN NULL
      ELSE ei.deployment_location
    END,
    'current_custodian_type', ei.current_custodian_type,
    'current_custodian_name', ei.current_custodian_name,
    'current_custodian_employee_id', ei.current_custodian_employee_id,
    'active_request_id', ei.active_request_id,
    'active_gate_pass_id', ei.active_gate_pass_id,
    'date_received', ei.date_received,
    'quantity', ei.quantity,
    'available_quantity', ei.available_quantity,
    'reserved_quantity', ei.reserved_quantity,
    'released_quantity', ei.released_quantity,
    'installed_quantity', ei.installed_quantity,
    'pending_return_quantity', ei.pending_return_quantity,
    'under_maintenance_quantity', ei.under_maintenance_quantity,
    'faulty_quantity', ei.faulty_quantity,
    'status', ei.status::text,
    'notes', ei.notes,
    'created_by', ei.created_by,
    'updated_by', ei.updated_by,
    'created_at', ei.created_at,
    'updated_at', ei.updated_at,
    'category', to_jsonb(ec.*),
    'equipment_type', to_jsonb(et.*)
  )
  INTO v_item
  FROM public.equipment_items ei
  JOIN public.equipment_categories ec ON ec.id = ei.category_id
  JOIN public.equipment_types et ON et.id = ei.equipment_type_id
  WHERE ei.id = p_item_id;

  SELECT COALESCE(jsonb_agg(to_jsonb(sm.*) ORDER BY sm.created_at DESC), '[]'::jsonb)
  INTO v_movements
  FROM public.stock_movements sm
  WHERE sm.equipment_item_id = p_item_id;

  SELECT COALESCE(jsonb_agg(jsonb_build_object(
    'allocation_id', a.id,
    'request_id', r.id,
    'request_ref', r.request_ref,
    'approval_revision', a.approval_revision,
    'allocation_status', a.allocation_status,
    'allocated_quantity', a.allocated_quantity,
    'released_outstanding_qty', a.released_outstanding_qty,
    'installed_active_qty', a.installed_active_qty,
    'pending_return_qty', (a.pending_return_released_qty + a.pending_return_installed_qty),
    'discrepancy_pending_qty', a.discrepancy_pending_qty,
    'returned_total_qty', a.returned_total_qty,
    'requester_name', r.requester_name,
    'requester_employee_code', r.requester_employee_code,
    'department_code', r.department_code,
    'client_or_recipient', r.client_or_recipient,
    'delivery_site', r.delivery_site,
    'purpose', r.purpose::text,
    'commercial_status', r.commercial_status::text,
    'expected_return_date', r.expected_return_date,
    'gate_pass_id', gp.id,
    'gate_pass_number', gp.gate_pass_number,
    'gate_pass_status', gp.status::text,
    'allocated_at', a.allocated_at,
    'released_at', a.released_at
  ) ORDER BY a.allocated_at DESC), '[]'::jsonb)
  INTO v_allocations
  FROM public.equipment_request_allocations a
  JOIN public.equipment_requests r ON r.id = a.request_id
  LEFT JOIN LATERAL (
    SELECT g.id, g.gate_pass_number, g.status
    FROM public.digital_gate_passes g
    WHERE g.request_id = r.id
      AND g.approval_revision = a.approval_revision
    ORDER BY g.issued_at DESC
    LIMIT 1
  ) gp ON true
  WHERE a.equipment_item_id = p_item_id;

  SELECT COALESCE(jsonb_agg(jsonb_build_object(
    'installation_id', i.id,
    'installation_ref', i.installation_ref,
    'request_ref', i.request_ref,
    'gate_pass_number', i.gate_pass_number,
    'client_or_recipient', i.client_or_recipient,
    'actual_installation_location', i.actual_installation_location,
    'installation_date', i.installation_date,
    'activation_date', i.activation_date,
    'outcome', i.outcome::text,
    'initial_outcome', i.initial_outcome::text,
    'technical_remarks', i.technical_remarks,
    'installer_name', i.installer_name,
    'installer_employee_code', i.installer_employee_code,
    'activation_confirmed_by_name', i.activation_confirmed_by_name,
    'activation_confirmed_at', i.activation_confirmed_at,
    'activation_remarks', i.activation_remarks,
    'installed_quantity', ii.installed_quantity,
    'item_notes', ii.item_notes,
    'installed_at', i.installed_at,
    'events', COALESCE((
      SELECT jsonb_agg(jsonb_build_object(
        'id', e.id,
        'event_type', e.event_type,
        'outcome', e.outcome::text,
        'activation_date', e.activation_date,
        'actor_name', e.actor_name,
        'actor_employee_code', e.actor_employee_code,
        'notes', e.notes,
        'created_at', e.created_at
      ) ORDER BY e.created_at ASC)
      FROM public.equipment_installation_events e
      WHERE e.installation_id = i.id
    ), '[]'::jsonb)
  ) ORDER BY i.installed_at DESC), '[]'::jsonb)
  INTO v_installations
  FROM public.equipment_installation_items ii
  JOIN public.equipment_installations i ON i.id = ii.installation_id
  WHERE ii.equipment_item_id = p_item_id;

  SELECT COALESCE(jsonb_agg(jsonb_build_object(
    'return_id', er.id,
    'return_ref', er.return_ref,
    'status', er.status::text,
    'request_ref', er.request_ref,
    'gate_pass_number', er.gate_pass_number,
    'client_or_recipient', er.client_or_recipient,
    'deployment_site', er.deployment_site,
    'source_state', eri.source_state,
    'initiated_quantity', eri.initiated_quantity,
    'security_received_quantity', eri.security_received_quantity,
    'stock_confirmed_quantity', eri.stock_confirmed_quantity,
    'classified_available_qty', eri.classified_available_qty,
    'classified_maintenance_qty', eri.classified_maintenance_qty,
    'classified_faulty_qty', eri.classified_faulty_qty,
    'reported_condition', eri.reported_condition::text,
    'actual_condition', eri.actual_condition::text,
    'storage_location', eri.storage_location,
    'available_condition', eri.available_condition::text,
    'available_storage_location', eri.available_storage_location,
    'maintenance_condition', eri.maintenance_condition::text,
    'maintenance_storage_location', eri.maintenance_storage_location,
    'faulty_condition', eri.faulty_condition::text,
    'faulty_storage_location', eri.faulty_storage_location,
    'return_reason', er.return_reason,
    'returner_name', er.returner_name,
    'initiated_by_name', er.initiated_by_name,
    'security_verified_by_name', er.security_verified_by_name,
    'stock_confirmed_by_name', er.stock_confirmed_by_name,
    'cancelled_by_name', er.cancelled_by_name,
    'cancelled_at', er.cancelled_at,
    'cancellation_reason', er.cancellation_reason,
    'has_discrepancy', er.has_discrepancy,
    'discrepancy_notes', eri.discrepancy_notes,
    'initiated_at', er.initiated_at,
    'security_verified_at', er.security_verified_at,
    'completed_at', er.completed_at
  ) ORDER BY er.initiated_at DESC), '[]'::jsonb)
  INTO v_returns
  FROM public.equipment_return_items eri
  JOIN public.equipment_returns er ON er.id = eri.return_id
  WHERE eri.equipment_item_id = p_item_id;

  SELECT COALESCE(jsonb_agg(jsonb_build_object(
    'id', d.id,
    'discrepancy_ref', d.discrepancy_ref,
    'return_id', d.return_id,
    'return_ref', er.return_ref,
    'request_ref', r.request_ref,
    'source_state', d.source_state,
    'security_received_quantity', d.security_received_quantity,
    'stock_confirmed_quantity', d.stock_confirmed_quantity,
    'discrepancy_quantity', d.discrepancy_quantity,
    'status', d.status,
    'reported_by_name', d.reported_by_name,
    'discrepancy_reason', d.discrepancy_reason,
    'responsible_party', d.responsible_party,
    'resolved_by_name', d.resolved_by_name,
    'resolved_at', d.resolved_at,
    'resolution_disposition', d.resolution_disposition,
    'resolution_notes', d.resolution_notes,
    'created_at', d.created_at
  ) ORDER BY d.created_at DESC), '[]'::jsonb)
  INTO v_discrepancies
  FROM public.return_discrepancies d
  JOIN public.equipment_returns er ON er.id = d.return_id
  JOIN public.equipment_requests r ON r.id = d.request_id
  WHERE d.equipment_item_id = p_item_id;

  SELECT EXISTS (
    SELECT 1 FROM public.return_discrepancies WHERE equipment_item_id = p_item_id AND status = 'Open'
  ) INTO v_has_open_discrepancy;

  -- Active field custodies across all currently open allocations (multi-site aware for quantity batches)
  SELECT COALESCE(jsonb_agg(jsonb_build_object(
    'allocation_id', a.id,
    'request_id', r.id,
    'request_ref', r.request_ref,
    'gate_pass_number', gp.gate_pass_number,
    'client_or_recipient', r.client_or_recipient,
    'delivery_site', r.delivery_site,
    'deployment_location', CASE
      WHEN a.allocation_status = 'Reserved' THEN NULL
      ELSE COALESCE(
        (SELECT i.actual_installation_location
         FROM public.equipment_installation_items ii
         JOIN public.equipment_installations i ON i.id = ii.installation_id
         WHERE ii.allocation_id = a.id
         ORDER BY i.installed_at DESC LIMIT 1),
        r.delivery_site
      )
    END,
    'custodian_name', format('%s (%s)', r.requester_name, r.client_or_recipient),
    'allocation_status', a.allocation_status,
    'reserved_qty', CASE WHEN a.allocation_status = 'Reserved' THEN a.allocated_quantity ELSE 0 END,
    'released_outstanding_qty', a.released_outstanding_qty,
    'installed_active_qty', a.installed_active_qty,
    'pending_return_qty', (a.pending_return_released_qty + a.pending_return_installed_qty),
    'discrepancy_pending_qty', a.discrepancy_pending_qty
  ) ORDER BY a.allocated_at DESC), '[]'::jsonb)
  INTO v_field_custodies
  FROM public.equipment_request_allocations a
  JOIN public.equipment_requests r ON r.id = a.request_id
  LEFT JOIN LATERAL (
    SELECT g.gate_pass_number
    FROM public.digital_gate_passes g
    WHERE g.request_id = r.id AND g.approval_revision = a.approval_revision AND g.status IN ('Active', 'Used')
    ORDER BY g.issued_at DESC LIMIT 1
  ) gp ON true
  WHERE a.equipment_item_id = p_item_id
    AND a.approval_revision = r.approval_revision
    AND a.allocation_status IN ('Reserved', 'Released');

  SELECT COALESCE(jsonb_agg(jsonb_build_object(
    'id', cb.id,
    'asset_id', cb.asset_id,
    'status', cb.status::text,
    'condition', cb.condition::text,
    'current_location', cb.current_location,
    'quantity', cb.quantity,
    'available_quantity', cb.available_quantity,
    'under_maintenance_quantity', cb.under_maintenance_quantity,
    'faulty_quantity', cb.faulty_quantity,
    'created_at', cb.created_at
  ) ORDER BY cb.created_at DESC), '[]'::jsonb)
  INTO v_partitioned_batches
  FROM public.equipment_items cb
  WHERE cb.parent_batch_item_id = p_item_id;

  -- Strictly separate warehouse storage, intended destination (Reserved), and live deployment location (Released/Installed/Pending Return ONLY).
  -- Warehouse items (Available, Under Maintenance, Faulty, Reserved) NEVER display prior historical installations as active deployment_location.
  IF v_ei.tracking_mode = 'serialized' THEN
    IF v_ei.status IN ('Released', 'Installed', 'Pending Return') THEN
      SELECT r.request_ref, gp.gate_pass_number
      INTO v_active_req_ref, v_active_gp_num
      FROM public.equipment_request_allocations a
      JOIN public.equipment_requests r ON r.id = a.request_id
      LEFT JOIN LATERAL (
        SELECT g.gate_pass_number
        FROM public.digital_gate_passes g
        WHERE g.request_id = r.id AND g.approval_revision = a.approval_revision AND g.status IN ('Active', 'Used')
        ORDER BY g.issued_at DESC LIMIT 1
      ) gp ON true
      WHERE a.equipment_item_id = p_item_id
        AND a.allocation_status = 'Released'
        AND a.approval_revision = r.approval_revision
      ORDER BY a.released_at DESC NULLS LAST, a.allocated_at DESC
      LIMIT 1;

      v_resolved_deployment_loc := COALESCE(
        NULLIF(v_ei.deployment_location, ''),
        (SELECT i.actual_installation_location
         FROM public.equipment_request_allocations a
         JOIN public.equipment_installation_items ii ON ii.allocation_id = a.id
         JOIN public.equipment_installations i ON i.id = ii.installation_id
         WHERE a.equipment_item_id = p_item_id
           AND a.allocation_status = 'Released'
         ORDER BY i.installed_at DESC LIMIT 1),
        (SELECT r.delivery_site
         FROM public.equipment_request_allocations a
         JOIN public.equipment_requests r ON r.id = a.request_id
         WHERE a.equipment_item_id = p_item_id
           AND a.allocation_status = 'Released'
         ORDER BY a.allocated_at DESC LIMIT 1)
      );
      v_intended_dest := v_resolved_deployment_loc;
    ELSIF v_ei.status = 'Reserved' THEN
      v_resolved_deployment_loc := NULL;
      SELECT r.delivery_site, r.request_ref, gp.gate_pass_number
      INTO v_intended_dest, v_active_req_ref, v_active_gp_num
      FROM public.equipment_request_allocations a
      JOIN public.equipment_requests r ON r.id = a.request_id
      LEFT JOIN LATERAL (
        SELECT g.gate_pass_number
        FROM public.digital_gate_passes g
        WHERE g.request_id = r.id AND g.approval_revision = a.approval_revision AND g.status IN ('Active', 'Used')
        ORDER BY g.issued_at DESC LIMIT 1
      ) gp ON true
      WHERE a.equipment_item_id = p_item_id
        AND a.allocation_status = 'Reserved'
        AND a.approval_revision = r.approval_revision
      ORDER BY a.allocated_at DESC LIMIT 1;
    ELSE
      v_resolved_deployment_loc := NULL;
      v_intended_dest := NULL;
      v_active_req_ref := NULL;
      v_active_gp_num := NULL;
    END IF;

    v_custodian_type := CASE
      WHEN v_ei.status = 'Available' THEN 'Warehouse Custody'
      WHEN v_ei.status = 'Reserved' THEN 'Reserved for Dispatch'
      WHEN v_ei.status = 'Under Maintenance' THEN 'Maintenance / Repair'
      WHEN v_ei.status = 'Faulty' THEN 'Quarantine / Faulty'
      WHEN v_ei.status = 'Pending Return' AND v_has_open_discrepancy THEN 'Return Discrepancy Hold'
      WHEN v_ei.status = 'Pending Return' THEN 'Return Transit'
      WHEN v_ei.status = 'Installed' THEN 'Client Site Deployment'
      WHEN v_ei.status = 'Released' THEN 'Field Transit / Requester Custody'
      ELSE COALESCE(v_ei.current_custodian_type, 'Warehouse')
    END;

    v_custodian_name := CASE
      WHEN v_ei.status IN ('Available', 'Under Maintenance', 'Faulty')
        THEN COALESCE(NULLIF(v_ei.current_custodian_name, ''), v_ei.current_location)
      ELSE COALESCE(
        NULLIF(v_ei.current_custodian_name, ''),
        (SELECT format('%s (%s)', r.requester_name, r.client_or_recipient)
         FROM public.equipment_request_allocations a
         JOIN public.equipment_requests r ON r.id = a.request_id
         WHERE a.equipment_item_id = p_item_id AND a.allocation_status IN ('Reserved', 'Released')
         ORDER BY a.allocated_at DESC LIMIT 1),
        v_ei.current_location
      )
    END;
  ELSE
    -- Quantity batch: track live field deployment(s) vs warehouse custody accurately without stale history leakage
    SELECT
      string_agg(DISTINCT fc->>'deployment_location', ' | ') FILTER (WHERE (fc->>'allocation_status') = 'Released'),
      string_agg(DISTINCT fc->>'delivery_site', ' | ') FILTER (WHERE (fc->>'allocation_status') = 'Reserved'),
      (array_agg(fc->>'request_ref'))[1],
      (array_agg(fc->>'gate_pass_number') FILTER (WHERE fc->>'gate_pass_number' IS NOT NULL))[1]
    INTO v_resolved_deployment_loc, v_intended_dest, v_active_req_ref, v_active_gp_num
    FROM jsonb_array_elements(v_field_custodies) fc;

    IF (v_ei.released_quantity + v_ei.installed_quantity + v_ei.pending_return_quantity) = 0 THEN
      v_resolved_deployment_loc := NULL;
    END IF;
    v_intended_dest := COALESCE(v_resolved_deployment_loc, v_intended_dest);

    v_custodian_type := CASE
      WHEN (v_ei.released_quantity + v_ei.installed_quantity + v_ei.pending_return_quantity) > 0 AND v_ei.available_quantity > 0
        THEN 'Mixed (Warehouse & Field Custodies)'
      WHEN v_ei.pending_return_quantity > 0 AND v_has_open_discrepancy THEN 'Return Discrepancy Hold'
      WHEN v_ei.pending_return_quantity > 0 THEN 'Return Transit'
      WHEN v_ei.installed_quantity > 0 THEN 'Client Site Deployment'
      WHEN v_ei.released_quantity > 0 THEN 'Field Transit / Requester Custody'
      WHEN v_ei.reserved_quantity > 0 THEN 'Reserved for Dispatch'
      WHEN v_ei.status = 'Under Maintenance' THEN 'Maintenance / Repair'
      WHEN v_ei.status = 'Faulty' THEN 'Quarantine / Faulty'
      ELSE 'Warehouse Custody'
    END;

    v_custodian_name := v_ei.current_location;
  END IF;

  v_active_custody := jsonb_build_object(
    'custodian_type', v_custodian_type,
    'custodian_name', v_custodian_name,
    'warehouse_storage_location', v_ei.current_location,
    'intended_destination', v_intended_dest,
    'deployment_location', v_resolved_deployment_loc,
    'current_deployment_location', v_resolved_deployment_loc,
    'active_request_ref', v_active_req_ref,
    'active_gate_pass_number', v_active_gp_num,
    'active_field_custodies', v_field_custodies
  );

  RETURN jsonb_build_object(
    'item', v_item,
    'custody', v_active_custody,
    'movements', v_movements,
    'allocations', v_allocations,
    'installations', v_installations,
    'returns', v_returns,
    'discrepancies', v_discrepancies,
    'partitioned_batches', v_partitioned_batches
  );
END;
$$;

-- 13. Row Level Security Policies for Phase 3 Tables (Strict Least Privilege)
ALTER TABLE public.equipment_returns ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.equipment_return_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.return_security_verifications ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.return_security_id_records ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.return_discrepancies ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.equipment_installations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.equipment_installation_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.equipment_installation_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.return_overdue_alerts ENABLE ROW LEVEL SECURITY;

-- equipment_returns
DROP POLICY IF EXISTS "Authorized users read equipment returns" ON public.equipment_returns;
CREATE POLICY "Authorized users read equipment returns"
  ON public.equipment_returns
  FOR SELECT
  TO authenticated
  USING (
    tcems_private.is_active_employee()
    AND (
      original_requester_id = auth.uid()
      OR initiated_by = auth.uid()
      OR tcems_private.is_phase3_operational_reader()
    )
  );

DROP POLICY IF EXISTS "Block direct inserts to equipment returns" ON public.equipment_returns;
CREATE POLICY "Block direct inserts to equipment returns"
  ON public.equipment_returns FOR INSERT TO authenticated WITH CHECK (false);

DROP POLICY IF EXISTS "Block direct updates to equipment returns" ON public.equipment_returns;
CREATE POLICY "Block direct updates to equipment returns"
  ON public.equipment_returns FOR UPDATE TO authenticated USING (false) WITH CHECK (false);

DROP POLICY IF EXISTS "Block direct deletes to equipment returns" ON public.equipment_returns;
CREATE POLICY "Block direct deletes to equipment returns"
  ON public.equipment_returns FOR DELETE TO authenticated USING (false);

-- equipment_return_items
DROP POLICY IF EXISTS "Authorized users read equipment return items" ON public.equipment_return_items;
CREATE POLICY "Authorized users read equipment return items"
  ON public.equipment_return_items
  FOR SELECT
  TO authenticated
  USING (
    tcems_private.is_active_employee()
    AND EXISTS (
      SELECT 1 FROM public.equipment_returns r
      WHERE r.id = return_id
        AND (
          r.original_requester_id = auth.uid()
          OR r.initiated_by = auth.uid()
          OR tcems_private.is_phase3_operational_reader()
        )
    )
  );

DROP POLICY IF EXISTS "Block direct inserts to equipment return items" ON public.equipment_return_items;
CREATE POLICY "Block direct inserts to equipment return items"
  ON public.equipment_return_items FOR INSERT TO authenticated WITH CHECK (false);

DROP POLICY IF EXISTS "Block direct updates to equipment return items" ON public.equipment_return_items;
CREATE POLICY "Block direct updates to equipment return items"
  ON public.equipment_return_items FOR UPDATE TO authenticated USING (false) WITH CHECK (false);

DROP POLICY IF EXISTS "Block direct deletes to equipment return items" ON public.equipment_return_items;
CREATE POLICY "Block direct deletes to equipment return items"
  ON public.equipment_return_items FOR DELETE TO authenticated USING (false);

-- return_security_verifications (masked returner ID only)
DROP POLICY IF EXISTS "Authorized users read return security verifications" ON public.return_security_verifications;
CREATE POLICY "Authorized users read return security verifications"
  ON public.return_security_verifications
  FOR SELECT
  TO authenticated
  USING (
    tcems_private.is_active_employee()
    AND EXISTS (
      SELECT 1 FROM public.equipment_returns r
      WHERE r.id = return_id
        AND (
          r.original_requester_id = auth.uid()
          OR r.initiated_by = auth.uid()
          OR tcems_private.is_phase3_operational_reader()
        )
    )
  );

DROP POLICY IF EXISTS "Block direct inserts to return security verifications" ON public.return_security_verifications;
CREATE POLICY "Block direct inserts to return security verifications"
  ON public.return_security_verifications FOR INSERT TO authenticated WITH CHECK (false);

DROP POLICY IF EXISTS "Block direct updates to return security verifications" ON public.return_security_verifications;
CREATE POLICY "Block direct updates to return security verifications"
  ON public.return_security_verifications FOR UPDATE TO authenticated USING (false) WITH CHECK (false);

DROP POLICY IF EXISTS "Block direct deletes to return security verifications" ON public.return_security_verifications;
CREATE POLICY "Block direct deletes to return security verifications"
  ON public.return_security_verifications FOR DELETE TO authenticated USING (false);

-- return_security_id_records (STRICT Security Officer & Administrator only)
DROP POLICY IF EXISTS "Security and Admin read returner ID records" ON public.return_security_id_records;
CREATE POLICY "Security and Admin read returner ID records"
  ON public.return_security_id_records
  FOR SELECT
  TO authenticated
  USING (
    tcems_private.is_active_employee()
    AND tcems_private.is_security_or_admin()
  );

DROP POLICY IF EXISTS "Block direct inserts to returner ID records" ON public.return_security_id_records;
CREATE POLICY "Block direct inserts to returner ID records"
  ON public.return_security_id_records FOR INSERT TO authenticated WITH CHECK (false);

DROP POLICY IF EXISTS "Block direct updates to returner ID records" ON public.return_security_id_records;
CREATE POLICY "Block direct updates to returner ID records"
  ON public.return_security_id_records FOR UPDATE TO authenticated USING (false) WITH CHECK (false);

DROP POLICY IF EXISTS "Block direct deletes to returner ID records" ON public.return_security_id_records;
CREATE POLICY "Block direct deletes to returner ID records"
  ON public.return_security_id_records FOR DELETE TO authenticated USING (false);

-- return_discrepancies
DROP POLICY IF EXISTS "Authorized users read return discrepancies" ON public.return_discrepancies;
CREATE POLICY "Authorized users read return discrepancies"
  ON public.return_discrepancies
  FOR SELECT
  TO authenticated
  USING (
    tcems_private.is_active_employee()
    AND (
      tcems_private.is_phase3_operational_reader()
      OR EXISTS (
        SELECT 1 FROM public.equipment_returns er
        WHERE er.id = return_id
          AND (er.original_requester_id = auth.uid() OR er.initiated_by = auth.uid())
      )
    )
  );

DROP POLICY IF EXISTS "Block direct inserts to return discrepancies" ON public.return_discrepancies;
CREATE POLICY "Block direct inserts to return discrepancies"
  ON public.return_discrepancies FOR INSERT TO authenticated WITH CHECK (false);

DROP POLICY IF EXISTS "Block direct updates to return discrepancies" ON public.return_discrepancies;
CREATE POLICY "Block direct updates to return discrepancies"
  ON public.return_discrepancies FOR UPDATE TO authenticated USING (false) WITH CHECK (false);

DROP POLICY IF EXISTS "Block direct deletes to return discrepancies" ON public.return_discrepancies;
CREATE POLICY "Block direct deletes to return discrepancies"
  ON public.return_discrepancies FOR DELETE TO authenticated USING (false);

-- equipment_installations
DROP POLICY IF EXISTS "Authorized users read equipment installations" ON public.equipment_installations;
CREATE POLICY "Authorized users read equipment installations"
  ON public.equipment_installations
  FOR SELECT
  TO authenticated
  USING (
    tcems_private.is_active_employee()
    AND (
      installer_id = auth.uid()
      OR tcems_private.is_phase3_operational_reader()
      OR EXISTS (
        SELECT 1 FROM public.equipment_requests r
        WHERE r.id = request_id AND r.requester_id = auth.uid()
      )
    )
  );

DROP POLICY IF EXISTS "Block direct inserts to equipment installations" ON public.equipment_installations;
CREATE POLICY "Block direct inserts to equipment installations"
  ON public.equipment_installations FOR INSERT TO authenticated WITH CHECK (false);

DROP POLICY IF EXISTS "Block direct updates to equipment installations" ON public.equipment_installations;
CREATE POLICY "Block direct updates to equipment installations"
  ON public.equipment_installations FOR UPDATE TO authenticated USING (false) WITH CHECK (false);

DROP POLICY IF EXISTS "Block direct deletes to equipment installations" ON public.equipment_installations;
CREATE POLICY "Block direct deletes to equipment installations"
  ON public.equipment_installations FOR DELETE TO authenticated USING (false);

-- equipment_installation_items
DROP POLICY IF EXISTS "Authorized users read equipment installation items" ON public.equipment_installation_items;
CREATE POLICY "Authorized users read equipment installation items"
  ON public.equipment_installation_items
  FOR SELECT
  TO authenticated
  USING (
    tcems_private.is_active_employee()
    AND EXISTS (
      SELECT 1 FROM public.equipment_installations i
      WHERE i.id = installation_id
        AND (
          i.installer_id = auth.uid()
          OR tcems_private.is_phase3_operational_reader()
          OR EXISTS (
            SELECT 1 FROM public.equipment_requests r
            WHERE r.id = i.request_id AND r.requester_id = auth.uid()
          )
        )
    )
  );

DROP POLICY IF EXISTS "Block direct inserts to equipment installation items" ON public.equipment_installation_items;
CREATE POLICY "Block direct inserts to equipment installation items"
  ON public.equipment_installation_items FOR INSERT TO authenticated WITH CHECK (false);

DROP POLICY IF EXISTS "Block direct updates to equipment installation items" ON public.equipment_installation_items;
CREATE POLICY "Block direct updates to equipment installation items"
  ON public.equipment_installation_items FOR UPDATE TO authenticated USING (false) WITH CHECK (false);

DROP POLICY IF EXISTS "Block direct deletes to equipment installation items" ON public.equipment_installation_items;
CREATE POLICY "Block direct deletes to equipment installation items"
  ON public.equipment_installation_items FOR DELETE TO authenticated USING (false);

-- equipment_installation_events
DROP POLICY IF EXISTS "Authorized users read equipment installation events" ON public.equipment_installation_events;
CREATE POLICY "Authorized users read equipment installation events"
  ON public.equipment_installation_events
  FOR SELECT
  TO authenticated
  USING (
    tcems_private.is_active_employee()
    AND EXISTS (
      SELECT 1 FROM public.equipment_installations i
      WHERE i.id = installation_id
        AND (
          i.installer_id = auth.uid()
          OR tcems_private.is_phase3_operational_reader()
          OR EXISTS (
            SELECT 1 FROM public.equipment_requests r
            WHERE r.id = i.request_id AND r.requester_id = auth.uid()
          )
        )
    )
  );

DROP POLICY IF EXISTS "Block direct inserts to equipment installation events" ON public.equipment_installation_events;
CREATE POLICY "Block direct inserts to equipment installation events"
  ON public.equipment_installation_events FOR INSERT TO authenticated WITH CHECK (false);

DROP POLICY IF EXISTS "Block direct updates to equipment installation events" ON public.equipment_installation_events;
CREATE POLICY "Block direct updates to equipment installation events"
  ON public.equipment_installation_events FOR UPDATE TO authenticated USING (false) WITH CHECK (false);

DROP POLICY IF EXISTS "Block direct deletes to equipment installation events" ON public.equipment_installation_events;
CREATE POLICY "Block direct deletes to equipment installation events"
  ON public.equipment_installation_events FOR DELETE TO authenticated USING (false);

-- return_overdue_alerts (internal only)
DROP POLICY IF EXISTS "Block direct access to overdue alerts" ON public.return_overdue_alerts;
CREATE POLICY "Block direct access to overdue alerts"
  ON public.return_overdue_alerts FOR ALL TO anon, authenticated USING (false) WITH CHECK (false);

-- 14. Explicit Grants & Security Restrictions
REVOKE ALL ON SEQUENCE tcems_private.equipment_return_ref_seq FROM PUBLIC, anon, authenticated;
REVOKE ALL ON SEQUENCE tcems_private.equipment_installation_ref_seq FROM PUBLIC, anon, authenticated;
REVOKE ALL ON SEQUENCE tcems_private.return_discrepancy_ref_seq FROM PUBLIC, anon, authenticated;
GRANT USAGE, SELECT ON SEQUENCE tcems_private.equipment_return_ref_seq TO service_role;
GRANT USAGE, SELECT ON SEQUENCE tcems_private.equipment_installation_ref_seq TO service_role;
GRANT USAGE, SELECT ON SEQUENCE tcems_private.return_discrepancy_ref_seq TO service_role;

REVOKE ALL ON public.equipment_returns FROM PUBLIC, anon, authenticated;
REVOKE ALL ON public.equipment_return_items FROM PUBLIC, anon, authenticated;
REVOKE ALL ON public.return_security_verifications FROM PUBLIC, anon, authenticated;
REVOKE ALL ON public.return_security_id_records FROM PUBLIC, anon, authenticated;
REVOKE ALL ON public.return_discrepancies FROM PUBLIC, anon, authenticated;
REVOKE ALL ON public.equipment_installations FROM PUBLIC, anon, authenticated;
REVOKE ALL ON public.equipment_installation_items FROM PUBLIC, anon, authenticated;
REVOKE ALL ON public.equipment_installation_events FROM PUBLIC, anon, authenticated;
REVOKE ALL ON public.return_overdue_alerts FROM PUBLIC, anon, authenticated;

GRANT SELECT ON public.equipment_returns TO authenticated;
GRANT SELECT ON public.equipment_return_items TO authenticated;
GRANT SELECT ON public.return_security_verifications TO authenticated;
GRANT SELECT ON public.return_security_id_records TO authenticated;
GRANT SELECT ON public.return_discrepancies TO authenticated;
GRANT SELECT ON public.equipment_installations TO authenticated;
GRANT SELECT ON public.equipment_installation_items TO authenticated;
GRANT SELECT ON public.equipment_installation_events TO authenticated;

GRANT ALL ON
  public.equipment_returns,
  public.equipment_return_items,
  public.return_security_verifications,
  public.return_security_id_records,
  public.return_discrepancies,
  public.equipment_installations,
  public.equipment_installation_items,
  public.equipment_installation_events,
  public.return_overdue_alerts
TO service_role;

REVOKE ALL ON FUNCTION tcems_private.is_technician() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION tcems_private.is_phase3_operational_reader() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION tcems_private.init_allocation_phase3_buckets() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION tcems_private.sync_custody_on_gate_exit() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION tcems_private.guard_equipment_installation_mutation() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION tcems_private.transition_serialized_phase3(uuid, public.equipment_status, public.equipment_status, public.stock_movement_type, text, uuid, text, text, public.equipment_condition, text, text, text, uuid, uuid, uuid, boolean) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION tcems_private.transition_quantity_phase3(uuid, public.equipment_status, public.equipment_status, integer, public.stock_movement_type, text, uuid, text, public.equipment_condition) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION tcems_private.settle_quantity_return_phase3(uuid, public.equipment_status, integer, public.stock_movement_type, text, uuid, text, public.equipment_condition) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION tcems_private.write_off_quantity_pending_return(uuid, integer, text, uuid) FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION tcems_private.is_technician() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION tcems_private.is_phase3_operational_reader() TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.initiate_equipment_return(uuid, text, text, text, text, jsonb) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.verify_equipment_return_security(uuid, text, text, text, jsonb, boolean, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.cancel_equipment_return(uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.confirm_equipment_return_receipt(uuid, jsonb, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.resolve_return_discrepancy(uuid, text, text, public.equipment_condition, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.record_equipment_installation(uuid, date, date, text, public.installation_outcome, text, boolean, jsonb) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.confirm_installation_activation(uuid, date, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.get_phase3_eligible_allocations() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.get_outstanding_equipment_overview() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.sync_overdue_return_notifications() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.get_equipment_passport_details(uuid) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.initiate_equipment_return(uuid, text, text, text, text, jsonb) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.verify_equipment_return_security(uuid, text, text, text, jsonb, boolean, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.cancel_equipment_return(uuid, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.confirm_equipment_return_receipt(uuid, jsonb, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.resolve_return_discrepancy(uuid, text, text, public.equipment_condition, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.record_equipment_installation(uuid, date, date, text, public.installation_outcome, text, boolean, jsonb) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.confirm_installation_activation(uuid, date, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.get_phase3_eligible_allocations() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.get_outstanding_equipment_overview() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.sync_overdue_return_notifications() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.get_equipment_passport_details(uuid) TO authenticated, service_role;
