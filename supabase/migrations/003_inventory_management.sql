-- ============================================================================
-- T-Connect Equipment Management System (TCEMS)
-- Incremental Migration 003: Phase 2A Inventory Management & Digital Passports
-- ============================================================================
-- Hardened Review Build:
--   - All physical inventory mutations are restricted to authorized
--     transactional RPCs verified via a private unforgeable transaction context
--     (direct table INSERT/UPDATE/DELETE is blocked at privilege, RLS & trigger levels).
--   - Manual transitions into/out of Reserved, Released, Installed, and Pending
--     Return are blocked outside future authorized request/approval/return workflows.
--   - Partial allocations & partial operational splits for quantity-based
--     accessories use partitioned quantity buckets without altering batch status.
--   - Inactive categories and inactive equipment types cannot receive or increase stock.
--   - Equipment type tracking_mode cannot change once stock records exist.
--   - Each serialized equipment type defines its required serial identifier(s).
-- Preserves all existing employees, departments, authentication, RLS policies,
-- and audit records from Migrations 001 & 002.
-- ============================================================================

-- 1. Safely extend public.audit_action_type enum outside any transaction/DO block
ALTER TYPE public.audit_action_type ADD VALUE IF NOT EXISTS 'INVENTORY_CATEGORY_CREATED';
ALTER TYPE public.audit_action_type ADD VALUE IF NOT EXISTS 'INVENTORY_CATEGORY_UPDATED';
ALTER TYPE public.audit_action_type ADD VALUE IF NOT EXISTS 'EQUIPMENT_TYPE_CREATED';
ALTER TYPE public.audit_action_type ADD VALUE IF NOT EXISTS 'EQUIPMENT_TYPE_UPDATED';
ALTER TYPE public.audit_action_type ADD VALUE IF NOT EXISTS 'INVENTORY_STOCK_RECEIVED';
ALTER TYPE public.audit_action_type ADD VALUE IF NOT EXISTS 'INVENTORY_STOCK_INCREASED';
ALTER TYPE public.audit_action_type ADD VALUE IF NOT EXISTS 'INVENTORY_ITEM_UPDATED';
ALTER TYPE public.audit_action_type ADD VALUE IF NOT EXISTS 'INVENTORY_BULK_IMPORTED';

-- 2. Phase 2A Domain Enums
DO $$ BEGIN
  CREATE TYPE public.equipment_tracking_mode AS ENUM ('serialized', 'quantity');
EXCEPTION
  WHEN duplicate_object THEN NULL;
END $$;

DO $$ BEGIN
  CREATE TYPE public.equipment_condition AS ENUM ('New', 'Good', 'Fair', 'Refurbished', 'Damaged');
EXCEPTION
  WHEN duplicate_object THEN NULL;
END $$;

DO $$ BEGIN
  CREATE TYPE public.equipment_status AS ENUM (
    'Available',
    'Reserved',
    'Released',
    'Installed',
    'Pending Return',
    'Under Maintenance',
    'Faulty'
  );
EXCEPTION
  WHEN duplicate_object THEN NULL;
END $$;

DO $$ BEGIN
  CREATE TYPE public.stock_movement_type AS ENUM (
    'STOCK_RECEIVED',
    'STOCK_INCREASED',
    'STATUS_CHANGED',
    'LOCATION_CHANGED',
    'CONDITION_UPDATED',
    'DETAILS_UPDATED',
    'QUANTITY_STATUS_ADJUSTED',
    'PARTIAL_ALLOCATION',
    'BULK_IMPORTED'
  );
EXCEPTION
  WHEN duplicate_object THEN NULL;
END $$;

-- Ensure enum values exist even if stock_movement_type already existed
ALTER TYPE public.stock_movement_type ADD VALUE IF NOT EXISTS 'QUANTITY_STATUS_ADJUSTED';
ALTER TYPE public.stock_movement_type ADD VALUE IF NOT EXISTS 'PARTIAL_ALLOCATION';

-- 3. Private Role Predicates & Context Guards (never use current_user in SECURITY DEFINER)
CREATE OR REPLACE FUNCTION tcems_private.is_stock_controller()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
  SELECT tcems_private.current_employee_role() = 'Stock Controller';
$$;

CREATE OR REPLACE FUNCTION tcems_private.is_inventory_config_admin()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
  SELECT tcems_private.current_employee_role() IN ('Stock Controller', 'Administrator');
$$;

CREATE OR REPLACE FUNCTION tcems_private.is_inventory_oversight()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
  SELECT tcems_private.current_employee_role() IN (
    'Stock Controller',
    'Administrator',
    'Finance Manager',
    'Managing Director'
  );
$$;

CREATE OR REPLACE FUNCTION tcems_private.assert_stock_controller_context()
RETURNS uuid
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_caller_uid uuid;
  v_jwt_role text;
  v_active_role text;
  v_session_user text;
BEGIN
  v_caller_uid := auth.uid();
  v_jwt_role := auth.role();
  v_active_role := NULLIF(current_setting('role', true), 'none');
  v_session_user := session_user;

  IF v_active_role = 'authenticated'
     AND v_jwt_role = 'authenticated'
     AND v_caller_uid IS NOT NULL
     AND tcems_private.is_stock_controller() THEN
    RETURN v_caller_uid;
  END IF;

  IF v_active_role = 'service_role' AND v_jwt_role = 'service_role' THEN
    RETURN v_caller_uid;
  END IF;

  IF v_session_user IN ('postgres', 'supabase_admin')
     AND COALESCE(v_active_role, v_session_user) IN ('postgres', 'supabase_admin')
     AND NULLIF(v_jwt_role, '') IS NULL
     AND v_caller_uid IS NULL THEN
    RETURN NULL;
  END IF;

  RAISE EXCEPTION 'Permission denied: only active Stock Controllers can modify physical inventory or stock quantities.';
END;
$$;

CREATE OR REPLACE FUNCTION tcems_private.assert_inventory_config_context()
RETURNS uuid
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_caller_uid uuid;
  v_jwt_role text;
  v_active_role text;
  v_session_user text;
BEGIN
  v_caller_uid := auth.uid();
  v_jwt_role := auth.role();
  v_active_role := NULLIF(current_setting('role', true), 'none');
  v_session_user := session_user;

  IF v_active_role = 'authenticated'
     AND v_jwt_role = 'authenticated'
     AND v_caller_uid IS NOT NULL
     AND tcems_private.is_inventory_config_admin() THEN
    RETURN v_caller_uid;
  END IF;

  IF v_active_role = 'service_role' AND v_jwt_role = 'service_role' THEN
    RETURN v_caller_uid;
  END IF;

  IF v_session_user IN ('postgres', 'supabase_admin')
     AND COALESCE(v_active_role, v_session_user) IN ('postgres', 'supabase_admin')
     AND NULLIF(v_jwt_role, '') IS NULL
     AND v_caller_uid IS NULL THEN
    RETURN NULL;
  END IF;

  RAISE EXCEPTION 'Permission denied: only Stock Controllers or Administrators can configure equipment categories and types.';
END;
$$;

-- Unforgeable private execution context table (inaccessible to PUBLIC, anon, authenticated).
-- Only transactional SECURITY DEFINER RPCs may enter/exit this context.
CREATE TABLE IF NOT EXISTS tcems_private.inventory_tx_context (
  pid integer PRIMARY KEY,
  xid bigint NOT NULL,
  rpc_name text NOT NULL,
  allow_workflow_statuses boolean NOT NULL DEFAULT false,
  entered_at timestamptz NOT NULL DEFAULT now()
);

CREATE OR REPLACE FUNCTION tcems_private.enter_inventory_rpc(
  p_rpc_name text,
  p_allow_workflow_statuses boolean DEFAULT false
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
BEGIN
  INSERT INTO tcems_private.inventory_tx_context (pid, xid, rpc_name, allow_workflow_statuses, entered_at)
  VALUES (pg_backend_pid(), txid_current(), p_rpc_name, COALESCE(p_allow_workflow_statuses, false), now())
  ON CONFLICT (pid) DO UPDATE
    SET xid = EXCLUDED.xid,
        rpc_name = EXCLUDED.rpc_name,
        allow_workflow_statuses = EXCLUDED.allow_workflow_statuses,
        entered_at = EXCLUDED.entered_at;
END;
$$;

CREATE OR REPLACE FUNCTION tcems_private.exit_inventory_rpc()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
BEGIN
  DELETE FROM tcems_private.inventory_tx_context WHERE pid = pg_backend_pid();
END;
$$;

-- 4. Unique Asset ID Sequence
CREATE SEQUENCE IF NOT EXISTS tcems_private.equipment_asset_id_seq START WITH 1 INCREMENT BY 1;

-- 5. Inventory Tables
CREATE TABLE IF NOT EXISTS public.equipment_categories (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  code text NOT NULL UNIQUE,
  name text NOT NULL UNIQUE,
  description text NOT NULL DEFAULT '',
  is_active boolean NOT NULL DEFAULT true,
  created_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.equipment_types (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  category_id uuid NOT NULL REFERENCES public.equipment_categories(id) ON DELETE RESTRICT,
  sku_code text NOT NULL UNIQUE,
  name text NOT NULL,
  manufacturer text NOT NULL,
  model text NOT NULL,
  tracking_mode public.equipment_tracking_mode NOT NULL,
  requires_kit_serial boolean NOT NULL DEFAULT false,
  requires_ut_id boolean NOT NULL DEFAULT false,
  requires_router_serial boolean NOT NULL DEFAULT false,
  description text NOT NULL DEFAULT '',
  is_active boolean NOT NULL DEFAULT true,
  created_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT uq_equipment_types_identity UNIQUE (name, manufacturer, model)
);

ALTER TABLE public.equipment_types
  ADD COLUMN IF NOT EXISTS requires_kit_serial boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS requires_ut_id boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS requires_router_serial boolean NOT NULL DEFAULT false;

ALTER TABLE public.equipment_types
  DROP CONSTRAINT IF EXISTS chk_equipment_types_serial_requirements;
ALTER TABLE public.equipment_types
  ADD CONSTRAINT chk_equipment_types_serial_requirements CHECK (
    (tracking_mode = 'quantity' AND NOT requires_kit_serial AND NOT requires_ut_id AND NOT requires_router_serial)
    OR
    (tracking_mode = 'serialized' AND (requires_kit_serial OR requires_ut_id OR requires_router_serial))
  );

CREATE INDEX IF NOT EXISTS idx_equipment_types_category ON public.equipment_types(category_id);
CREATE INDEX IF NOT EXISTS idx_equipment_types_mode ON public.equipment_types(tracking_mode);

CREATE TABLE IF NOT EXISTS public.equipment_items (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  asset_id text NOT NULL UNIQUE,
  equipment_type_id uuid NOT NULL REFERENCES public.equipment_types(id) ON DELETE RESTRICT,
  category_id uuid NOT NULL REFERENCES public.equipment_categories(id) ON DELETE RESTRICT,
  equipment_name text NOT NULL,
  manufacturer text NOT NULL,
  model text NOT NULL,
  tracking_mode public.equipment_tracking_mode NOT NULL,
  kit_serial_number text,
  ut_id text,
  router_serial_number text,
  condition public.equipment_condition NOT NULL DEFAULT 'New',
  current_location text NOT NULL,
  date_received date NOT NULL DEFAULT CURRENT_DATE,
  quantity integer NOT NULL CHECK (quantity >= 0),
  available_quantity integer NOT NULL DEFAULT 0 CHECK (available_quantity >= 0),
  reserved_quantity integer NOT NULL DEFAULT 0 CHECK (reserved_quantity >= 0),
  released_quantity integer NOT NULL DEFAULT 0 CHECK (released_quantity >= 0),
  installed_quantity integer NOT NULL DEFAULT 0 CHECK (installed_quantity >= 0),
  pending_return_quantity integer NOT NULL DEFAULT 0 CHECK (pending_return_quantity >= 0),
  under_maintenance_quantity integer NOT NULL DEFAULT 0 CHECK (under_maintenance_quantity >= 0),
  faulty_quantity integer NOT NULL DEFAULT 0 CHECK (faulty_quantity >= 0),
  status public.equipment_status NOT NULL DEFAULT 'Available',
  notes text NOT NULL DEFAULT '',
  created_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  updated_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.equipment_items
  ADD COLUMN IF NOT EXISTS available_quantity integer NOT NULL DEFAULT 0 CHECK (available_quantity >= 0),
  ADD COLUMN IF NOT EXISTS reserved_quantity integer NOT NULL DEFAULT 0 CHECK (reserved_quantity >= 0),
  ADD COLUMN IF NOT EXISTS released_quantity integer NOT NULL DEFAULT 0 CHECK (released_quantity >= 0),
  ADD COLUMN IF NOT EXISTS installed_quantity integer NOT NULL DEFAULT 0 CHECK (installed_quantity >= 0),
  ADD COLUMN IF NOT EXISTS pending_return_quantity integer NOT NULL DEFAULT 0 CHECK (pending_return_quantity >= 0),
  ADD COLUMN IF NOT EXISTS under_maintenance_quantity integer NOT NULL DEFAULT 0 CHECK (under_maintenance_quantity >= 0),
  ADD COLUMN IF NOT EXISTS faulty_quantity integer NOT NULL DEFAULT 0 CHECK (faulty_quantity >= 0);

ALTER TABLE public.equipment_items
  DROP CONSTRAINT IF EXISTS chk_equipment_quantity_partition;
ALTER TABLE public.equipment_items
  ADD CONSTRAINT chk_equipment_quantity_partition CHECK (
    quantity = available_quantity
             + reserved_quantity
             + released_quantity
             + installed_quantity
             + pending_return_quantity
             + under_maintenance_quantity
             + faulty_quantity
  );

ALTER TABLE public.equipment_items
  DROP CONSTRAINT IF EXISTS chk_serialized_quantity_one;
ALTER TABLE public.equipment_items
  ADD CONSTRAINT chk_serialized_quantity_one CHECK (
    tracking_mode <> 'serialized' OR quantity = 1
  );

CREATE UNIQUE INDEX IF NOT EXISTS uq_equipment_kit_serial
  ON public.equipment_items (upper(trim(kit_serial_number)))
  WHERE kit_serial_number IS NOT NULL AND trim(kit_serial_number) <> '';

CREATE UNIQUE INDEX IF NOT EXISTS uq_equipment_ut_id
  ON public.equipment_items (upper(trim(ut_id)))
  WHERE ut_id IS NOT NULL AND trim(ut_id) <> '';

CREATE UNIQUE INDEX IF NOT EXISTS uq_equipment_router_serial
  ON public.equipment_items (upper(trim(router_serial_number)))
  WHERE router_serial_number IS NOT NULL AND trim(router_serial_number) <> '';

CREATE INDEX IF NOT EXISTS idx_equipment_items_type ON public.equipment_items(equipment_type_id);
CREATE INDEX IF NOT EXISTS idx_equipment_items_category ON public.equipment_items(category_id);
CREATE INDEX IF NOT EXISTS idx_equipment_items_status ON public.equipment_items(status);
CREATE INDEX IF NOT EXISTS idx_equipment_items_mode ON public.equipment_items(tracking_mode);
CREATE INDEX IF NOT EXISTS idx_equipment_items_location ON public.equipment_items(current_location);

CREATE TABLE IF NOT EXISTS public.stock_movements (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  equipment_item_id uuid NOT NULL REFERENCES public.equipment_items(id) ON DELETE RESTRICT,
  asset_id text NOT NULL,
  movement_type public.stock_movement_type NOT NULL,
  quantity_delta integer NOT NULL DEFAULT 0,
  quantity_after integer NOT NULL CHECK (quantity_after >= 0),
  previous_status public.equipment_status,
  new_status public.equipment_status NOT NULL,
  previous_location text,
  new_location text NOT NULL,
  previous_condition public.equipment_condition,
  new_condition public.equipment_condition NOT NULL,
  performed_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  performed_by_email text NOT NULL,
  performed_by_role text NOT NULL,
  reason text NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_stock_movements_item ON public.stock_movements(equipment_item_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_stock_movements_created ON public.stock_movements(created_at DESC);

-- 6. Timestamp & Immutability Triggers
DROP TRIGGER IF EXISTS trg_equipment_categories_updated_at ON public.equipment_categories;
CREATE TRIGGER trg_equipment_categories_updated_at
  BEFORE UPDATE ON public.equipment_categories
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.set_updated_at();

DROP TRIGGER IF EXISTS trg_equipment_types_updated_at ON public.equipment_types;
CREATE TRIGGER trg_equipment_types_updated_at
  BEFORE UPDATE ON public.equipment_types
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.set_updated_at();

DROP TRIGGER IF EXISTS trg_equipment_items_updated_at ON public.equipment_items;
CREATE TRIGGER trg_equipment_items_updated_at
  BEFORE UPDATE ON public.equipment_items
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.set_updated_at();

CREATE OR REPLACE FUNCTION tcems_private.block_stock_movement_mutation()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = tcems_private, public
AS $$
BEGIN
  RAISE EXCEPTION 'Stock movement ledger entries are immutable and cannot be modified or deleted.';
END;
$$;

DROP TRIGGER IF EXISTS trg_stock_movements_immutable ON public.stock_movements;
CREATE TRIGGER trg_stock_movements_immutable
  BEFORE UPDATE OR DELETE ON public.stock_movements
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.block_stock_movement_mutation();

-- 7. Write Guards & Automatic Audit Triggers for Categories & Equipment Types
CREATE OR REPLACE FUNCTION tcems_private.enforce_inventory_config_write_guard()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_caller_uid uuid;
  v_cat_active boolean;
  v_has_stock boolean;
BEGIN
  v_caller_uid := tcems_private.assert_inventory_config_context();

  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'Configuration records cannot be deleted; deactivate them instead.';
  END IF;

  IF TG_OP = 'INSERT' THEN
    NEW.created_by := COALESCE(NEW.created_by, v_caller_uid);
  ELSIF TG_OP = 'UPDATE' THEN
    IF NEW.id IS DISTINCT FROM OLD.id OR NEW.created_at IS DISTINCT FROM OLD.created_at THEN
      RAISE EXCEPTION 'Protected configuration metadata (id, created_at) cannot be modified.';
    END IF;
  END IF;

  IF TG_TABLE_NAME = 'equipment_categories' THEN
    NEW.code := upper(trim(NEW.code));
    NEW.name := trim(NEW.name);
    NEW.description := COALESCE(trim(NEW.description), '');
  ELSIF TG_TABLE_NAME = 'equipment_types' THEN
    NEW.sku_code := upper(trim(NEW.sku_code));
    NEW.name := trim(NEW.name);
    NEW.manufacturer := trim(NEW.manufacturer);
    NEW.model := trim(NEW.model);
    NEW.description := COALESCE(trim(NEW.description), '');
    NEW.requires_kit_serial := COALESCE(NEW.requires_kit_serial, false);
    NEW.requires_ut_id := COALESCE(NEW.requires_ut_id, false);
    NEW.requires_router_serial := COALESCE(NEW.requires_router_serial, false);

    -- Enforce active parent category on creation or category reassignment
    IF TG_OP = 'INSERT' OR NEW.category_id IS DISTINCT FROM OLD.category_id THEN
      SELECT is_active INTO v_cat_active
      FROM public.equipment_categories
      WHERE id = NEW.category_id;

      IF v_cat_active IS NULL OR NOT v_cat_active THEN
        RAISE EXCEPTION 'Cannot assign equipment type % to a nonexistent or inactive category.', NEW.sku_code;
      END IF;
    END IF;

    IF NEW.tracking_mode = 'quantity' THEN
      NEW.requires_kit_serial := false;
      NEW.requires_ut_id := false;
      NEW.requires_router_serial := false;
    ELSE
      IF NOT (NEW.requires_kit_serial OR NEW.requires_ut_id OR NEW.requires_router_serial) THEN
        RAISE EXCEPTION 'Serialized equipment type % must require at least one identifier (Kit Serial Number, UT ID, or Router Serial Number).', NEW.sku_code;
      END IF;
    END IF;

    IF TG_OP = 'UPDATE' THEN
      SELECT EXISTS (
        SELECT 1 FROM public.equipment_items WHERE equipment_type_id = OLD.id LIMIT 1
      ) INTO v_has_stock;

      -- Prevent tracking_mode changes once stock exists
      IF NEW.tracking_mode IS DISTINCT FROM OLD.tracking_mode AND v_has_stock THEN
        RAISE EXCEPTION 'Cannot change tracking_mode for equipment type % because stock records already exist.', OLD.sku_code;
      END IF;

      -- Prevent tightening serial rules if existing stock violates the new requirement
      IF v_has_stock THEN
        IF NEW.requires_kit_serial AND NOT OLD.requires_kit_serial
           AND EXISTS (SELECT 1 FROM public.equipment_items WHERE equipment_type_id = OLD.id AND kit_serial_number IS NULL) THEN
          RAISE EXCEPTION 'Cannot require Kit Serial Number on % because existing stock records lack a Kit Serial Number.', OLD.sku_code;
        END IF;
        IF NEW.requires_ut_id AND NOT OLD.requires_ut_id
           AND EXISTS (SELECT 1 FROM public.equipment_items WHERE equipment_type_id = OLD.id AND ut_id IS NULL) THEN
          RAISE EXCEPTION 'Cannot require UT ID on % because existing stock records lack a UT ID.', OLD.sku_code;
        END IF;
        IF NEW.requires_router_serial AND NOT OLD.requires_router_serial
           AND EXISTS (SELECT 1 FROM public.equipment_items WHERE equipment_type_id = OLD.id AND router_serial_number IS NULL) THEN
          RAISE EXCEPTION 'Cannot require Router Serial Number on % because existing stock records lack a Router Serial Number.', OLD.sku_code;
        END IF;
      END IF;
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_equipment_category_write_guard ON public.equipment_categories;
CREATE TRIGGER trg_equipment_category_write_guard
  BEFORE INSERT OR UPDATE OR DELETE ON public.equipment_categories
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.enforce_inventory_config_write_guard();

DROP TRIGGER IF EXISTS trg_equipment_type_write_guard ON public.equipment_types;
CREATE TRIGGER trg_equipment_type_write_guard
  BEFORE INSERT OR UPDATE OR DELETE ON public.equipment_types
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.enforce_inventory_config_write_guard();

CREATE OR REPLACE FUNCTION tcems_private.audit_inventory_config_changes()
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
    SELECT email, role::text INTO v_actor_email, v_actor_role
    FROM public.employees WHERE id = v_actor_id;
  END IF;
  v_actor_email := COALESCE(v_actor_email, 'system@tconnect.internal');
  v_actor_role := COALESCE(v_actor_role, 'Supabase Dashboard / System');

  IF TG_TABLE_NAME = 'equipment_categories' THEN
    IF TG_OP = 'INSERT' THEN
      INSERT INTO public.audit_logs (
        actor_id, actor_email, actor_role, action, summary, new_values
      ) VALUES (
        v_actor_id, v_actor_email, v_actor_role,
        'INVENTORY_CATEGORY_CREATED',
        format('Created equipment category %s (%s).', NEW.name, NEW.code),
        jsonb_build_object('code', NEW.code, 'name', NEW.name, 'is_active', NEW.is_active)
      );
    ELSIF TG_OP = 'UPDATE' THEN
      INSERT INTO public.audit_logs (
        actor_id, actor_email, actor_role, action, summary, previous_values, new_values
      ) VALUES (
        v_actor_id, v_actor_email, v_actor_role,
        'INVENTORY_CATEGORY_UPDATED',
        format('Updated equipment category %s (%s).', NEW.name, NEW.code),
        jsonb_build_object('code', OLD.code, 'name', OLD.name, 'is_active', OLD.is_active),
        jsonb_build_object('code', NEW.code, 'name', NEW.name, 'is_active', NEW.is_active)
      );
    END IF;
  ELSIF TG_TABLE_NAME = 'equipment_types' THEN
    IF TG_OP = 'INSERT' THEN
      INSERT INTO public.audit_logs (
        actor_id, actor_email, actor_role, action, summary, new_values
      ) VALUES (
        v_actor_id, v_actor_email, v_actor_role,
        'EQUIPMENT_TYPE_CREATED',
        format('Registered equipment type %s (%s · %s mode).', NEW.name, NEW.sku_code, NEW.tracking_mode::text),
        jsonb_build_object(
          'sku_code', NEW.sku_code,
          'name', NEW.name,
          'manufacturer', NEW.manufacturer,
          'model', NEW.model,
          'tracking_mode', NEW.tracking_mode::text,
          'requires_kit_serial', NEW.requires_kit_serial,
          'requires_ut_id', NEW.requires_ut_id,
          'requires_router_serial', NEW.requires_router_serial
        )
      );
    ELSIF TG_OP = 'UPDATE' THEN
      INSERT INTO public.audit_logs (
        actor_id, actor_email, actor_role, action, summary, previous_values, new_values
      ) VALUES (
        v_actor_id, v_actor_email, v_actor_role,
        'EQUIPMENT_TYPE_UPDATED',
        format('Updated equipment type %s (%s).', NEW.name, NEW.sku_code),
        jsonb_build_object(
          'name', OLD.name,
          'manufacturer', OLD.manufacturer,
          'model', OLD.model,
          'tracking_mode', OLD.tracking_mode::text,
          'requires_kit_serial', OLD.requires_kit_serial,
          'requires_ut_id', OLD.requires_ut_id,
          'requires_router_serial', OLD.requires_router_serial,
          'is_active', OLD.is_active
        ),
        jsonb_build_object(
          'name', NEW.name,
          'manufacturer', NEW.manufacturer,
          'model', NEW.model,
          'tracking_mode', NEW.tracking_mode::text,
          'requires_kit_serial', NEW.requires_kit_serial,
          'requires_ut_id', NEW.requires_ut_id,
          'requires_router_serial', NEW.requires_router_serial,
          'is_active', NEW.is_active
        )
      );
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_audit_equipment_category_changes ON public.equipment_categories;
CREATE TRIGGER trg_audit_equipment_category_changes
  AFTER INSERT OR UPDATE ON public.equipment_categories
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.audit_inventory_config_changes();

DROP TRIGGER IF EXISTS trg_audit_equipment_type_changes ON public.equipment_types;
CREATE TRIGGER trg_audit_equipment_type_changes
  AFTER INSERT OR UPDATE ON public.equipment_types
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.audit_inventory_config_changes();

-- 8. Equipment Items Write Guard
--    - Enforces execution strictly within an authorized transactional RPC context.
--    - Validates active category & equipment type for receiving & increasing stock.
--    - Auto-generates unique TC-AST-XXXXXX Asset IDs.
--    - Enforces per-type serial identifier requirements & quantity partitions.
--    - Blocks manual transitions involving Reserved, Released, Installed, Pending Return.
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
  -- Must be invoked inside an authorized transactional RPC
  SELECT rpc_name, allow_workflow_statuses
  INTO v_rpc_name, v_allow_workflow
  FROM tcems_private.inventory_tx_context
  WHERE pid = pg_backend_pid() AND xid = txid_current();

  IF v_rpc_name IS NULL THEN
    RAISE EXCEPTION 'Direct mutations to equipment_items are prohibited. Use authorized inventory transactional RPCs so stock movements and audit logs are recorded.';
  END IF;

  -- Workflow allocations still validate system/actor privileges, while manual RPCs require Stock Controller
  IF NOT v_allow_workflow THEN
    v_caller_uid := tcems_private.assert_stock_controller_context();
  ELSE
    v_caller_uid := auth.uid();
  END IF;

  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'Equipment inventory records cannot be deleted; mark status as Faulty instead.';
  END IF;

  -- Normalize serial numbers and strings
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
    IF NOT v_type.category_is_active THEN
      RAISE EXCEPTION 'Cannot receive stock under an inactive equipment category.';
    END IF;
    IF NOT v_type.type_is_active THEN
      RAISE EXCEPTION 'Cannot receive stock for an inactive equipment type (%).', v_type.sku_code;
    END IF;

    IF NOT v_allow_workflow AND NEW.status IN ('Reserved', 'Released', 'Installed', 'Pending Return') THEN
      RAISE EXCEPTION 'Manual intake cannot assign workflow status %. Allowed intake statuses: Available, Under Maintenance, Faulty.', NEW.status::text;
    END IF;

    -- Sync catalog fields and generate guaranteed unique Asset ID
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

    -- Initialize exact partitioned bucket quantities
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
       OR NEW.created_at IS DISTINCT FROM OLD.created_at THEN
      RAISE EXCEPTION 'Protected asset identity fields (id, asset_id, equipment_type_id, tracking_mode, created_at) are immutable.';
    END IF;

    NEW.updated_by := COALESCE(v_caller_uid, NEW.updated_by);

    IF NEW.quantity < 0 THEN
      RAISE EXCEPTION 'Stock quantity cannot become negative.';
    END IF;

    -- Prevent increasing stock under inactive category or equipment type
    IF NEW.quantity > OLD.quantity THEN
      IF NOT v_type.category_is_active THEN
        RAISE EXCEPTION 'Cannot increase stock under an inactive equipment category.';
      END IF;
      IF NOT v_type.type_is_active THEN
        RAISE EXCEPTION 'Cannot increase stock under an inactive equipment type (%).', v_type.sku_code;
      END IF;
    END IF;

    -- Prevent manual transitions into or out of workflow statuses outside authorized future workflows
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

      -- Enforce valid serialized workflow transitions & duplicate allocation prevention
      IF NEW.status IS DISTINCT FROM OLD.status THEN
        IF NEW.status = 'Reserved' AND OLD.status <> 'Available' THEN
          RAISE EXCEPTION 'Duplicate allocation blocked: asset % is currently % and cannot be Reserved.', OLD.asset_id, OLD.status::text;
        END IF;
        IF NEW.status = 'Released' AND OLD.status NOT IN ('Available', 'Reserved') THEN
          RAISE EXCEPTION 'Duplicate allocation blocked: asset % is currently % and cannot be Released.', OLD.asset_id, OLD.status::text;
        END IF;
        IF NEW.status = 'Installed' AND OLD.status NOT IN ('Available', 'Reserved', 'Released') THEN
          RAISE EXCEPTION 'Invalid lifecycle transition: asset % cannot move from % to Installed.', OLD.asset_id, OLD.status::text;
        END IF;
      END IF;

      -- Keep serialized unit buckets aligned with status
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

      -- Quantity batches with any available or workflow-allocated units stay in operational 'Available' batch status
      IF NEW.available_quantity > 0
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

DROP TRIGGER IF EXISTS trg_equipment_item_write_guard ON public.equipment_items;
CREATE TRIGGER trg_equipment_item_write_guard
  BEFORE INSERT OR UPDATE OR DELETE ON public.equipment_items
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.enforce_equipment_item_write_guard();

-- 9. Automatic Audit Trigger on Stock Movements
CREATE OR REPLACE FUNCTION tcems_private.audit_stock_movement()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_action public.audit_action_type;
  v_item record;
  v_summary text;
BEGIN
  -- Bulk imports log one consolidated INVENTORY_BULK_IMPORTED summary record
  IF NEW.movement_type = 'BULK_IMPORTED' THEN
    RETURN NEW;
  END IF;

  SELECT equipment_name, tracking_mode, available_quantity, reserved_quantity, under_maintenance_quantity, faulty_quantity
  INTO v_item
  FROM public.equipment_items
  WHERE id = NEW.equipment_item_id;

  IF NEW.movement_type = 'STOCK_RECEIVED' THEN
    v_action := 'INVENTORY_STOCK_RECEIVED';
    v_summary := format('Received %s unit(s) of %s [%s] at %s.', GREATEST(NEW.quantity_delta, 1), COALESCE(v_item.equipment_name, 'Equipment'), NEW.asset_id, NEW.new_location);
  ELSIF NEW.movement_type = 'STOCK_INCREASED' THEN
    v_action := 'INVENTORY_STOCK_INCREASED';
    v_summary := format('Increased stock for %s [%s] by +%s (new qty: %s, available: %s).', COALESCE(v_item.equipment_name, 'Equipment'), NEW.asset_id, NEW.quantity_delta, NEW.quantity_after, COALESCE(v_item.available_quantity, NEW.quantity_after));
  ELSE
    v_action := 'INVENTORY_ITEM_UPDATED';
    v_summary := format('Updated %s [%s] (%s): status %s, location %s, condition %s.', COALESCE(v_item.equipment_name, 'Equipment'), NEW.asset_id, NEW.movement_type::text, NEW.new_status::text, NEW.new_location, NEW.new_condition::text);
  END IF;

  INSERT INTO public.audit_logs (
    actor_id, actor_email, actor_role, action, summary, previous_values, new_values
  ) VALUES (
    NEW.performed_by,
    NEW.performed_by_email,
    NEW.performed_by_role,
    v_action,
    v_summary,
    jsonb_build_object(
      'asset_id', NEW.asset_id,
      'status', NEW.previous_status::text,
      'location', NEW.previous_location,
      'condition', NEW.previous_condition::text
    ),
    jsonb_build_object(
      'asset_id', NEW.asset_id,
      'movement_type', NEW.movement_type::text,
      'quantity_delta', NEW.quantity_delta,
      'quantity_after', NEW.quantity_after,
      'available_quantity', v_item.available_quantity,
      'reserved_quantity', v_item.reserved_quantity,
      'under_maintenance_quantity', v_item.under_maintenance_quantity,
      'faulty_quantity', v_item.faulty_quantity,
      'status', NEW.new_status::text,
      'location', NEW.new_location,
      'condition', NEW.new_condition::text,
      'reason', NEW.reason
    )
  );

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_audit_stock_movement ON public.stock_movements;
CREATE TRIGGER trg_audit_stock_movement
  AFTER INSERT ON public.stock_movements
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.audit_stock_movement();

-- 10. Atomic Transactional RPCs for Inventory Stock Movements
CREATE OR REPLACE FUNCTION public.receive_equipment_stock(
  p_equipment_type_id uuid,
  p_condition public.equipment_condition DEFAULT 'New',
  p_current_location text DEFAULT '',
  p_date_received date DEFAULT CURRENT_DATE,
  p_quantity integer DEFAULT 1,
  p_status public.equipment_status DEFAULT 'Available',
  p_kit_serial_number text DEFAULT NULL,
  p_ut_id text DEFAULT NULL,
  p_router_serial_number text DEFAULT NULL,
  p_notes text DEFAULT ''
)
RETURNS public.equipment_items
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_actor_id uuid;
  v_actor_email text;
  v_actor_role text;
  v_created public.equipment_items;
BEGIN
  v_actor_id := tcems_private.assert_stock_controller_context();

  IF p_status IN ('Reserved', 'Released', 'Installed', 'Pending Return') THEN
    RAISE EXCEPTION 'Cannot receive stock directly with workflow status %. Allowed statuses: Available, Under Maintenance, Faulty.', p_status::text;
  END IF;

  IF v_actor_id IS NOT NULL THEN
    SELECT email, role::text INTO v_actor_email, v_actor_role
    FROM public.employees WHERE id = v_actor_id;
  END IF;
  v_actor_email := COALESCE(v_actor_email, 'system@tconnect.internal');
  v_actor_role := COALESCE(v_actor_role, 'Stock Controller');

  PERFORM tcems_private.enter_inventory_rpc('receive_equipment_stock', false);

  BEGIN
    INSERT INTO public.equipment_items (
      asset_id,
      equipment_type_id,
      category_id,
      equipment_name,
      manufacturer,
      model,
      tracking_mode,
      kit_serial_number,
      ut_id,
      router_serial_number,
      condition,
      current_location,
      date_received,
      quantity,
      status,
      notes,
      created_by,
      updated_by
    ) VALUES (
      'PENDING',
      p_equipment_type_id,
      p_equipment_type_id,
      'PENDING',
      'PENDING',
      'PENDING',
      'serialized',
      p_kit_serial_number,
      p_ut_id,
      p_router_serial_number,
      p_condition,
      p_current_location,
      COALESCE(p_date_received, CURRENT_DATE),
      p_quantity,
      p_status,
      COALESCE(p_notes, ''),
      v_actor_id,
      v_actor_id
    )
    RETURNING * INTO v_created;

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
      v_created.id,
      v_created.asset_id,
      'STOCK_RECEIVED',
      v_created.quantity,
      v_created.quantity,
      NULL,
      v_created.status,
      NULL,
      v_created.current_location,
      NULL,
      v_created.condition,
      v_actor_id,
      v_actor_email,
      v_actor_role,
      COALESCE(NULLIF(trim(p_notes), ''), 'Initial stock receipt')
    );

    PERFORM tcems_private.exit_inventory_rpc();
    RETURN v_created;
  EXCEPTION
    WHEN OTHERS THEN
      PERFORM tcems_private.exit_inventory_rpc();
      RAISE;
  END;
END;
$$;

CREATE OR REPLACE FUNCTION public.increase_equipment_stock(
  p_item_id uuid,
  p_added_quantity integer,
  p_location text DEFAULT NULL,
  p_reason text DEFAULT ''
)
RETURNS public.equipment_items
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_actor_id uuid;
  v_actor_email text;
  v_actor_role text;
  v_existing public.equipment_items;
  v_type_active boolean;
  v_cat_active boolean;
  v_updated public.equipment_items;
  v_next_location text;
BEGIN
  v_actor_id := tcems_private.assert_stock_controller_context();

  IF p_added_quantity IS NULL OR p_added_quantity <= 0 THEN
    RAISE EXCEPTION 'Added stock quantity must be a positive integer greater than zero.';
  END IF;

  SELECT * INTO v_existing
  FROM public.equipment_items
  WHERE id = p_item_id
  FOR UPDATE;

  IF v_existing IS NULL THEN
    RAISE EXCEPTION 'Equipment record not found.';
  END IF;

  IF v_existing.tracking_mode <> 'quantity' THEN
    RAISE EXCEPTION 'Cannot increase quantity on serialized asset %. Receive each serialized unit separately.', v_existing.asset_id;
  END IF;

  SELECT et.is_active, ec.is_active
  INTO v_type_active, v_cat_active
  FROM public.equipment_types et
  JOIN public.equipment_categories ec ON ec.id = et.category_id
  WHERE et.id = v_existing.equipment_type_id;

  IF NOT COALESCE(v_cat_active, false) THEN
    RAISE EXCEPTION 'Cannot increase stock under an inactive equipment category.';
  END IF;
  IF NOT COALESCE(v_type_active, false) THEN
    RAISE EXCEPTION 'Cannot increase stock under an inactive equipment type.';
  END IF;

  IF v_actor_id IS NOT NULL THEN
    SELECT email, role::text INTO v_actor_email, v_actor_role
    FROM public.employees WHERE id = v_actor_id;
  END IF;
  v_actor_email := COALESCE(v_actor_email, 'system@tconnect.internal');
  v_actor_role := COALESCE(v_actor_role, 'Stock Controller');

  v_next_location := COALESCE(NULLIF(trim(COALESCE(p_location, '')), ''), v_existing.current_location);

  PERFORM tcems_private.enter_inventory_rpc('increase_equipment_stock', false);

  BEGIN
    UPDATE public.equipment_items
    SET quantity = v_existing.quantity + p_added_quantity,
        available_quantity = v_existing.available_quantity + p_added_quantity,
        status = 'Available',
        current_location = v_next_location,
        date_received = CURRENT_DATE,
        updated_by = v_actor_id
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
      'STOCK_INCREASED',
      p_added_quantity,
      v_updated.quantity,
      v_existing.status,
      v_updated.status,
      v_existing.current_location,
      v_updated.current_location,
      v_existing.condition,
      v_updated.condition,
      v_actor_id,
      v_actor_email,
      v_actor_role,
      COALESCE(NULLIF(trim(p_reason), ''), format('Received +%s additional units (available: %s)', p_added_quantity, v_updated.available_quantity))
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

-- Operational partial status adjustment for quantity-based batches
-- Allows moving N units between Available, Under Maintenance, and Faulty
-- without altering the batch status of remaining available or allocated stock.
CREATE OR REPLACE FUNCTION public.adjust_quantity_batch_breakdown(
  p_item_id uuid,
  p_from_status public.equipment_status,
  p_to_status public.equipment_status,
  p_quantity integer,
  p_location text DEFAULT NULL,
  p_reason text DEFAULT ''
)
RETURNS public.equipment_items
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_actor_id uuid;
  v_actor_email text;
  v_actor_role text;
  v_existing public.equipment_items;
  v_updated public.equipment_items;
  v_avail integer;
  v_maint integer;
  v_faulty integer;
  v_next_location text;
  v_next_status public.equipment_status;
BEGIN
  v_actor_id := tcems_private.assert_stock_controller_context();

  IF p_quantity IS NULL OR p_quantity <= 0 THEN
    RAISE EXCEPTION 'Adjustment quantity must be a positive integer greater than zero.';
  END IF;

  IF p_from_status NOT IN ('Available', 'Under Maintenance', 'Faulty')
     OR p_to_status NOT IN ('Available', 'Under Maintenance', 'Faulty') THEN
    RAISE EXCEPTION 'Manual partial quantity adjustments only permit operational statuses (Available, Under Maintenance, Faulty).';
  END IF;

  IF p_from_status = p_to_status THEN
    RAISE EXCEPTION 'Source and target statuses must differ.';
  END IF;

  SELECT * INTO v_existing
  FROM public.equipment_items
  WHERE id = p_item_id
  FOR UPDATE;

  IF v_existing IS NULL THEN
    RAISE EXCEPTION 'Equipment record not found.';
  END IF;

  IF v_existing.tracking_mode <> 'quantity' THEN
    RAISE EXCEPTION 'Partial quantity adjustment applies only to quantity-based accessories.';
  END IF;

  v_avail := v_existing.available_quantity;
  v_maint := v_existing.under_maintenance_quantity;
  v_faulty := v_existing.faulty_quantity;

  IF p_from_status = 'Available' THEN
    IF v_avail < p_quantity THEN
      RAISE EXCEPTION 'Insufficient Available quantity in % (% available, requested %).', v_existing.asset_id, v_avail, p_quantity;
    END IF;
    v_avail := v_avail - p_quantity;
  ELSIF p_from_status = 'Under Maintenance' THEN
    IF v_maint < p_quantity THEN
      RAISE EXCEPTION 'Insufficient Under Maintenance quantity in % (% in maintenance, requested %).', v_existing.asset_id, v_maint, p_quantity;
    END IF;
    v_maint := v_maint - p_quantity;
  ELSIF p_from_status = 'Faulty' THEN
    IF v_faulty < p_quantity THEN
      RAISE EXCEPTION 'Insufficient Faulty quantity in % (% faulty, requested %).', v_existing.asset_id, v_faulty, p_quantity;
    END IF;
    v_faulty := v_faulty - p_quantity;
  END IF;

  IF p_to_status = 'Available' THEN
    v_avail := v_avail + p_quantity;
  ELSIF p_to_status = 'Under Maintenance' THEN
    v_maint := v_maint + p_quantity;
  ELSIF p_to_status = 'Faulty' THEN
    v_faulty := v_faulty + p_quantity;
  END IF;

  -- Preserve batch status as Available whenever any unallocated or allocated serviceable units exist
  IF v_avail > 0
     OR v_existing.reserved_quantity > 0
     OR v_existing.released_quantity > 0
     OR v_existing.installed_quantity > 0
     OR v_existing.pending_return_quantity > 0 THEN
    v_next_status := 'Available';
  ELSIF v_maint > 0 THEN
    v_next_status := 'Under Maintenance';
  ELSE
    v_next_status := 'Faulty';
  END IF;

  IF v_actor_id IS NOT NULL THEN
    SELECT email, role::text INTO v_actor_email, v_actor_role
    FROM public.employees WHERE id = v_actor_id;
  END IF;
  v_actor_email := COALESCE(v_actor_email, 'system@tconnect.internal');
  v_actor_role := COALESCE(v_actor_role, 'Stock Controller');
  v_next_location := COALESCE(NULLIF(trim(COALESCE(p_location, '')), ''), v_existing.current_location);

  PERFORM tcems_private.enter_inventory_rpc('adjust_quantity_batch_breakdown', false);

  BEGIN
    UPDATE public.equipment_items
    SET available_quantity = v_avail,
        under_maintenance_quantity = v_maint,
        faulty_quantity = v_faulty,
        status = v_next_status,
        current_location = v_next_location,
        updated_by = v_actor_id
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
      'QUANTITY_STATUS_ADJUSTED',
      0,
      v_updated.quantity,
      v_existing.status,
      v_updated.status,
      v_existing.current_location,
      v_updated.current_location,
      v_existing.condition,
      v_updated.condition,
      v_actor_id,
      v_actor_email,
      v_actor_role,
      COALESCE(
        NULLIF(trim(p_reason), ''),
        format('Moved %s unit(s) from %s to %s (Available: %s/%s)', p_quantity, p_from_status::text, p_to_status::text, v_updated.available_quantity, v_updated.quantity)
      )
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

-- Private workflow-only atomic partial allocation helper for future Request/Approval/Return workflows.
-- Revoked from PUBLIC, anon, and authenticated so manual callers cannot bypass workflows.
CREATE OR REPLACE FUNCTION tcems_private.transition_quantity_stock_allocation(
  p_item_id uuid,
  p_from_status public.equipment_status,
  p_to_status public.equipment_status,
  p_quantity integer,
  p_location text DEFAULT NULL,
  p_reason text DEFAULT '',
  p_actor_id uuid DEFAULT NULL
)
RETURNS public.equipment_items
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_actor_id uuid;
  v_actor_email text;
  v_actor_role text;
  v_existing public.equipment_items;
  v_updated public.equipment_items;
  v_avail integer;
  v_res integer;
  v_rel integer;
  v_inst integer;
  v_pret integer;
  v_maint integer;
  v_faulty integer;
  v_next_location text;
BEGIN
  IF p_quantity IS NULL OR p_quantity <= 0 THEN
    RAISE EXCEPTION 'Allocation quantity must be a positive integer greater than zero.';
  END IF;
  IF p_from_status = p_to_status THEN
    RAISE EXCEPTION 'Source and target statuses must differ.';
  END IF;

  SELECT * INTO v_existing
  FROM public.equipment_items
  WHERE id = p_item_id
  FOR UPDATE;

  IF v_existing IS NULL THEN
    RAISE EXCEPTION 'Equipment record not found.';
  END IF;
  IF v_existing.tracking_mode <> 'quantity' THEN
    RAISE EXCEPTION 'Partial allocation helper applies only to quantity-based stock.';
  END IF;

  v_avail := v_existing.available_quantity;
  v_res := v_existing.reserved_quantity;
  v_rel := v_existing.released_quantity;
  v_inst := v_existing.installed_quantity;
  v_pret := v_existing.pending_return_quantity;
  v_maint := v_existing.under_maintenance_quantity;
  v_faulty := v_existing.faulty_quantity;

  -- Decrement source bucket safely
  CASE p_from_status
    WHEN 'Available' THEN
      IF v_avail < p_quantity THEN RAISE EXCEPTION 'Insufficient Available units (% < %).', v_avail, p_quantity; END IF;
      v_avail := v_avail - p_quantity;
    WHEN 'Reserved' THEN
      IF v_res < p_quantity THEN RAISE EXCEPTION 'Insufficient Reserved units (% < %).', v_res, p_quantity; END IF;
      v_res := v_res - p_quantity;
    WHEN 'Released' THEN
      IF v_rel < p_quantity THEN RAISE EXCEPTION 'Insufficient Released units (% < %).', v_rel, p_quantity; END IF;
      v_rel := v_rel - p_quantity;
    WHEN 'Installed' THEN
      IF v_inst < p_quantity THEN RAISE EXCEPTION 'Insufficient Installed units (% < %).', v_inst, p_quantity; END IF;
      v_inst := v_inst - p_quantity;
    WHEN 'Pending Return' THEN
      IF v_pret < p_quantity THEN RAISE EXCEPTION 'Insufficient Pending Return units (% < %).', v_pret, p_quantity; END IF;
      v_pret := v_pret - p_quantity;
    WHEN 'Under Maintenance' THEN
      IF v_maint < p_quantity THEN RAISE EXCEPTION 'Insufficient Under Maintenance units (% < %).', v_maint, p_quantity; END IF;
      v_maint := v_maint - p_quantity;
    WHEN 'Faulty' THEN
      IF v_faulty < p_quantity THEN RAISE EXCEPTION 'Insufficient Faulty units (% < %).', v_faulty, p_quantity; END IF;
      v_faulty := v_faulty - p_quantity;
  END CASE;

  -- Increment target bucket
  CASE p_to_status
    WHEN 'Available' THEN v_avail := v_avail + p_quantity;
    WHEN 'Reserved' THEN v_res := v_res + p_quantity;
    WHEN 'Released' THEN v_rel := v_rel + p_quantity;
    WHEN 'Installed' THEN v_inst := v_inst + p_quantity;
    WHEN 'Pending Return' THEN v_pret := v_pret + p_quantity;
    WHEN 'Under Maintenance' THEN v_maint := v_maint + p_quantity;
    WHEN 'Faulty' THEN v_faulty := v_faulty + p_quantity;
  END CASE;

  v_actor_id := COALESCE(p_actor_id, auth.uid());
  IF v_actor_id IS NOT NULL THEN
    SELECT email, role::text INTO v_actor_email, v_actor_role
    FROM public.employees WHERE id = v_actor_id;
  END IF;
  v_actor_email := COALESCE(v_actor_email, 'system@tconnect.internal');
  v_actor_role := COALESCE(v_actor_role, 'Workflow Engine');
  v_next_location := COALESCE(NULLIF(trim(COALESCE(p_location, '')), ''), v_existing.current_location);

  PERFORM tcems_private.enter_inventory_rpc('workflow_quantity_allocation', true);

  BEGIN
    -- Note: batch status remains 'Available' so unallocated stock in the same batch is unaffected
    UPDATE public.equipment_items
    SET available_quantity = v_avail,
        reserved_quantity = v_res,
        released_quantity = v_rel,
        installed_quantity = v_inst,
        pending_return_quantity = v_pret,
        under_maintenance_quantity = v_maint,
        faulty_quantity = v_faulty,
        current_location = v_next_location,
        updated_by = v_actor_id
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
      'PARTIAL_ALLOCATION',
      0,
      v_updated.quantity,
      p_from_status,
      p_to_status,
      v_existing.current_location,
      v_updated.current_location,
      v_existing.condition,
      v_updated.condition,
      v_actor_id,
      v_actor_email,
      v_actor_role,
      COALESCE(NULLIF(trim(p_reason), ''), format('Partial workflow transition of %s unit(s): %s -> %s', p_quantity, p_from_status::text, p_to_status::text))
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

CREATE OR REPLACE FUNCTION public.update_equipment_item_state(
  p_item_id uuid,
  p_status public.equipment_status DEFAULT NULL,
  p_condition public.equipment_condition DEFAULT NULL,
  p_current_location text DEFAULT NULL,
  p_notes text DEFAULT NULL,
  p_reason text DEFAULT ''
)
RETURNS public.equipment_items
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_actor_id uuid;
  v_actor_email text;
  v_actor_role text;
  v_existing public.equipment_items;
  v_updated public.equipment_items;
  v_next_status public.equipment_status;
  v_next_condition public.equipment_condition;
  v_next_location text;
  v_next_notes text;
  v_movement_type public.stock_movement_type;
  v_avail integer;
  v_maint integer;
  v_faulty integer;
  v_allocated integer;
BEGIN
  v_actor_id := tcems_private.assert_stock_controller_context();

  SELECT * INTO v_existing
  FROM public.equipment_items
  WHERE id = p_item_id
  FOR UPDATE;

  IF v_existing IS NULL THEN
    RAISE EXCEPTION 'Equipment record not found.';
  END IF;

  IF v_actor_id IS NOT NULL THEN
    SELECT email, role::text INTO v_actor_email, v_actor_role
    FROM public.employees WHERE id = v_actor_id;
  END IF;
  v_actor_email := COALESCE(v_actor_email, 'system@tconnect.internal');
  v_actor_role := COALESCE(v_actor_role, 'Stock Controller');

  v_next_status := COALESCE(p_status, v_existing.status);
  v_next_condition := COALESCE(p_condition, v_existing.condition);
  v_next_location := COALESCE(NULLIF(trim(COALESCE(p_current_location, '')), ''), v_existing.current_location);
  v_next_notes := COALESCE(p_notes, v_existing.notes);

  IF v_next_status IS NOT DISTINCT FROM v_existing.status
     AND v_next_condition IS NOT DISTINCT FROM v_existing.condition
     AND v_next_location IS NOT DISTINCT FROM v_existing.current_location
     AND trim(v_next_notes) IS NOT DISTINCT FROM v_existing.notes THEN
    RETURN v_existing;
  END IF;

  -- Explicitly enforce manual status restrictions
  IF v_next_status IS DISTINCT FROM v_existing.status THEN
    IF v_next_status IN ('Reserved', 'Released', 'Installed', 'Pending Return') THEN
      RAISE EXCEPTION 'Manual transition to % is prohibited outside authorized request, approval, and return workflows.', v_next_status::text;
    END IF;
    IF v_existing.status IN ('Reserved', 'Released', 'Installed', 'Pending Return') THEN
      RAISE EXCEPTION 'Manual override out of workflow status % is prohibited outside authorized request, approval, and return workflows.', v_existing.status::text;
    END IF;
  END IF;

  v_avail := v_existing.available_quantity;
  v_maint := v_existing.under_maintenance_quantity;
  v_faulty := v_existing.faulty_quantity;

  IF v_existing.tracking_mode = 'quantity' AND v_next_status IS DISTINCT FROM v_existing.status THEN
    v_allocated := v_existing.reserved_quantity + v_existing.released_quantity + v_existing.installed_quantity + v_existing.pending_return_quantity;
    IF v_allocated > 0 THEN
      RAISE EXCEPTION 'Batch % has % allocated unit(s). Use partial quantity adjustment instead of changing the whole batch status.', v_existing.asset_id, v_allocated;
    END IF;
    v_avail := CASE WHEN v_next_status = 'Available' THEN v_existing.quantity ELSE 0 END;
    v_maint := CASE WHEN v_next_status = 'Under Maintenance' THEN v_existing.quantity ELSE 0 END;
    v_faulty := CASE WHEN v_next_status = 'Faulty' THEN v_existing.quantity ELSE 0 END;
  END IF;

  PERFORM tcems_private.enter_inventory_rpc('update_equipment_item_state', false);

  BEGIN
    UPDATE public.equipment_items
    SET status = v_next_status,
        available_quantity = v_avail,
        under_maintenance_quantity = v_maint,
        faulty_quantity = v_faulty,
        condition = v_next_condition,
        current_location = v_next_location,
        notes = trim(v_next_notes),
        updated_by = v_actor_id
    WHERE id = p_item_id
    RETURNING * INTO v_updated;

    IF v_updated.status IS DISTINCT FROM v_existing.status THEN
      v_movement_type := 'STATUS_CHANGED';
    ELSIF v_updated.current_location IS DISTINCT FROM v_existing.current_location THEN
      v_movement_type := 'LOCATION_CHANGED';
    ELSIF v_updated.condition IS DISTINCT FROM v_existing.condition THEN
      v_movement_type := 'CONDITION_UPDATED';
    ELSE
      v_movement_type := 'DETAILS_UPDATED';
    END IF;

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
      v_movement_type,
      0,
      v_updated.quantity,
      v_existing.status,
      v_updated.status,
      v_existing.current_location,
      v_updated.current_location,
      v_existing.condition,
      v_updated.condition,
      v_actor_id,
      v_actor_email,
      v_actor_role,
      COALESCE(NULLIF(trim(p_reason), ''), 'Equipment state updated')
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

CREATE OR REPLACE FUNCTION public.bulk_import_inventory(
  p_file_name text,
  p_items jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_actor_id uuid;
  v_actor_email text;
  v_actor_role text;
  v_elem jsonb;
  v_idx integer := 0;
  v_status public.equipment_status;
  v_created public.equipment_items;
  v_asset_ids text[] := ARRAY[]::text[];
BEGIN
  v_actor_id := tcems_private.assert_stock_controller_context();

  IF jsonb_typeof(p_items) <> 'array' OR jsonb_array_length(p_items) = 0 THEN
    RAISE EXCEPTION 'Bulk import requires a non-empty array of validated equipment records.';
  END IF;

  IF v_actor_id IS NOT NULL THEN
    SELECT email, role::text INTO v_actor_email, v_actor_role
    FROM public.employees WHERE id = v_actor_id;
  END IF;
  v_actor_email := COALESCE(v_actor_email, 'system@tconnect.internal');
  v_actor_role := COALESCE(v_actor_role, 'Stock Controller');

  PERFORM tcems_private.enter_inventory_rpc('bulk_import_inventory', false);

  BEGIN
    FOR v_elem IN SELECT * FROM jsonb_array_elements(p_items)
    LOOP
      v_idx := v_idx + 1;
      BEGIN
        v_status := COALESCE((v_elem->>'status')::public.equipment_status, 'Available');
        IF v_status IN ('Reserved', 'Released', 'Installed', 'Pending Return') THEN
          RAISE EXCEPTION 'Manual bulk import cannot assign workflow status %. Allowed: Available, Under Maintenance, Faulty.', v_status::text;
        END IF;

        INSERT INTO public.equipment_items (
          asset_id,
          equipment_type_id,
          category_id,
          equipment_name,
          manufacturer,
          model,
          tracking_mode,
          kit_serial_number,
          ut_id,
          router_serial_number,
          condition,
          current_location,
          date_received,
          quantity,
          status,
          notes,
          created_by,
          updated_by
        ) VALUES (
          'PENDING',
          (v_elem->>'equipment_type_id')::uuid,
          (v_elem->>'equipment_type_id')::uuid,
          'PENDING',
          'PENDING',
          'PENDING',
          'serialized',
          v_elem->>'kit_serial_number',
          v_elem->>'ut_id',
          v_elem->>'router_serial_number',
          COALESCE((v_elem->>'condition')::public.equipment_condition, 'New'),
          COALESCE(v_elem->>'current_location', ''),
          COALESCE((v_elem->>'date_received')::date, CURRENT_DATE),
          COALESCE((v_elem->>'quantity')::integer, 1),
          v_status,
          COALESCE(v_elem->>'notes', ''),
          v_actor_id,
          v_actor_id
        )
        RETURNING * INTO v_created;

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
          v_created.id,
          v_created.asset_id,
          'BULK_IMPORTED',
          v_created.quantity,
          v_created.quantity,
          NULL,
          v_created.status,
          NULL,
          v_created.current_location,
          NULL,
          v_created.condition,
          v_actor_id,
          v_actor_email,
          v_actor_role,
          format('Bulk import (%s)', COALESCE(NULLIF(trim(p_file_name), ''), 'spreadsheet'))
        );

        v_asset_ids := array_append(v_asset_ids, v_created.asset_id);
      EXCEPTION
        WHEN OTHERS THEN
          RAISE EXCEPTION 'Import aborted at item #% (%): %', v_idx, COALESCE(v_elem->>'kit_serial_number', v_elem->>'ut_id', v_elem->>'router_serial_number', v_elem->>'equipment_type_id', 'row'), SQLERRM;
      END;
    END LOOP;

    INSERT INTO public.audit_logs (
      actor_id, actor_email, actor_role, action, summary, new_values
    ) VALUES (
      v_actor_id,
      v_actor_email,
      v_actor_role,
      'INVENTORY_BULK_IMPORTED',
      format('Bulk imported %s equipment record(s) from %s.', array_length(v_asset_ids, 1), COALESCE(NULLIF(trim(p_file_name), ''), 'upload')),
      jsonb_build_object(
        'file_name', COALESCE(NULLIF(trim(p_file_name), ''), 'upload'),
        'imported_count', array_length(v_asset_ids, 1),
        'asset_ids', to_jsonb(v_asset_ids)
      )
    );

    PERFORM tcems_private.exit_inventory_rpc();
    RETURN jsonb_build_object(
      'imported_count', array_length(v_asset_ids, 1),
      'asset_ids', to_jsonb(v_asset_ids)
    );
  EXCEPTION
    WHEN OTHERS THEN
      PERFORM tcems_private.exit_inventory_rpc();
      RAISE;
  END;
END;
$$;

-- 11. Least-Privilege Requestable Equipment Availability View
--     Computes requestable quantity strictly from available_quantity so partial
--     allocations accurately reduce requestable stock without hiding the batch.
CREATE OR REPLACE VIEW public.requestable_equipment_availability AS
SELECT
  et.id AS equipment_type_id,
  et.sku_code,
  et.name AS equipment_name,
  et.manufacturer,
  et.model,
  et.tracking_mode,
  et.description,
  ec.id AS category_id,
  ec.code AS category_code,
  ec.name AS category_name,
  COALESCE(SUM(ei.available_quantity) FILTER (WHERE ei.available_quantity > 0), 0)::integer AS available_quantity,
  COUNT(ei.id) FILTER (WHERE ei.available_quantity > 0)::integer AS available_records,
  ARRAY_REMOVE(ARRAY_AGG(DISTINCT ei.current_location) FILTER (WHERE ei.available_quantity > 0), NULL) AS available_locations
FROM public.equipment_types et
JOIN public.equipment_categories ec ON ec.id = et.category_id
LEFT JOIN public.equipment_items ei ON ei.equipment_type_id = et.id
WHERE et.is_active = true
  AND ec.is_active = true
  AND tcems_private.is_active_employee()
GROUP BY et.id, et.sku_code, et.name, et.manufacturer, et.model, et.tracking_mode, et.description, ec.id, ec.code, ec.name;

-- 12. Row Level Security Policies
ALTER TABLE public.equipment_categories ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.equipment_types ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.equipment_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.stock_movements ENABLE ROW LEVEL SECURITY;

-- Equipment Categories Policies
DROP POLICY IF EXISTS "Active employees can read equipment categories" ON public.equipment_categories;
CREATE POLICY "Active employees can read equipment categories"
  ON public.equipment_categories
  FOR SELECT
  TO authenticated
  USING (tcems_private.is_active_employee());

DROP POLICY IF EXISTS "Config roles can insert equipment categories" ON public.equipment_categories;
CREATE POLICY "Config roles can insert equipment categories"
  ON public.equipment_categories
  FOR INSERT
  TO authenticated
  WITH CHECK (tcems_private.is_inventory_config_admin());

DROP POLICY IF EXISTS "Config roles can update equipment categories" ON public.equipment_categories;
CREATE POLICY "Config roles can update equipment categories"
  ON public.equipment_categories
  FOR UPDATE
  TO authenticated
  USING (tcems_private.is_inventory_config_admin())
  WITH CHECK (tcems_private.is_inventory_config_admin());

-- Equipment Types Policies
DROP POLICY IF EXISTS "Active employees can read equipment types" ON public.equipment_types;
CREATE POLICY "Active employees can read equipment types"
  ON public.equipment_types
  FOR SELECT
  TO authenticated
  USING (tcems_private.is_active_employee());

DROP POLICY IF EXISTS "Config roles can insert equipment types" ON public.equipment_types;
CREATE POLICY "Config roles can insert equipment types"
  ON public.equipment_types
  FOR INSERT
  TO authenticated
  WITH CHECK (tcems_private.is_inventory_config_admin());

DROP POLICY IF EXISTS "Config roles can update equipment types" ON public.equipment_types;
CREATE POLICY "Config roles can update equipment types"
  ON public.equipment_types
  FOR UPDATE
  TO authenticated
  USING (tcems_private.is_inventory_config_admin())
  WITH CHECK (tcems_private.is_inventory_config_admin());

-- Equipment Items Policies
-- Read: Oversight roles only. Direct client INSERT/UPDATE/DELETE blocked; all writes must go through authorized RPCs.
DROP POLICY IF EXISTS "Inventory oversight can read all equipment items" ON public.equipment_items;
CREATE POLICY "Inventory oversight can read all equipment items"
  ON public.equipment_items
  FOR SELECT
  TO authenticated
  USING (tcems_private.is_inventory_oversight());

DROP POLICY IF EXISTS "Stock Controllers can insert equipment items" ON public.equipment_items;
DROP POLICY IF EXISTS "Stock Controllers can update equipment items" ON public.equipment_items;

DROP POLICY IF EXISTS "Block direct client inserts to equipment items" ON public.equipment_items;
CREATE POLICY "Block direct client inserts to equipment items"
  ON public.equipment_items
  FOR INSERT
  TO authenticated
  WITH CHECK (false);

DROP POLICY IF EXISTS "Block direct client updates to equipment items" ON public.equipment_items;
CREATE POLICY "Block direct client updates to equipment items"
  ON public.equipment_items
  FOR UPDATE
  TO authenticated
  USING (false)
  WITH CHECK (false);

-- Stock Movements Policies (Oversight read-only; writes strictly via atomic RPCs)
DROP POLICY IF EXISTS "Inventory oversight can read stock movements" ON public.stock_movements;
CREATE POLICY "Inventory oversight can read stock movements"
  ON public.stock_movements
  FOR SELECT
  TO authenticated
  USING (tcems_private.is_inventory_oversight());

DROP POLICY IF EXISTS "Block direct client inserts to stock movements" ON public.stock_movements;
CREATE POLICY "Block direct client inserts to stock movements"
  ON public.stock_movements
  FOR INSERT
  TO authenticated
  WITH CHECK (false);

-- 13. Explicit Grants & Function Restrictions
REVOKE ALL ON TABLE tcems_private.inventory_tx_context FROM PUBLIC, anon, authenticated;
GRANT ALL ON TABLE tcems_private.inventory_tx_context TO service_role;

REVOKE ALL ON public.equipment_categories FROM PUBLIC, anon;
REVOKE ALL ON public.equipment_types FROM PUBLIC, anon;
REVOKE ALL ON public.equipment_items FROM PUBLIC, anon, authenticated;
REVOKE ALL ON public.stock_movements FROM PUBLIC, anon, authenticated;
REVOKE ALL ON public.requestable_equipment_availability FROM PUBLIC, anon;

GRANT SELECT, INSERT, UPDATE ON public.equipment_categories TO authenticated;
GRANT SELECT, INSERT, UPDATE ON public.equipment_types TO authenticated;
GRANT SELECT ON public.equipment_items TO authenticated;
GRANT SELECT ON public.stock_movements TO authenticated;
GRANT SELECT ON public.requestable_equipment_availability TO authenticated;

GRANT ALL ON public.equipment_categories, public.equipment_types, public.equipment_items, public.stock_movements, public.requestable_equipment_availability TO service_role;

REVOKE ALL ON FUNCTION tcems_private.is_stock_controller() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION tcems_private.is_inventory_config_admin() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION tcems_private.is_inventory_oversight() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION tcems_private.assert_stock_controller_context() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION tcems_private.assert_inventory_config_context() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION tcems_private.enter_inventory_rpc(text, boolean) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION tcems_private.exit_inventory_rpc() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION tcems_private.block_stock_movement_mutation() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION tcems_private.enforce_inventory_config_write_guard() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION tcems_private.audit_inventory_config_changes() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION tcems_private.enforce_equipment_item_write_guard() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION tcems_private.audit_stock_movement() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION tcems_private.transition_quantity_stock_allocation(uuid, public.equipment_status, public.equipment_status, integer, text, text, uuid) FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION tcems_private.is_stock_controller() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION tcems_private.is_inventory_config_admin() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION tcems_private.is_inventory_oversight() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION tcems_private.transition_quantity_stock_allocation(uuid, public.equipment_status, public.equipment_status, integer, text, text, uuid) TO service_role;

REVOKE ALL ON FUNCTION public.receive_equipment_stock(uuid, public.equipment_condition, text, date, integer, public.equipment_status, text, text, text, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.increase_equipment_stock(uuid, integer, text, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.adjust_quantity_batch_breakdown(uuid, public.equipment_status, public.equipment_status, integer, text, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.update_equipment_item_state(uuid, public.equipment_status, public.equipment_condition, text, text, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.bulk_import_inventory(text, jsonb) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.receive_equipment_stock(uuid, public.equipment_condition, text, date, integer, public.equipment_status, text, text, text, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.increase_equipment_stock(uuid, integer, text, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.adjust_quantity_batch_breakdown(uuid, public.equipment_status, public.equipment_status, integer, text, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.update_equipment_item_state(uuid, public.equipment_status, public.equipment_condition, text, text, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.bulk_import_inventory(text, jsonb) TO authenticated, service_role;
