-- ============================================================================
-- T-Connect Equipment Management System (TCEMS)
-- Incremental Migration 008: Phase 4 Reporting Search & Sort Corrections
-- ============================================================================
-- Preserves all existing Phase 1, Phase 2A, Phase 2B, Phase 3, and Phase 4
-- schema objects, records, inventory balances, RLS policies, privacy protections,
-- and RPC signatures.
--
-- Corrections in this incremental migration:
--   1. outstanding_overdue report: include kit_serial_number, ut_id,
--      router_serial_number, delivery_site, and department_name in text search
--      so serialized asset identifiers (e.g. KIT-..., UT-..., RTR-...) match
--      active open allocations, and support explicit days_overdue DESC and
--      request_ref sorting.
--   2. faulty_maintenance report: include ei.kit_serial_number, ei.ut_id,
--      ei.router_serial_number, and parent.asset_id in text search.
--   3. equipment_movement report: include et.sku_code, ei.kit_serial_number,
--      ei.ut_id, and ei.router_serial_number in text search, and support explicit
--      created_at DESC sorting.
--   4. requests_approvals report: support submitted_at (matching UI sortable
--      column) alongside created_at for both ASC and DESC sorting.
-- ============================================================================

CREATE OR REPLACE FUNCTION public.get_phase4_report_data(
  p_report_key text,
  p_filters jsonb DEFAULT '{}'::jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_emp public.employees;
  v_filters jsonb := COALESCE(p_filters, '{}'::jsonb);

  v_date_from date := NULLIF(trim(COALESCE(v_filters->>'date_from', '')), '')::date;
  v_date_to date := NULLIF(trim(COALESCE(v_filters->>'date_to', '')), '')::date;
  v_dept_id uuid := NULLIF(trim(COALESCE(v_filters->>'department_id', '')), '')::uuid;
  v_cat_id uuid := NULLIF(trim(COALESCE(v_filters->>'category_id', '')), '')::uuid;
  v_status text := NULLIF(trim(COALESCE(v_filters->>'status', '')), '');
  v_tracking_mode text := NULLIF(trim(COALESCE(v_filters->>'tracking_mode', '')), '');
  v_movement_type text := NULLIF(trim(COALESCE(v_filters->>'movement_type', '')), '');
  v_purpose text := NULLIF(trim(COALESCE(v_filters->>'purpose', '')), '');
  v_outcome text := NULLIF(trim(COALESCE(v_filters->>'outcome', '')), '');
  v_role_filter text := NULLIF(trim(COALESCE(v_filters->>'role', '')), '');
  v_action_filter text := NULLIF(trim(COALESCE(v_filters->>'action', '')), '');
  v_event_type text := NULLIF(trim(COALESCE(v_filters->>'event_type', '')), '');
  v_record_ref text := NULLIF(trim(COALESCE(v_filters->>'record_ref', '')), '');
  v_search text := NULLIF(trim(COALESCE(v_filters->>'search', '')), '');
  v_overdue_only boolean := COALESCE((v_filters->>'overdue_only')::boolean, false);
  v_discrepancy_only boolean := COALESCE((v_filters->>'discrepancy_only')::boolean, false);
  v_include_empty boolean := COALESCE((v_filters->>'include_empty')::boolean, false);

  v_sort_by text := lower(COALESCE(NULLIF(trim(v_filters->>'sort_by'), ''), 'default'));
  v_sort_dir text := CASE WHEN lower(COALESCE(v_filters->>'sort_dir', 'desc')) = 'asc' THEN 'asc' ELSE 'desc' END;
  v_page integer := GREATEST(COALESCE((v_filters->>'page')::integer, 1), 1);
  v_page_size integer := LEAST(GREATEST(COALESCE((v_filters->>'page_size')::integer, 25), 1), 5000);
  v_offset integer;

  v_effective_dept_id uuid;
  v_total_count integer := 0;
  v_summary jsonb := '{}'::jsonb;
  v_rows jsonb := '[]'::jsonb;
  v_title text;
BEGIN
  v_emp := tcems_private.assert_authenticated_employee_context();

  IF NOT tcems_private.can_access_phase4_report(v_emp.role, p_report_key) THEN
    RAISE EXCEPTION 'Permission denied: role % is not authorized to access report %.', v_emp.role::text, p_report_key;
  END IF;

  IF v_date_from IS NOT NULL AND v_date_to IS NOT NULL AND v_date_from > v_date_to THEN
    RAISE EXCEPTION 'Invalid date range: start date cannot be after end date.';
  END IF;

  v_offset := (v_page - 1) * v_page_size;
  v_effective_dept_id := CASE WHEN v_emp.role = 'Requester' THEN v_emp.department_id ELSE v_dept_id END;

  -- Report 1: Inventory and Stock Report
  IF p_report_key = 'inventory_stock' THEN
    v_title := 'Inventory and Stock Report';

    WITH base AS (
      SELECT
        ei.id,
        ei.asset_id,
        et.sku_code,
        ei.equipment_name,
        ei.manufacturer,
        ei.model,
        ec.name AS category_name,
        ei.tracking_mode::text AS tracking_mode,
        COALESCE(
          NULLIF(concat_ws(' | ',
            NULLIF(CASE WHEN ei.kit_serial_number IS NOT NULL THEN 'KIT:' || ei.kit_serial_number ELSE '' END, ''),
            NULLIF(CASE WHEN ei.ut_id IS NOT NULL THEN 'UT:' || ei.ut_id ELSE '' END, ''),
            NULLIF(CASE WHEN ei.router_serial_number IS NOT NULL THEN 'RTR:' || ei.router_serial_number ELSE '' END, '')
          ), ''),
          'Quantity Batch'
        ) AS serial_identifiers,
        ei.condition::text AS condition,
        ei.status::text AS status,
        ei.current_location,
        COALESCE(ei.deployment_location, '') AS deployment_location,
        COALESCE(ei.current_custodian_name, ei.current_custodian_type, 'Warehouse') AS current_custodian_name,
        ei.date_received,
        ei.quantity,
        ei.available_quantity,
        ei.reserved_quantity,
        ei.released_quantity,
        ei.installed_quantity,
        ei.pending_return_quantity,
        ei.under_maintenance_quantity,
        ei.faulty_quantity,
        ei.updated_at
      FROM public.equipment_items ei
      JOIN public.equipment_types et ON et.id = ei.equipment_type_id
      JOIN public.equipment_categories ec ON ec.id = ei.category_id
      WHERE (v_include_empty OR ei.quantity > 0)
        AND (v_cat_id IS NULL OR ei.category_id = v_cat_id)
        AND (v_status IS NULL OR v_status = 'ALL' OR ei.status::text = v_status)
        AND (v_tracking_mode IS NULL OR v_tracking_mode = 'ALL' OR ei.tracking_mode::text = v_tracking_mode)
        AND (v_date_from IS NULL OR ei.date_received >= v_date_from)
        AND (v_date_to IS NULL OR ei.date_received <= v_date_to)
        AND (
          v_search IS NULL OR
          ei.asset_id ILIKE '%' || v_search || '%' OR
          ei.equipment_name ILIKE '%' || v_search || '%' OR
          et.sku_code ILIKE '%' || v_search || '%' OR
          ec.name ILIKE '%' || v_search || '%' OR
          ei.current_location ILIKE '%' || v_search || '%' OR
          COALESCE(ei.kit_serial_number, '') ILIKE '%' || v_search || '%' OR
          COALESCE(ei.ut_id, '') ILIKE '%' || v_search || '%' OR
          COALESCE(ei.router_serial_number, '') ILIKE '%' || v_search || '%'
        )
    )
    SELECT
      COUNT(*),
      jsonb_build_object(
        'total_records', COUNT(*),
        'total_units', COALESCE(SUM(quantity), 0),
        'available_units', COALESCE(SUM(available_quantity), 0),
        'reserved_units', COALESCE(SUM(reserved_quantity), 0),
        'released_units', COALESCE(SUM(released_quantity), 0),
        'installed_units', COALESCE(SUM(installed_quantity), 0),
        'pending_return_units', COALESCE(SUM(pending_return_quantity), 0),
        'maintenance_units', COALESCE(SUM(under_maintenance_quantity), 0),
        'faulty_units', COALESCE(SUM(faulty_quantity), 0)
      ),
      COALESCE((
        SELECT jsonb_agg(to_jsonb(p))
        FROM (
          SELECT * FROM base
          ORDER BY
            CASE WHEN v_sort_by = 'asset_id' AND v_sort_dir = 'asc' THEN asset_id END ASC,
            CASE WHEN v_sort_by = 'asset_id' AND v_sort_dir = 'desc' THEN asset_id END DESC,
            CASE WHEN v_sort_by = 'equipment_name' AND v_sort_dir = 'asc' THEN equipment_name END ASC,
            CASE WHEN v_sort_by = 'equipment_name' AND v_sort_dir = 'desc' THEN equipment_name END DESC,
            CASE WHEN v_sort_by = 'quantity' AND v_sort_dir = 'asc' THEN quantity END ASC,
            CASE WHEN v_sort_by = 'quantity' AND v_sort_dir = 'desc' THEN quantity END DESC,
            CASE WHEN v_sort_by = 'date_received' AND v_sort_dir = 'asc' THEN date_received END ASC,
            CASE WHEN v_sort_by = 'date_received' AND v_sort_dir = 'desc' THEN date_received END DESC,
            asset_id ASC
          LIMIT v_page_size OFFSET v_offset
        ) p
      ), '[]'::jsonb)
    INTO v_total_count, v_summary, v_rows
    FROM base;

  -- Report 2: Equipment Movement Report
  ELSIF p_report_key = 'equipment_movement' THEN
    v_title := 'Equipment Movement Report';

    WITH base AS (
      SELECT
        sm.id,
        sm.created_at,
        sm.asset_id,
        ei.equipment_name,
        ec.name AS category_name,
        ei.tracking_mode::text AS tracking_mode,
        sm.movement_type::text AS movement_type,
        sm.quantity_delta,
        sm.quantity_after,
        COALESCE(sm.previous_status::text, '—') AS previous_status,
        sm.new_status::text AS new_status,
        COALESCE(sm.previous_location, '—') AS previous_location,
        sm.new_location,
        COALESCE(sm.previous_condition::text, '—') AS previous_condition,
        sm.new_condition::text AS new_condition,
        sm.performed_by_email,
        sm.performed_by_role,
        sm.reason
      FROM public.stock_movements sm
      JOIN public.equipment_items ei ON ei.id = sm.equipment_item_id
      JOIN public.equipment_types et ON et.id = ei.equipment_type_id
      JOIN public.equipment_categories ec ON ec.id = ei.category_id
      WHERE (v_cat_id IS NULL OR ei.category_id = v_cat_id)
        AND (v_movement_type IS NULL OR v_movement_type = 'ALL' OR sm.movement_type::text = v_movement_type)
        AND (v_date_from IS NULL OR sm.created_at::date >= v_date_from)
        AND (v_date_to IS NULL OR sm.created_at::date <= v_date_to)
        AND (
          v_search IS NULL OR
          sm.asset_id ILIKE '%' || v_search || '%' OR
          ei.equipment_name ILIKE '%' || v_search || '%' OR
          et.sku_code ILIKE '%' || v_search || '%' OR
          COALESCE(ei.kit_serial_number, '') ILIKE '%' || v_search || '%' OR
          COALESCE(ei.ut_id, '') ILIKE '%' || v_search || '%' OR
          COALESCE(ei.router_serial_number, '') ILIKE '%' || v_search || '%' OR
          sm.movement_type::text ILIKE '%' || v_search || '%' OR
          sm.performed_by_email ILIKE '%' || v_search || '%' OR
          sm.reason ILIKE '%' || v_search || '%' OR
          sm.new_location ILIKE '%' || v_search || '%'
        )
    )
    SELECT
      COUNT(*),
      jsonb_build_object(
        'total_movements', COUNT(*),
        'distinct_assets_moved', COUNT(DISTINCT asset_id),
        'stock_in_units', COALESCE(SUM(GREATEST(quantity_delta, 0)) FILTER (WHERE movement_type IN ('STOCK_RECEIVED', 'STOCK_INCREASED', 'BULK_IMPORTED')), 0),
        'release_movements', COUNT(*) FILTER (WHERE movement_type IN ('REQUEST_RELEASED', 'EQUIPMENT_INSTALLED')),
        'return_movements', COUNT(*) FILTER (WHERE movement_type IN ('RETURN_TO_AVAILABLE', 'RETURN_TO_MAINTENANCE', 'RETURN_TO_FAULTY', 'RETURN_DISCREPANCY_RESOLVED'))
      ),
      COALESCE((
        SELECT jsonb_agg(to_jsonb(p))
        FROM (
          SELECT * FROM base
          ORDER BY
            CASE WHEN v_sort_by = 'asset_id' AND v_sort_dir = 'asc' THEN asset_id END ASC,
            CASE WHEN v_sort_by = 'asset_id' AND v_sort_dir = 'desc' THEN asset_id END DESC,
            CASE WHEN v_sort_by = 'movement_type' AND v_sort_dir = 'asc' THEN movement_type END ASC,
            CASE WHEN v_sort_by = 'movement_type' AND v_sort_dir = 'desc' THEN movement_type END DESC,
            CASE WHEN v_sort_by = 'created_at' AND v_sort_dir = 'asc' THEN created_at END ASC,
            CASE WHEN v_sort_by = 'created_at' AND v_sort_dir = 'desc' THEN created_at END DESC,
            created_at DESC
          LIMIT v_page_size OFFSET v_offset
        ) p
      ), '[]'::jsonb)
    INTO v_total_count, v_summary, v_rows
    FROM base;

  -- Report 3: Departmental Equipment Usage Report
  ELSIF p_report_key = 'departmental_usage' THEN
    v_title := 'Departmental Equipment Usage Report';

    WITH base AS (
      SELECT
        d.id,
        d.code AS department_code,
        d.name AS department_name,
        d.cost_center,
        d.is_active,
        COALESCE(req_agg.total_requests, 0)::integer AS total_requests,
        COALESCE(req_agg.approved_requests, 0)::integer AS approved_requests,
        COALESCE(req_agg.released_requests, 0)::integer AS released_requests,
        COALESCE(req_agg.rejected_or_cancelled_requests, 0)::integer AS rejected_or_cancelled_requests,
        COALESCE(alloc_agg.active_allocations_count, 0)::integer AS active_allocations_count,
        COALESCE(alloc_agg.released_outstanding_units, 0)::integer AS released_outstanding_units,
        COALESCE(alloc_agg.installed_active_units, 0)::integer AS installed_active_units,
        COALESCE(alloc_agg.pending_return_units, 0)::integer AS pending_return_units,
        COALESCE(alloc_agg.returned_units, 0)::integer AS returned_units,
        COALESCE(alloc_agg.overdue_allocations_count, 0)::integer AS overdue_allocations_count,
        COALESCE(ret_agg.completed_returns_count, 0)::integer AS completed_returns_count
      FROM public.departments d
      LEFT JOIN LATERAL (
        SELECT
          COUNT(*) AS total_requests,
          COUNT(*) FILTER (WHERE r.status IN ('Awaiting Security Verification', 'Released')) AS approved_requests,
          COUNT(*) FILTER (WHERE r.status = 'Released') AS released_requests,
          COUNT(*) FILTER (WHERE r.status IN ('Rejected', 'Cancelled')) AS rejected_or_cancelled_requests
        FROM public.equipment_requests r
        WHERE r.department_id = d.id
          AND r.status <> 'Draft'
          AND (v_date_from IS NULL OR COALESCE(r.submitted_at, r.created_at)::date >= v_date_from)
          AND (v_date_to IS NULL OR COALESCE(r.submitted_at, r.created_at)::date <= v_date_to)
      ) req_agg ON true
      LEFT JOIN LATERAL (
        SELECT
          COUNT(*) FILTER (WHERE era.allocation_status = 'Released' AND (era.released_outstanding_qty + era.installed_active_qty + era.pending_return_released_qty + era.pending_return_installed_qty + era.discrepancy_pending_qty) > 0) AS active_allocations_count,
          COALESCE(SUM(era.released_outstanding_qty) FILTER (WHERE era.allocation_status = 'Released'), 0) AS released_outstanding_units,
          COALESCE(SUM(era.installed_active_qty) FILTER (WHERE era.allocation_status = 'Released'), 0) AS installed_active_units,
          COALESCE(SUM(era.pending_return_released_qty + era.pending_return_installed_qty) FILTER (WHERE era.allocation_status = 'Released'), 0) AS pending_return_units,
          COALESCE(SUM(era.returned_total_qty), 0) AS returned_units,
          COUNT(*) FILTER (
            WHERE era.allocation_status = 'Released'
              AND (era.released_outstanding_qty + era.installed_active_qty + era.pending_return_released_qty + era.pending_return_installed_qty + era.discrepancy_pending_qty) > 0
              AND r2.expected_return_date IS NOT NULL
              AND r2.expected_return_date < CURRENT_DATE
          ) AS overdue_allocations_count
        FROM public.equipment_request_allocations era
        JOIN public.equipment_requests r2 ON r2.id = era.request_id AND era.approval_revision = r2.approval_revision
        WHERE r2.department_id = d.id
          AND (v_date_from IS NULL OR COALESCE(r2.released_at, r2.created_at)::date >= v_date_from)
          AND (v_date_to IS NULL OR COALESCE(r2.released_at, r2.created_at)::date <= v_date_to)
      ) alloc_agg ON true
      LEFT JOIN LATERAL (
        SELECT COUNT(*) FILTER (WHERE er.status IN ('Completed', 'Completed with Discrepancy')) AS completed_returns_count
        FROM public.equipment_returns er
        WHERE er.department_id = d.id
          AND (v_date_from IS NULL OR er.initiated_at::date >= v_date_from)
          AND (v_date_to IS NULL OR er.initiated_at::date <= v_date_to)
      ) ret_agg ON true
      WHERE (v_effective_dept_id IS NULL OR d.id = v_effective_dept_id)
        AND (
          v_search IS NULL OR
          d.code ILIKE '%' || v_search || '%' OR
          d.name ILIKE '%' || v_search || '%' OR
          d.cost_center ILIKE '%' || v_search || '%'
        )
    )
    SELECT
      COUNT(*),
      jsonb_build_object(
        'total_departments', COUNT(*),
        'total_requests', COALESCE(SUM(total_requests), 0),
        'total_released_outstanding_units', COALESCE(SUM(released_outstanding_units), 0),
        'total_installed_units', COALESCE(SUM(installed_active_units), 0),
        'total_returned_units', COALESCE(SUM(returned_units), 0),
        'total_overdue_allocations', COALESCE(SUM(overdue_allocations_count), 0)
      ),
      COALESCE((
        SELECT jsonb_agg(to_jsonb(p))
        FROM (
          SELECT * FROM base
          ORDER BY
            CASE WHEN v_sort_by = 'department_name' AND v_sort_dir = 'asc' THEN department_name END ASC,
            CASE WHEN v_sort_by = 'department_name' AND v_sort_dir = 'desc' THEN department_name END DESC,
            CASE WHEN v_sort_by = 'total_requests' AND v_sort_dir = 'asc' THEN total_requests END ASC,
            CASE WHEN v_sort_by = 'total_requests' AND v_sort_dir = 'desc' THEN total_requests END DESC,
            total_requests DESC, department_code ASC
          LIMIT v_page_size OFFSET v_offset
        ) p
      ), '[]'::jsonb)
    INTO v_total_count, v_summary, v_rows
    FROM base;

  -- Report 4: Equipment Requests and Approvals Report
  ELSIF p_report_key = 'requests_approvals' THEN
    v_title := 'Equipment Requests and Approvals Report';

    WITH base AS (
      SELECT
        r.id,
        r.request_ref,
        r.status::text AS status,
        r.approval_revision,
        r.requester_id,
        r.requester_name,
        r.requester_employee_code,
        r.department_id,
        r.department_code,
        r.department_name,
        r.client_or_recipient,
        r.delivery_site,
        r.purpose::text AS purpose,
        r.commercial_status::text AS commercial_status,
        COALESCE(line_sum.requested_units, 0)::integer AS requested_units,
        COALESCE(line_sum.allocated_units, 0)::integer AS allocated_units,
        r.submitted_at,
        r.stock_verified_at,
        r.finance_approved_at,
        r.md_approved_at,
        r.released_at,
        CASE
          WHEN r.submitted_at IS NOT NULL AND r.released_at IS NOT NULL AND r.released_at >= r.submitted_at
            THEN ROUND((EXTRACT(EPOCH FROM (r.released_at - r.submitted_at)) / 3600.0)::numeric, 2)
          ELSE NULL
        END AS turnaround_hours,
        r.expected_return_date,
        r.created_at
      FROM public.equipment_requests r
      LEFT JOIN LATERAL (
        SELECT
          SUM(l.requested_quantity) AS requested_units,
          SUM(l.allocated_quantity) AS allocated_units
        FROM public.equipment_request_lines l
        WHERE l.request_id = r.id AND l.approval_revision = r.approval_revision
      ) line_sum ON true
      WHERE (tcems_private.is_request_workflow_reader() OR r.requester_id = v_emp.id)
        AND (v_effective_dept_id IS NULL OR r.department_id = v_effective_dept_id)
        AND (v_status IS NULL OR v_status = 'ALL' OR r.status::text = v_status)
        AND (v_purpose IS NULL OR v_purpose = 'ALL' OR r.purpose::text = v_purpose)
        AND (v_date_from IS NULL OR COALESCE(r.submitted_at, r.created_at)::date >= v_date_from)
        AND (v_date_to IS NULL OR COALESCE(r.submitted_at, r.created_at)::date <= v_date_to)
        AND (
          v_search IS NULL OR
          r.request_ref ILIKE '%' || v_search || '%' OR
          r.requester_name ILIKE '%' || v_search || '%' OR
          r.requester_employee_code ILIKE '%' || v_search || '%' OR
          r.client_or_recipient ILIKE '%' || v_search || '%' OR
          r.delivery_site ILIKE '%' || v_search || '%' OR
          r.department_name ILIKE '%' || v_search || '%'
        )
    )
    SELECT
      COUNT(*),
      jsonb_build_object(
        'total_requests', COUNT(*),
        'pending_approval_count', COUNT(*) FILTER (WHERE status IN ('Pending Stock Verification', 'Pending Finance Approval', 'Pending MD Approval', 'Awaiting Security Verification')),
        'approved_or_released_count', COUNT(*) FILTER (WHERE status IN ('Awaiting Security Verification', 'Released')),
        'rejected_or_cancelled_count', COUNT(*) FILTER (WHERE status IN ('Rejected', 'Cancelled')),
        'total_requested_units', COALESCE(SUM(requested_units), 0),
        'total_allocated_units', COALESCE(SUM(allocated_units), 0),
        'avg_turnaround_hours', ROUND(AVG(turnaround_hours)::numeric, 2)
      ),
      COALESCE((
        SELECT jsonb_agg(to_jsonb(p))
        FROM (
          SELECT * FROM base
          ORDER BY
            CASE WHEN v_sort_by = 'request_ref' AND v_sort_dir = 'asc' THEN request_ref END ASC,
            CASE WHEN v_sort_by = 'request_ref' AND v_sort_dir = 'desc' THEN request_ref END DESC,
            CASE WHEN v_sort_by = 'status' AND v_sort_dir = 'asc' THEN status END ASC,
            CASE WHEN v_sort_by = 'status' AND v_sort_dir = 'desc' THEN status END DESC,
            CASE WHEN v_sort_by IN ('created_at', 'submitted_at') AND v_sort_dir = 'asc' THEN COALESCE(submitted_at, created_at) END ASC,
            CASE WHEN v_sort_by IN ('created_at', 'submitted_at') AND v_sort_dir = 'desc' THEN COALESCE(submitted_at, created_at) END DESC,
            COALESCE(submitted_at, created_at) DESC
          LIMIT v_page_size OFFSET v_offset
        ) p
      ), '[]'::jsonb)
    INTO v_total_count, v_summary, v_rows
    FROM base;

  -- Report 5: Digital Gate Pass and Security Release Report (NEVER queries security_collector_id_records)
  ELSIF p_report_key = 'gate_pass_security' THEN
    v_title := 'Digital Gate Pass and Security Release Report';

    WITH base AS (
      SELECT
        gp.id,
        gp.gate_pass_number,
        gp.status::text AS status,
        gp.request_id,
        gp.request_ref,
        gp.approval_revision,
        gp.requester_name,
        gp.requester_employee_code,
        gp.department_code,
        gp.department_name,
        gp.client_or_recipient,
        gp.delivery_site,
        gp.purpose::text AS purpose,
        COALESCE((
          SELECT SUM(era.allocated_quantity)
          FROM public.equipment_request_allocations era
          WHERE era.request_id = gp.request_id
            AND era.approval_revision = gp.approval_revision
        ), 0)::integer AS authorized_units,
        COALESCE(v.verified_total_units, 0)::integer AS verified_total_units,
        COALESCE(v.collector_name, '—') AS collector_name,
        CASE
          WHEN v.collector_id_number IS NULL THEN '—'
          ELSE tcems_private.mask_collector_id(v.collector_id_number)
        END AS collector_id_masked,
        COALESCE(v.vehicle_registration, '—') AS vehicle_registration,
        COALESCE(v.security_officer_name, '—') AS security_officer_name,
        gp.issued_at,
        gp.used_at,
        gp.voided_at
      FROM public.digital_gate_passes gp
      JOIN public.equipment_requests r ON r.id = gp.request_id
      LEFT JOIN public.gate_pass_verifications v ON v.gate_pass_id = gp.id
      WHERE (v_effective_dept_id IS NULL OR r.department_id = v_effective_dept_id)
        AND (v_status IS NULL OR v_status = 'ALL' OR gp.status::text = v_status)
        AND (v_date_from IS NULL OR gp.issued_at::date >= v_date_from)
        AND (v_date_to IS NULL OR gp.issued_at::date <= v_date_to)
        AND (
          v_search IS NULL OR
          gp.gate_pass_number ILIKE '%' || v_search || '%' OR
          gp.request_ref ILIKE '%' || v_search || '%' OR
          gp.requester_name ILIKE '%' || v_search || '%' OR
          gp.client_or_recipient ILIKE '%' || v_search || '%' OR
          COALESCE(v.collector_name, '') ILIKE '%' || v_search || '%' OR
          COALESCE(v.vehicle_registration, '') ILIKE '%' || v_search || '%'
        )
    )
    SELECT
      COUNT(*),
      jsonb_build_object(
        'total_gate_passes', COUNT(*),
        'active_count', COUNT(*) FILTER (WHERE status = 'Active'),
        'used_count', COUNT(*) FILTER (WHERE status = 'Used'),
        'voided_count', COUNT(*) FILTER (WHERE status = 'Voided'),
        'total_verified_units', COALESCE(SUM(verified_total_units), 0)
      ),
      COALESCE((
        SELECT jsonb_agg(to_jsonb(p))
        FROM (
          SELECT * FROM base
          ORDER BY
            CASE WHEN v_sort_by = 'gate_pass_number' AND v_sort_dir = 'asc' THEN gate_pass_number END ASC,
            CASE WHEN v_sort_by = 'gate_pass_number' AND v_sort_dir = 'desc' THEN gate_pass_number END DESC,
            CASE WHEN v_sort_by = 'issued_at' AND v_sort_dir = 'asc' THEN issued_at END ASC,
            issued_at DESC
          LIMIT v_page_size OFFSET v_offset
        ) p
      ), '[]'::jsonb)
    INTO v_total_count, v_summary, v_rows
    FROM base;

  -- Report 6: Equipment Returns and Discrepancies Report (NEVER queries return_security_id_records)
  ELSIF p_report_key = 'returns_discrepancies' THEN
    v_title := 'Equipment Returns and Discrepancies Report';

    WITH base AS (
      SELECT
        er.id,
        er.return_ref,
        er.status::text AS status,
        er.request_id,
        er.request_ref,
        er.gate_pass_number,
        er.department_id,
        er.department_code,
        er.department_name,
        er.client_or_recipient,
        er.initiated_by_name,
        er.returner_name,
        CASE
          WHEN rsv.returner_id_number IS NULL THEN '—'
          ELSE tcems_private.mask_collector_id(rsv.returner_id_number)
        END AS returner_id_masked,
        COALESCE(item_agg.initiated_units, 0)::integer AS initiated_units,
        COALESCE(item_agg.security_received_units, 0)::integer AS security_received_units,
        COALESCE(item_agg.stock_confirmed_units, 0)::integer AS stock_confirmed_units,
        COALESCE(item_agg.available_units, 0)::integer AS available_units,
        COALESCE(item_agg.maintenance_units, 0)::integer AS maintenance_units,
        COALESCE(item_agg.faulty_units, 0)::integer AS faulty_units,
        COALESCE(disc_agg.total_disc_units, 0)::integer AS discrepancy_units,
        COALESCE(disc_agg.open_disc_units, 0)::integer AS open_discrepancy_units,
        er.has_discrepancy,
        COALESCE(disc_agg.open_disc_count, 0)::integer AS open_discrepancies_count,
        er.initiated_at,
        er.security_verified_at,
        er.completed_at
      FROM public.equipment_returns er
      LEFT JOIN public.return_security_verifications rsv ON rsv.return_id = er.id
      LEFT JOIN LATERAL (
        SELECT
          SUM(eri.initiated_quantity) AS initiated_units,
          SUM(COALESCE(eri.security_received_quantity, 0)) AS security_received_units,
          SUM(COALESCE(eri.stock_confirmed_quantity, 0)) AS stock_confirmed_units,
          SUM(eri.classified_available_qty) AS available_units,
          SUM(eri.classified_maintenance_qty) AS maintenance_units,
          SUM(eri.classified_faulty_qty) AS faulty_units
        FROM public.equipment_return_items eri
        WHERE eri.return_id = er.id
      ) item_agg ON true
      LEFT JOIN LATERAL (
        SELECT
          SUM(rd.discrepancy_quantity) AS total_disc_units,
          SUM(rd.discrepancy_quantity) FILTER (WHERE rd.status = 'Open') AS open_disc_units,
          COUNT(*) FILTER (WHERE rd.status = 'Open') AS open_disc_count
        FROM public.return_discrepancies rd
        WHERE rd.return_id = er.id
      ) disc_agg ON true
      WHERE (v_emp.role <> 'Requester' OR er.original_requester_id = v_emp.id OR er.initiated_by = v_emp.id)
        AND (v_effective_dept_id IS NULL OR er.department_id = v_effective_dept_id)
        AND (v_status IS NULL OR v_status = 'ALL' OR er.status::text = v_status)
        AND (NOT v_discrepancy_only OR er.has_discrepancy = true)
        AND (v_date_from IS NULL OR er.initiated_at::date >= v_date_from)
        AND (v_date_to IS NULL OR er.initiated_at::date <= v_date_to)
        AND (
          v_search IS NULL OR
          er.return_ref ILIKE '%' || v_search || '%' OR
          er.request_ref ILIKE '%' || v_search || '%' OR
          er.gate_pass_number ILIKE '%' || v_search || '%' OR
          er.returner_name ILIKE '%' || v_search || '%' OR
          er.client_or_recipient ILIKE '%' || v_search || '%' OR
          er.initiated_by_name ILIKE '%' || v_search || '%'
        )
    )
    SELECT
      COUNT(*),
      jsonb_build_object(
        'total_returns', COUNT(*),
        'completed_clean_count', COUNT(*) FILTER (WHERE status = 'Completed'),
        'completed_with_discrepancy_count', COUNT(*) FILTER (WHERE status = 'Completed with Discrepancy'),
        'pending_count', COUNT(*) FILTER (WHERE status IN ('Awaiting Security Entry', 'Awaiting Stock Confirmation')),
        'cancelled_count', COUNT(*) FILTER (WHERE status = 'Cancelled'),
        'total_returned_units', COALESCE(SUM(stock_confirmed_units), 0),
        'open_discrepancy_units', COALESCE(SUM(open_discrepancy_units), 0)
      ),
      COALESCE((
        SELECT jsonb_agg(to_jsonb(p))
        FROM (
          SELECT * FROM base
          ORDER BY
            CASE WHEN v_sort_by = 'return_ref' AND v_sort_dir = 'asc' THEN return_ref END ASC,
            CASE WHEN v_sort_by = 'return_ref' AND v_sort_dir = 'desc' THEN return_ref END DESC,
            CASE WHEN v_sort_by = 'initiated_at' AND v_sort_dir = 'asc' THEN initiated_at END ASC,
            initiated_at DESC
          LIMIT v_page_size OFFSET v_offset
        ) p
      ), '[]'::jsonb)
    INTO v_total_count, v_summary, v_rows
    FROM base;

  -- Report 7: Installation and Activation Report
  ELSIF p_report_key = 'installation_activation' THEN
    v_title := 'Installation and Activation Report';

    WITH base AS (
      SELECT
        i.id,
        i.installation_ref,
        i.outcome::text AS outcome,
        i.request_id,
        i.request_ref,
        i.gate_pass_number,
        r.department_id,
        r.department_code,
        r.department_name,
        i.client_or_recipient,
        i.actual_installation_location,
        i.installer_name,
        i.installer_employee_code,
        COALESCE(item_agg.installed_line_count, 0)::integer AS installed_line_count,
        COALESCE(item_agg.installed_units, 0)::integer AS installed_units,
        i.installation_date,
        i.activation_date,
        CASE
          WHEN i.activation_date IS NOT NULL AND i.activation_date >= i.installation_date
            THEN (i.activation_date - i.installation_date)
          ELSE NULL
        END AS activation_days,
        COALESCE(i.activation_confirmed_by_name, '—') AS activation_confirmed_by_name,
        i.technical_remarks
      FROM public.equipment_installations i
      JOIN public.equipment_requests r ON r.id = i.request_id
      LEFT JOIN LATERAL (
        SELECT
          COUNT(*) AS installed_line_count,
          SUM(ii.installed_quantity) AS installed_units
        FROM public.equipment_installation_items ii
        WHERE ii.installation_id = i.id
      ) item_agg ON true
      WHERE (v_effective_dept_id IS NULL OR r.department_id = v_effective_dept_id)
        AND (v_outcome IS NULL OR v_outcome = 'ALL' OR i.outcome::text = v_outcome)
        AND (v_date_from IS NULL OR i.installation_date >= v_date_from)
        AND (v_date_to IS NULL OR i.installation_date <= v_date_to)
        AND (
          v_search IS NULL OR
          i.installation_ref ILIKE '%' || v_search || '%' OR
          i.request_ref ILIKE '%' || v_search || '%' OR
          i.gate_pass_number ILIKE '%' || v_search || '%' OR
          i.client_or_recipient ILIKE '%' || v_search || '%' OR
          i.actual_installation_location ILIKE '%' || v_search || '%' OR
          i.installer_name ILIKE '%' || v_search || '%'
        )
    )
    SELECT
      COUNT(*),
      jsonb_build_object(
        'total_installations', COUNT(*),
        'completed_activated_count', COUNT(*) FILTER (WHERE outcome = 'Completed & Activated'),
        'pending_activation_count', COUNT(*) FILTER (WHERE outcome = 'Installed - Pending Activation'),
        'partially_commissioned_count', COUNT(*) FILTER (WHERE outcome = 'Partially Commissioned'),
        'total_installed_units', COALESCE(SUM(installed_units), 0),
        'activation_rate_pct', CASE
          WHEN COUNT(*) = 0 THEN 0
          ELSE ROUND((COUNT(*) FILTER (WHERE outcome = 'Completed & Activated')::numeric * 100.0) / COUNT(*), 1)
        END
      ),
      COALESCE((
        SELECT jsonb_agg(to_jsonb(p))
        FROM (
          SELECT * FROM base
          ORDER BY
            CASE WHEN v_sort_by = 'installation_ref' AND v_sort_dir = 'asc' THEN installation_ref END ASC,
            CASE WHEN v_sort_by = 'installation_ref' AND v_sort_dir = 'desc' THEN installation_ref END DESC,
            CASE WHEN v_sort_by = 'installation_date' AND v_sort_dir = 'asc' THEN installation_date END ASC,
            installation_date DESC, installation_ref DESC
          LIMIT v_page_size OFFSET v_offset
        ) p
      ), '[]'::jsonb)
    INTO v_total_count, v_summary, v_rows
    FROM base;

  -- Report 8: Outstanding and Overdue Equipment Report
  ELSIF p_report_key = 'outstanding_overdue' THEN
    v_title := 'Outstanding and Overdue Equipment Report';

    WITH base AS (
      SELECT
        era.id AS allocation_id,
        r.request_ref,
        COALESCE(gp.gate_pass_number, '—') AS gate_pass_number,
        era.equipment_item_id,
        era.asset_id,
        era.equipment_name,
        era.tracking_mode::text AS tracking_mode,
        COALESCE(
          NULLIF(concat_ws(' | ',
            NULLIF(CASE WHEN era.kit_serial_number IS NOT NULL THEN 'KIT:' || era.kit_serial_number ELSE '' END, ''),
            NULLIF(CASE WHEN era.ut_id IS NOT NULL THEN 'UT:' || era.ut_id ELSE '' END, ''),
            NULLIF(CASE WHEN era.router_serial_number IS NOT NULL THEN 'RTR:' || era.router_serial_number ELSE '' END, '')
          ), ''),
          'Quantity Batch'
        ) AS serial_identifiers,
        r.requester_name,
        r.department_code,
        r.department_name,
        r.client_or_recipient,
        r.delivery_site,
        r.purpose::text AS purpose,
        era.allocated_quantity,
        era.released_outstanding_qty,
        era.installed_active_qty,
        (era.pending_return_released_qty + era.pending_return_installed_qty) AS pending_return_qty,
        era.discrepancy_pending_qty,
        (era.released_outstanding_qty + era.installed_active_qty + era.pending_return_released_qty + era.pending_return_installed_qty + era.discrepancy_pending_qty) AS total_outstanding_qty,
        COALESCE(era.released_at, r.released_at) AS released_at,
        r.expected_return_date,
        CASE
          WHEN r.expected_return_date IS NOT NULL AND r.expected_return_date < CURRENT_DATE
            THEN (CURRENT_DATE - r.expected_return_date)
          ELSE 0
        END AS days_overdue,
        CASE
          WHEN r.expected_return_date IS NULL THEN 'Permanent / Site Allocation'
          WHEN r.expected_return_date < CURRENT_DATE THEN 'Overdue'
          WHEN r.expected_return_date <= CURRENT_DATE + 7 THEN 'Due Soon'
          ELSE 'Within Window'
        END AS overdue_status
      FROM public.equipment_request_allocations era
      JOIN public.equipment_requests r ON r.id = era.request_id
      LEFT JOIN public.digital_gate_passes gp
        ON gp.request_id = r.id
       AND gp.approval_revision = era.approval_revision
       AND gp.status = 'Used'
      WHERE era.allocation_status = 'Released'
        AND era.approval_revision = r.approval_revision
        AND (era.released_outstanding_qty + era.installed_active_qty + era.pending_return_released_qty + era.pending_return_installed_qty + era.discrepancy_pending_qty) > 0
        AND (v_emp.role <> 'Requester' OR r.requester_id = v_emp.id)
        AND (v_effective_dept_id IS NULL OR r.department_id = v_effective_dept_id)
        AND (v_purpose IS NULL OR v_purpose = 'ALL' OR r.purpose::text = v_purpose)
        AND (NOT v_overdue_only OR (r.expected_return_date IS NOT NULL AND r.expected_return_date < CURRENT_DATE))
        AND (v_date_from IS NULL OR COALESCE(era.released_at, r.released_at)::date >= v_date_from)
        AND (v_date_to IS NULL OR COALESCE(era.released_at, r.released_at)::date <= v_date_to)
        AND (
          v_search IS NULL OR
          r.request_ref ILIKE '%' || v_search || '%' OR
          era.asset_id ILIKE '%' || v_search || '%' OR
          era.equipment_name ILIKE '%' || v_search || '%' OR
          COALESCE(era.kit_serial_number, '') ILIKE '%' || v_search || '%' OR
          COALESCE(era.ut_id, '') ILIKE '%' || v_search || '%' OR
          COALESCE(era.router_serial_number, '') ILIKE '%' || v_search || '%' OR
          r.requester_name ILIKE '%' || v_search || '%' OR
          r.client_or_recipient ILIKE '%' || v_search || '%' OR
          r.delivery_site ILIKE '%' || v_search || '%' OR
          r.department_name ILIKE '%' || v_search || '%' OR
          COALESCE(gp.gate_pass_number, '') ILIKE '%' || v_search || '%'
        )
    )
    SELECT
      COUNT(*),
      jsonb_build_object(
        'total_open_allocations', COUNT(*),
        'total_outstanding_units', COALESCE(SUM(total_outstanding_qty), 0),
        'released_uninstalled_units', COALESCE(SUM(released_outstanding_qty), 0),
        'installed_active_units', COALESCE(SUM(installed_active_qty), 0),
        'pending_return_units', COALESCE(SUM(pending_return_qty), 0),
        'discrepancy_held_units', COALESCE(SUM(discrepancy_pending_qty), 0),
        'overdue_allocations_count', COUNT(*) FILTER (WHERE overdue_status = 'Overdue'),
        'overdue_units', COALESCE(SUM(total_outstanding_qty) FILTER (WHERE overdue_status = 'Overdue'), 0)
      ),
      COALESCE((
        SELECT jsonb_agg(to_jsonb(p))
        FROM (
          SELECT * FROM base
          ORDER BY
            CASE WHEN v_sort_by = 'days_overdue' AND v_sort_dir = 'asc' THEN days_overdue END ASC,
            CASE WHEN v_sort_by = 'days_overdue' AND v_sort_dir = 'desc' THEN days_overdue END DESC,
            CASE WHEN v_sort_by = 'asset_id' AND v_sort_dir = 'asc' THEN asset_id END ASC,
            CASE WHEN v_sort_by = 'asset_id' AND v_sort_dir = 'desc' THEN asset_id END DESC,
            CASE WHEN v_sort_by = 'request_ref' AND v_sort_dir = 'asc' THEN request_ref END ASC,
            CASE WHEN v_sort_by = 'request_ref' AND v_sort_dir = 'desc' THEN request_ref END DESC,
            days_overdue DESC, released_at DESC NULLS LAST
          LIMIT v_page_size OFFSET v_offset
        ) p
      ), '[]'::jsonb)
    INTO v_total_count, v_summary, v_rows
    FROM base;

  -- Report 9: Faulty and Maintenance Equipment Report
  ELSIF p_report_key = 'faulty_maintenance' THEN
    v_title := 'Faulty and Maintenance Equipment Report';

    WITH base AS (
      SELECT
        ei.id,
        ei.asset_id,
        et.sku_code,
        ei.equipment_name,
        ec.name AS category_name,
        ei.tracking_mode::text AS tracking_mode,
        COALESCE(
          NULLIF(concat_ws(' | ',
            NULLIF(CASE WHEN ei.kit_serial_number IS NOT NULL THEN 'KIT:' || ei.kit_serial_number ELSE '' END, ''),
            NULLIF(CASE WHEN ei.ut_id IS NOT NULL THEN 'UT:' || ei.ut_id ELSE '' END, ''),
            NULLIF(CASE WHEN ei.router_serial_number IS NOT NULL THEN 'RTR:' || ei.router_serial_number ELSE '' END, '')
          ), ''),
          'Quantity Batch'
        ) AS serial_identifiers,
        ei.status::text AS status,
        ei.condition::text AS condition,
        ei.current_location,
        COALESCE(parent.asset_id, '—') AS parent_asset_id,
        ei.quantity,
        ei.under_maintenance_quantity,
        ei.faulty_quantity,
        ei.updated_at,
        ei.notes
      FROM public.equipment_items ei
      JOIN public.equipment_types et ON et.id = ei.equipment_type_id
      JOIN public.equipment_categories ec ON ec.id = ei.category_id
      LEFT JOIN public.equipment_items parent ON parent.id = ei.parent_batch_item_id
      WHERE (ei.under_maintenance_quantity > 0 OR ei.faulty_quantity > 0)
        AND (v_cat_id IS NULL OR ei.category_id = v_cat_id)
        AND (v_tracking_mode IS NULL OR v_tracking_mode = 'ALL' OR ei.tracking_mode::text = v_tracking_mode)
        AND (
          v_status IS NULL OR v_status = 'ALL'
          OR (v_status = 'Under Maintenance' AND ei.under_maintenance_quantity > 0)
          OR (v_status = 'Faulty' AND ei.faulty_quantity > 0)
        )
        AND (v_date_from IS NULL OR ei.updated_at::date >= v_date_from)
        AND (v_date_to IS NULL OR ei.updated_at::date <= v_date_to)
        AND (
          v_search IS NULL OR
          ei.asset_id ILIKE '%' || v_search || '%' OR
          ei.equipment_name ILIKE '%' || v_search || '%' OR
          et.sku_code ILIKE '%' || v_search || '%' OR
          COALESCE(ei.kit_serial_number, '') ILIKE '%' || v_search || '%' OR
          COALESCE(ei.ut_id, '') ILIKE '%' || v_search || '%' OR
          COALESCE(ei.router_serial_number, '') ILIKE '%' || v_search || '%' OR
          COALESCE(parent.asset_id, '') ILIKE '%' || v_search || '%' OR
          ei.current_location ILIKE '%' || v_search || '%' OR
          ei.notes ILIKE '%' || v_search || '%'
        )
    )
    SELECT
      COUNT(*),
      jsonb_build_object(
        'total_affected_records', COUNT(*),
        'total_maintenance_units', COALESCE(SUM(under_maintenance_quantity), 0),
        'total_faulty_units', COALESCE(SUM(faulty_quantity), 0),
        'total_affected_units', COALESCE(SUM(under_maintenance_quantity + faulty_quantity), 0),
        'serialized_affected_count', COUNT(*) FILTER (WHERE tracking_mode = 'serialized'),
        'quantity_batch_affected_count', COUNT(*) FILTER (WHERE tracking_mode = 'quantity')
      ),
      COALESCE((
        SELECT jsonb_agg(to_jsonb(p))
        FROM (
          SELECT * FROM base
          ORDER BY
            CASE WHEN v_sort_by = 'asset_id' AND v_sort_dir = 'asc' THEN asset_id END ASC,
            CASE WHEN v_sort_by = 'asset_id' AND v_sort_dir = 'desc' THEN asset_id END DESC,
            CASE WHEN v_sort_by = 'updated_at' AND v_sort_dir = 'asc' THEN updated_at END ASC,
            updated_at DESC
          LIMIT v_page_size OFFSET v_offset
        ) p
      ), '[]'::jsonb)
    INTO v_total_count, v_summary, v_rows
    FROM base;

  -- Report 10: Employee Activity and Audit Report (Administrator & Security Officer ONLY)
  ELSIF p_report_key = 'employee_activity_audit' THEN
    v_title := 'Employee Activity and Audit Report';

    WITH base AS (
      SELECT
        al.id,
        al.created_at,
        tcems_private.audit_event_category(al.action::text) AS event_type,
        al.action::text AS action,
        al.actor_id,
        al.actor_email,
        COALESCE(actor_emp.full_name, al.actor_email) AS actor_name,
        al.actor_role,
        COALESCE(td.id, actor_emp.department_id, target_emp.department_id) AS resolved_department_id,
        COALESCE(td.name, actor_dept.name, target_dept.name, '—') AS department_name,
        COALESCE(al.target_email, '—') AS target_email,
        COALESCE(
          al.new_values->>'request_ref',
          al.new_values->>'gate_pass_number',
          al.new_values->>'return_ref',
          al.new_values->>'installation_ref',
          al.new_values->>'discrepancy_ref',
          al.new_values->>'asset_id',
          al.previous_values->>'asset_id',
          '—'
        ) AS record_ref,
        al.summary
      FROM public.audit_logs al
      LEFT JOIN public.employees actor_emp ON actor_emp.id = al.actor_id
      LEFT JOIN public.departments actor_dept ON actor_dept.id = actor_emp.department_id
      LEFT JOIN public.employees target_emp ON target_emp.id = al.target_employee_id
      LEFT JOIN public.departments target_dept ON target_dept.id = target_emp.department_id
      LEFT JOIN public.departments td ON td.id = al.target_department_id
      WHERE (v_date_from IS NULL OR al.created_at::date >= v_date_from)
        AND (v_date_to IS NULL OR al.created_at::date <= v_date_to)
        AND (v_action_filter IS NULL OR v_action_filter = 'ALL' OR al.action::text = v_action_filter)
        AND (v_role_filter IS NULL OR v_role_filter = 'ALL' OR al.actor_role = v_role_filter OR target_emp.role::text = v_role_filter)
        AND (
          v_event_type IS NULL OR v_event_type = 'ALL'
          OR tcems_private.audit_event_category(al.action::text) = v_event_type
        )
        AND (
          v_effective_dept_id IS NULL
          OR al.target_department_id = v_effective_dept_id
          OR actor_emp.department_id = v_effective_dept_id
          OR target_emp.department_id = v_effective_dept_id
        )
        AND (
          v_record_ref IS NULL OR
          al.summary ILIKE '%' || v_record_ref || '%' OR
          COALESCE(al.new_values::text, '') ILIKE '%' || v_record_ref || '%' OR
          COALESCE(al.previous_values::text, '') ILIKE '%' || v_record_ref || '%'
        )
        AND (
          v_search IS NULL OR
          al.actor_email ILIKE '%' || v_search || '%' OR
          COALESCE(actor_emp.full_name, '') ILIKE '%' || v_search || '%' OR
          COALESCE(actor_emp.employee_code, '') ILIKE '%' || v_search || '%' OR
          COALESCE(al.target_email, '') ILIKE '%' || v_search || '%' OR
          al.summary ILIKE '%' || v_search || '%'
        )
    )
    SELECT
      COUNT(*),
      jsonb_build_object(
        'total_events', COUNT(*),
        'unique_actors', COUNT(DISTINCT actor_email),
        'security_blocks_count', COUNT(*) FILTER (WHERE action IN ('LOGIN_BLOCKED_DEACTIVATED', 'ACCOUNT_DEACTIVATED', 'GATE_PASS_VOIDED')),
        'workflow_events_count', COUNT(*) FILTER (WHERE event_type IN ('Requests & Approvals', 'Gate Passes & Security', 'Returns & Discrepancies', 'Installations & Lifecycle')),
        'inventory_events_count', COUNT(*) FILTER (WHERE event_type = 'Inventory & Stock')
      ),
      COALESCE((
        SELECT jsonb_agg(to_jsonb(p))
        FROM (
          SELECT * FROM base
          ORDER BY
            CASE WHEN v_sort_by = 'action' AND v_sort_dir = 'asc' THEN action END ASC,
            CASE WHEN v_sort_by = 'action' AND v_sort_dir = 'desc' THEN action END DESC,
            CASE WHEN v_sort_by = 'actor_email' AND v_sort_dir = 'asc' THEN actor_email END ASC,
            CASE WHEN v_sort_by = 'created_at' AND v_sort_dir = 'asc' THEN created_at END ASC,
            created_at DESC
          LIMIT v_page_size OFFSET v_offset
        ) p
      ), '[]'::jsonb)
    INTO v_total_count, v_summary, v_rows
    FROM base;

  ELSE
    RAISE EXCEPTION 'Unknown report key: %.', p_report_key;
  END IF;

  RETURN jsonb_build_object(
    'report_key', p_report_key,
    'title', v_title,
    'generated_at', now(),
    'generated_by', jsonb_build_object(
      'id', v_emp.id,
      'employee_code', v_emp.employee_code,
      'full_name', v_emp.full_name,
      'role', v_emp.role
    ),
    'pagination', jsonb_build_object(
      'page', v_page,
      'page_size', v_page_size,
      'total_count', v_total_count,
      'total_pages', GREATEST(CEIL(v_total_count::numeric / v_page_size)::integer, 1)
    ),
    'summary', v_summary,
    'rows', v_rows
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_phase4_report_data(text, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_phase4_report_data(text, jsonb) TO authenticated;
