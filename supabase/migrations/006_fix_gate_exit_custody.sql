-- ============================================================================
-- T-Connect Equipment Management System (TCEMS)
-- Incremental Corrective Migration 006: Fix Gate Exit Live Custody Sync
-- ============================================================================
-- Root Cause Fixed:
--   1. In tcems_private.sync_custody_on_gate_exit(), checking `v_item IS NOT NULL`
--      and `v_req IS NOT NULL` on composite/record variables in PostgreSQL
--      evaluates to FALSE whenever ANY nullable column on the row is NULL
--      (e.g., deployment_location, active_request_id, parent_batch_item_id on
--      warehouse equipment_items prior to gate exit), silently skipping the
--      live custody UPDATE on public.equipment_items.
--   2. Reading tcems_private.inventory_tx_context into an untyped record
--      variable (v_prev_tx) when no outer inventory context is active leaves
--      v_prev_tx unassigned; subsequent field access (v_prev_tx.rpc_name)
--      would raise SQLSTATE 55000 (record "v_prev_tx" is not assigned yet).
--
-- Correction:
--   - Replace record-level IS NOT NULL checks and untyped record context
--     tracking in tcems_private.sync_custody_on_gate_exit() with explicit
--     scalar variables and FOUND checks.
--   - Backfill any serialized Released items missing live custody fields caused
--     between Migration 005 and this fix, inside an authorized inventory
--     transaction context.
--   - Preserves all existing records, inventory balances, RLS policies,
--     migrations 001-005, and prior workflow functionality.
-- ============================================================================

CREATE OR REPLACE FUNCTION tcems_private.sync_custody_on_gate_exit()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_req_id uuid;
  v_req_requester_id uuid;
  v_req_requester_name text;
  v_req_client text;
  v_req_delivery_site text;
  v_gp_id uuid;
  v_item_id uuid;
  v_item_status public.equipment_status;
  v_prev_rpc text;
  v_prev_allow_workflow boolean;
  v_has_prev_tx boolean := false;
BEGIN
  IF TG_OP = 'UPDATE'
     AND OLD.allocation_status = 'Reserved'
     AND NEW.allocation_status = 'Released'
     AND NEW.tracking_mode = 'serialized' THEN
    SELECT id, requester_id, requester_name, client_or_recipient, delivery_site
    INTO v_req_id, v_req_requester_id, v_req_requester_name, v_req_client, v_req_delivery_site
    FROM public.equipment_requests
    WHERE id = NEW.request_id;

    SELECT id INTO v_gp_id
    FROM public.digital_gate_passes
    WHERE request_id = NEW.request_id
      AND approval_revision = NEW.approval_revision
      AND status IN ('Used', 'Active')
    ORDER BY issued_at DESC
    LIMIT 1;

    SELECT id, status
    INTO v_item_id, v_item_status
    FROM public.equipment_items
    WHERE id = NEW.equipment_item_id;

    IF v_item_id IS NOT NULL AND v_item_status = 'Released' AND v_req_id IS NOT NULL THEN
      SELECT rpc_name, allow_workflow_statuses
      INTO v_prev_rpc, v_prev_allow_workflow
      FROM tcems_private.inventory_tx_context
      WHERE pid = pg_backend_pid() AND xid = txid_current();
      v_has_prev_tx := FOUND;

      PERFORM tcems_private.enter_inventory_rpc('gate_exit_custody_sync', true);
      BEGIN
        UPDATE public.equipment_items
        SET deployment_location = v_req_delivery_site,
            current_custodian_type = 'Requester / Field Transit',
            current_custodian_name = format('%s (%s)', v_req_requester_name, v_req_client),
            current_custodian_employee_id = v_req_requester_id,
            active_request_id = v_req_id,
            active_gate_pass_id = COALESCE(v_gp_id, active_gate_pass_id)
        WHERE id = NEW.equipment_item_id;

        IF v_has_prev_tx AND v_prev_rpc IS NOT NULL THEN
          PERFORM tcems_private.enter_inventory_rpc(v_prev_rpc, v_prev_allow_workflow);
        ELSE
          PERFORM tcems_private.exit_inventory_rpc();
        END IF;
      EXCEPTION
        WHEN OTHERS THEN
          IF v_has_prev_tx AND v_prev_rpc IS NOT NULL THEN
            PERFORM tcems_private.enter_inventory_rpc(v_prev_rpc, v_prev_allow_workflow);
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

REVOKE ALL ON FUNCTION tcems_private.sync_custody_on_gate_exit() FROM PUBLIC, anon, authenticated;

-- Idempotent backfill for any serialized Released equipment items whose live
-- custody fields were skipped prior to this corrective migration.
DO $$
DECLARE
  v_alloc_item_id uuid;
  v_req_id uuid;
  v_req_requester_id uuid;
  v_req_requester_name text;
  v_req_client text;
  v_req_delivery_site text;
  v_gp_id uuid;
BEGIN
  PERFORM tcems_private.enter_inventory_rpc('gate_exit_custody_backfill_006', true);
  BEGIN
    FOR v_alloc_item_id, v_req_id, v_req_requester_id, v_req_requester_name, v_req_client, v_req_delivery_site, v_gp_id IN
      SELECT
        a.equipment_item_id,
        r.id,
        r.requester_id,
        r.requester_name,
        r.client_or_recipient,
        r.delivery_site,
        (
          SELECT g.id
          FROM public.digital_gate_passes g
          WHERE g.request_id = a.request_id
            AND g.approval_revision = a.approval_revision
            AND g.status IN ('Used', 'Active')
          ORDER BY g.issued_at DESC
          LIMIT 1
        )
      FROM public.equipment_request_allocations a
      JOIN public.equipment_items ei ON ei.id = a.equipment_item_id
      JOIN public.equipment_requests r ON r.id = a.request_id
      WHERE a.allocation_status = 'Released'
        AND a.tracking_mode = 'serialized'
        AND ei.tracking_mode = 'serialized'
        AND ei.status = 'Released'
        AND (
          ei.active_request_id IS NULL
          OR ei.current_custodian_type = 'Warehouse'
          OR ei.deployment_location IS NULL
        )
    LOOP
      UPDATE public.equipment_items
      SET deployment_location = v_req_delivery_site,
          current_custodian_type = 'Requester / Field Transit',
          current_custodian_name = format('%s (%s)', v_req_requester_name, v_req_client),
          current_custodian_employee_id = v_req_requester_id,
          active_request_id = v_req_id,
          active_gate_pass_id = COALESCE(v_gp_id, active_gate_pass_id)
      WHERE id = v_alloc_item_id;
    END LOOP;

    PERFORM tcems_private.exit_inventory_rpc();
  EXCEPTION
    WHEN OTHERS THEN
      PERFORM tcems_private.exit_inventory_rpc();
      RAISE;
  END;
END $$;
