BEGIN;

-- Align dashboard overdue quantities with the existing outstanding-equipment RPC.
CREATE OR REPLACE FUNCTION public.get_phase4_management_dashboard(
  p_date_from date DEFAULT NULL,
  p_date_to date DEFAULT NULL,
  p_department_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_emp public.employees;
  v_can_oversight boolean;
  v_can_dept_oversight boolean;
  v_can_installations boolean;
  v_can_faulty boolean;
  v_effective_dept_id uuid;

  v_inventory jsonb;
  v_requests jsonb;
  v_returns jsonb;
  v_outstanding jsonb;
  v_installations jsonb;
  v_dept_usage jsonb;
  v_recent_movements jsonb;
  v_action_queue jsonb;
  v_stage_chart jsonb;
  v_monthly_movements jsonb;
BEGIN
  v_emp := tcems_private.assert_authenticated_employee_context();

  IF p_date_from IS NOT NULL AND p_date_to IS NOT NULL AND p_date_from > p_date_to THEN
    RAISE EXCEPTION 'Invalid date range: start date cannot be after end date.';
  END IF;

  v_can_oversight := v_emp.role IN ('Administrator', 'Managing Director', 'Finance Manager', 'Stock Controller');
  v_can_dept_oversight := v_emp.role IN ('Administrator', 'Managing Director', 'Finance Manager', 'Stock Controller', 'Security Officer');
  v_can_installations := v_emp.role IN ('Administrator', 'Managing Director', 'Finance Manager', 'Stock Controller', 'Security Officer', 'Technician');
  v_can_faulty := v_emp.role IN ('Administrator', 'Managing Director', 'Finance Manager', 'Stock Controller', 'Technician');

  -- Requesters cannot inspect other departments' analytics
  IF v_emp.role = 'Requester' THEN
    v_effective_dept_id := v_emp.department_id;
  ELSE
    v_effective_dept_id := p_department_id;
  END IF;

  -- A. Live Inventory Stock Snapshot (Warehouse Totals for authorized oversight roles; Technicians see only faulty/maintenance counts)
  IF v_can_oversight THEN
    SELECT jsonb_build_object(
      'scope', 'warehouse',
      'total_equipment_units', COALESCE(SUM(ei.quantity), 0),
      'active_asset_records', COALESCE(COUNT(*) FILTER (WHERE ei.quantity > 0), 0),
      'serialized_records', COALESCE(COUNT(*) FILTER (WHERE ei.tracking_mode = 'serialized' AND ei.quantity > 0), 0),
      'quantity_batch_records', COALESCE(COUNT(*) FILTER (WHERE ei.tracking_mode = 'quantity' AND ei.quantity > 0), 0),
      'available_units', COALESCE(SUM(ei.available_quantity), 0),
      'reserved_units', COALESCE(SUM(ei.reserved_quantity), 0),
      'released_units', COALESCE(SUM(ei.released_quantity), 0),
      'installed_units', COALESCE(SUM(ei.installed_quantity), 0),
      'pending_return_units', COALESCE(SUM(ei.pending_return_quantity), 0),
      'under_maintenance_units', COALESCE(SUM(ei.under_maintenance_quantity), 0),
      'faulty_units', COALESCE(SUM(ei.faulty_quantity), 0)
    )
    INTO v_inventory
    FROM public.equipment_items ei;
  ELSIF v_can_faulty THEN
    SELECT jsonb_build_object(
      'scope', 'technician_repair',
      'total_equipment_units', NULL,
      'active_asset_records', NULL,
      'serialized_records', NULL,
      'quantity_batch_records', NULL,
      'available_units', NULL,
      'reserved_units', NULL,
      'released_units', COALESCE(SUM(ei.released_quantity), 0),
      'installed_units', COALESCE(SUM(ei.installed_quantity), 0),
      'pending_return_units', COALESCE(SUM(ei.pending_return_quantity), 0),
      'under_maintenance_units', COALESCE(SUM(ei.under_maintenance_quantity), 0),
      'faulty_units', COALESCE(SUM(ei.faulty_quantity), 0)
    )
    INTO v_inventory
    FROM public.equipment_items ei;
  ELSE
    SELECT jsonb_build_object(
      'scope', CASE WHEN v_emp.role = 'Security Officer' THEN 'security_gate' ELSE 'requester_catalog' END,
      'total_equipment_units', NULL,
      'active_asset_records', NULL,
      'serialized_records', NULL,
      'quantity_batch_records', NULL,
      'available_units', COALESCE(SUM(ei.available_quantity), 0),
      'reserved_units', NULL,
      'released_units', NULL,
      'installed_units', NULL,
      'pending_return_units', NULL,
      'under_maintenance_units', NULL,
      'faulty_units', NULL
    )
    INTO v_inventory
    FROM public.equipment_items ei
    JOIN public.equipment_types et ON et.id = ei.equipment_type_id AND et.is_active = true
    JOIN public.equipment_categories ec ON ec.id = ei.category_id AND ec.is_active = true;
  END IF;

  -- B. Requests by Approval Stage & Outcomes (strictly role- & date/dept-scoped)
  WITH visible_requests AS (
    SELECT r.*
    FROM public.equipment_requests r
    WHERE (v_can_dept_oversight OR r.requester_id = v_emp.id)
      AND (v_effective_dept_id IS NULL OR r.department_id = v_effective_dept_id)
      AND (p_date_from IS NULL OR COALESCE(r.submitted_at, r.created_at)::date >= p_date_from)
      AND (p_date_to IS NULL OR COALESCE(r.submitted_at, r.created_at)::date <= p_date_to)
  )
  SELECT jsonb_build_object(
    'total_requests', COALESCE(COUNT(*), 0),
    'draft_count', COALESCE(COUNT(*) FILTER (WHERE status = 'Draft'), 0),
    'pending_stock_count', COALESCE(COUNT(*) FILTER (WHERE status = 'Pending Stock Verification'), 0),
    'pending_finance_count', COALESCE(COUNT(*) FILTER (WHERE status = 'Pending Finance Approval'), 0),
    'pending_md_count', COALESCE(COUNT(*) FILTER (WHERE status = 'Pending MD Approval'), 0),
    'awaiting_security_count', COALESCE(COUNT(*) FILTER (WHERE status = 'Awaiting Security Verification'), 0),
    'released_count', COALESCE(COUNT(*) FILTER (WHERE status = 'Released'), 0),
    'approved_count', COALESCE(COUNT(*) FILTER (WHERE status IN ('Awaiting Security Verification', 'Released')), 0),
    'rejected_count', COALESCE(COUNT(*) FILTER (WHERE status = 'Rejected'), 0),
    'cancelled_count', COALESCE(COUNT(*) FILTER (WHERE status = 'Cancelled'), 0),
    'awaiting_management_action_count', COALESCE(COUNT(*) FILTER (
      WHERE status IN ('Pending Stock Verification', 'Pending Finance Approval', 'Pending MD Approval', 'Awaiting Security Verification')
    ), 0),
    'my_action_required_count', COALESCE(COUNT(*) FILTER (
      WHERE (v_emp.role = 'Stock Controller' AND status = 'Pending Stock Verification' AND requester_id <> v_emp.id)
         OR (v_emp.role = 'Finance Manager' AND status = 'Pending Finance Approval' AND requester_id <> v_emp.id)
         OR (v_emp.role = 'Managing Director' AND status = 'Pending MD Approval' AND requester_id <> v_emp.id)
         OR (v_emp.role = 'Security Officer' AND status = 'Awaiting Security Verification' AND requester_id <> v_emp.id)
    ), 0)
  )
  INTO v_requests
  FROM visible_requests;

  SELECT jsonb_build_array(
    jsonb_build_object('stage', 'Draft', 'count', (v_requests->>'draft_count')::integer),
    jsonb_build_object('stage', 'Pending Stock Verification', 'count', (v_requests->>'pending_stock_count')::integer),
    jsonb_build_object('stage', 'Pending Finance Approval', 'count', (v_requests->>'pending_finance_count')::integer),
    jsonb_build_object('stage', 'Pending MD Approval', 'count', (v_requests->>'pending_md_count')::integer),
    jsonb_build_object('stage', 'Awaiting Security Verification', 'count', (v_requests->>'awaiting_security_count')::integer),
    jsonb_build_object('stage', 'Released', 'count', (v_requests->>'released_count')::integer),
    jsonb_build_object('stage', 'Rejected', 'count', (v_requests->>'rejected_count')::integer),
    jsonb_build_object('stage', 'Cancelled', 'count', (v_requests->>'cancelled_count')::integer)
  ) INTO v_stage_chart;

  -- C. Returns & Discrepancies Summary
  WITH visible_returns AS (
    SELECT er.*
    FROM public.equipment_returns er
    WHERE (v_emp.role <> 'Requester' OR er.original_requester_id = v_emp.id OR er.initiated_by = v_emp.id)
      AND (v_effective_dept_id IS NULL OR er.department_id = v_effective_dept_id)
      AND (p_date_from IS NULL OR er.initiated_at::date >= p_date_from)
      AND (p_date_to IS NULL OR er.initiated_at::date <= p_date_to)
  ),
  return_units AS (
    SELECT
      vr.id,
      vr.status,
      vr.has_discrepancy,
      COALESCE(SUM(eri.initiated_quantity), 0) AS initiated_qty,
      COALESCE(SUM(COALESCE(eri.stock_confirmed_quantity, 0)), 0) AS confirmed_qty
    FROM visible_returns vr
    LEFT JOIN public.equipment_return_items eri ON eri.return_id = vr.id
    GROUP BY vr.id, vr.status, vr.has_discrepancy
  )
  SELECT jsonb_build_object(
    'total_returns', COALESCE(COUNT(*), 0),
    'completed_count', COALESCE(COUNT(*) FILTER (WHERE status IN ('Completed', 'Completed with Discrepancy')), 0),
    'completed_clean_count', COALESCE(COUNT(*) FILTER (WHERE status = 'Completed'), 0),
    'completed_with_discrepancy_count', COALESCE(COUNT(*) FILTER (WHERE status = 'Completed with Discrepancy'), 0),
    'pending_count', COALESCE(COUNT(*) FILTER (WHERE status IN ('Awaiting Security Entry', 'Awaiting Stock Confirmation')), 0),
    'awaiting_security_count', COALESCE(COUNT(*) FILTER (WHERE status = 'Awaiting Security Entry'), 0),
    'awaiting_stock_count', COALESCE(COUNT(*) FILTER (WHERE status = 'Awaiting Stock Confirmation'), 0),
    'cancelled_count', COALESCE(COUNT(*) FILTER (WHERE status = 'Cancelled'), 0),
    'total_returned_units', COALESCE(SUM(confirmed_qty) FILTER (WHERE status IN ('Completed', 'Completed with Discrepancy')), 0),
    'open_discrepancies_count', (
      SELECT COALESCE(COUNT(*), 0)
      FROM public.return_discrepancies rd
      JOIN public.equipment_returns er2 ON er2.id = rd.return_id
      WHERE rd.status = 'Open'
        AND (v_emp.role <> 'Requester' OR er2.original_requester_id = v_emp.id OR er2.initiated_by = v_emp.id)
        AND (v_effective_dept_id IS NULL OR er2.department_id = v_effective_dept_id)
    )
  )
  INTO v_returns
  FROM return_units;

  -- D. Outstanding & Overdue Equipment (live active allocations, optionally filtered by dept and release date)
  WITH open_allocs AS (
    SELECT
      era.id,
      era.equipment_item_id,
      (era.released_outstanding_qty + era.installed_active_qty + era.pending_return_released_qty + era.pending_return_installed_qty + era.discrepancy_pending_qty) AS outstanding_qty,
      (era.released_outstanding_qty + CASE WHEN r.purpose IN ('Trial/Demo', 'Repair/RMA', 'Other') OR r.commercial_status IN ('Trial', 'Rental') THEN era.installed_active_qty ELSE 0 END) AS return_due_qty,
      era.released_outstanding_qty,
      era.installed_active_qty,
      (era.pending_return_released_qty + era.pending_return_installed_qty) AS pending_return_qty,
      era.discrepancy_pending_qty,
      r.expected_return_date,
      r.released_at
    FROM public.equipment_request_allocations era
    JOIN public.equipment_requests r ON r.id = era.request_id
    WHERE era.allocation_status = 'Released'
      AND era.approval_revision = r.approval_revision
      AND (era.released_outstanding_qty + era.installed_active_qty + era.pending_return_released_qty + era.pending_return_installed_qty + era.discrepancy_pending_qty) > 0
      AND (v_emp.role <> 'Requester' OR r.requester_id = v_emp.id)
      AND (v_effective_dept_id IS NULL OR r.department_id = v_effective_dept_id)
      AND (p_date_from IS NULL OR r.released_at::date >= p_date_from)
      AND (p_date_to IS NULL OR r.released_at::date <= p_date_to)
  )
  SELECT jsonb_build_object(
    'open_allocations_count', COALESCE(COUNT(*), 0),
    'outstanding_units', COALESCE(SUM(outstanding_qty), 0),
    'released_uninstalled_units', COALESCE(SUM(released_outstanding_qty), 0),
    'installed_active_units', COALESCE(SUM(installed_active_qty), 0),
    'pending_return_units', COALESCE(SUM(pending_return_qty), 0),
    'discrepancy_held_units', COALESCE(SUM(discrepancy_pending_qty), 0),
    'overdue_allocations_count', COALESCE(COUNT(*) FILTER (WHERE expected_return_date IS NOT NULL AND expected_return_date < CURRENT_DATE AND return_due_qty > 0), 0),
    'overdue_units', COALESCE(SUM(return_due_qty) FILTER (WHERE expected_return_date IS NOT NULL AND expected_return_date < CURRENT_DATE AND return_due_qty > 0), 0)
  )
  INTO v_outstanding
  FROM open_allocs;

  -- E. Installation & Activation Performance
  IF v_can_installations THEN
    WITH visible_inst AS (
      SELECT i.*, r.department_id, r.released_at
      FROM public.equipment_installations i
      JOIN public.equipment_requests r ON r.id = i.request_id
      WHERE (v_effective_dept_id IS NULL OR r.department_id = v_effective_dept_id)
        AND (p_date_from IS NULL OR i.installation_date >= p_date_from)
        AND (p_date_to IS NULL OR i.installation_date <= p_date_to)
    ),
    inst_units AS (
      SELECT
        vi.id,
        vi.outcome,
        vi.installation_date,
        vi.activation_date,
        vi.released_at,
        COALESCE(SUM(ii.installed_quantity), 0) AS qty
      FROM visible_inst vi
      LEFT JOIN public.equipment_installation_items ii ON ii.installation_id = vi.id
      GROUP BY vi.id, vi.outcome, vi.installation_date, vi.activation_date, vi.released_at
    )
    SELECT jsonb_build_object(
      'total_installations', COALESCE(COUNT(*), 0),
      'completed_activated_count', COALESCE(COUNT(*) FILTER (WHERE outcome = 'Completed & Activated'), 0),
      'pending_activation_count', COALESCE(COUNT(*) FILTER (WHERE outcome = 'Installed - Pending Activation'), 0),
      'partially_commissioned_count', COALESCE(COUNT(*) FILTER (WHERE outcome = 'Partially Commissioned'), 0),
      'total_installed_units', COALESCE(SUM(qty), 0),
      'activation_rate_pct', CASE
        WHEN COUNT(*) = 0 THEN 0
        ELSE ROUND((COUNT(*) FILTER (WHERE outcome = 'Completed & Activated')::numeric * 100.0) / COUNT(*), 1)
      END,
      'avg_activation_days', (
        SELECT ROUND(AVG((activation_date - installation_date))::numeric, 1)
        FROM inst_units
        WHERE activation_date IS NOT NULL AND activation_date >= installation_date
      )
    )
    INTO v_installations
    FROM inst_units;
  ELSE
    v_installations := jsonb_build_object(
      'total_installations', NULL,
      'completed_activated_count', NULL,
      'pending_activation_count', NULL,
      'partially_commissioned_count', NULL,
      'total_installed_units', NULL,
      'activation_rate_pct', NULL,
      'avg_activation_days', NULL
    );
  END IF;

  -- F. Equipment Usage by Department (for oversight & security roles; Requester sees own dept only)
  SELECT COALESCE(jsonb_agg(row_obj ORDER BY total_requests DESC, active_field_units DESC, department_code ASC), '[]'::jsonb)
  INTO v_dept_usage
  FROM (
    SELECT jsonb_build_object(
      'department_id', d.id,
      'department_code', d.code,
      'department_name', d.name,
      'is_active', d.is_active,
      'total_requests', COALESCE(req_agg.total_requests, 0),
      'released_requests', COALESCE(req_agg.released_requests, 0),
      'active_field_units', COALESCE(alloc_agg.active_field_units, 0),
      'installed_active_units', COALESCE(alloc_agg.installed_active_units, 0),
      'returned_units', COALESCE(alloc_agg.returned_units, 0),
      'overdue_units', COALESCE(alloc_agg.overdue_units, 0)
    ) AS row_obj,
    COALESCE(req_agg.total_requests, 0) AS total_requests,
    COALESCE(alloc_agg.active_field_units, 0) AS active_field_units,
    d.code AS department_code
    FROM public.departments d
    LEFT JOIN LATERAL (
      SELECT
        COUNT(*) AS total_requests,
        COUNT(*) FILTER (WHERE r.status = 'Released') AS released_requests
      FROM public.equipment_requests r
      WHERE r.department_id = d.id
        AND (v_can_dept_oversight OR r.requester_id = v_emp.id)
        AND (p_date_from IS NULL OR COALESCE(r.submitted_at, r.created_at)::date >= p_date_from)
        AND (p_date_to IS NULL OR COALESCE(r.submitted_at, r.created_at)::date <= p_date_to)
    ) req_agg ON true
    LEFT JOIN LATERAL (
      SELECT
        COALESCE(SUM(era.released_outstanding_qty + era.installed_active_qty + era.pending_return_released_qty + era.pending_return_installed_qty + era.discrepancy_pending_qty) FILTER (WHERE era.allocation_status = 'Released'), 0) AS active_field_units,
        COALESCE(SUM(era.installed_active_qty) FILTER (WHERE era.allocation_status = 'Released'), 0) AS installed_active_units,
        COALESCE(SUM(era.returned_total_qty), 0) AS returned_units,
        COALESCE(SUM(era.released_outstanding_qty + CASE WHEN r2.purpose IN ('Trial/Demo', 'Repair/RMA', 'Other') OR r2.commercial_status IN ('Trial', 'Rental') THEN era.installed_active_qty ELSE 0 END) FILTER (
          WHERE era.allocation_status = 'Released' AND r2.expected_return_date IS NOT NULL AND r2.expected_return_date < CURRENT_DATE
        ), 0) AS overdue_units
      FROM public.equipment_request_allocations era
      JOIN public.equipment_requests r2 ON r2.id = era.request_id
      WHERE r2.department_id = d.id
        AND era.approval_revision = r2.approval_revision
        AND (v_can_dept_oversight OR r2.requester_id = v_emp.id)
        AND (p_date_from IS NULL OR COALESCE(r2.released_at, r2.created_at)::date >= p_date_from)
        AND (p_date_to IS NULL OR COALESCE(r2.released_at, r2.created_at)::date <= p_date_to)
    ) alloc_agg ON true
    WHERE (v_effective_dept_id IS NULL OR d.id = v_effective_dept_id)
      AND (v_can_dept_oversight OR d.id = v_emp.department_id)
  ) s;

  -- G. Recent Equipment Movements & Monthly Movement Chart (Oversight roles only)
  IF v_can_oversight THEN
    SELECT COALESCE(jsonb_agg(m_obj), '[]'::jsonb)
    INTO v_recent_movements
    FROM (
      SELECT jsonb_build_object(
        'id', sm.id,
        'equipment_item_id', sm.equipment_item_id,
        'asset_id', sm.asset_id,
        'equipment_name', ei.equipment_name,
        'movement_type', sm.movement_type,
        'quantity_delta', sm.quantity_delta,
        'quantity_after', sm.quantity_after,
        'previous_status', sm.previous_status,
        'new_status', sm.new_status,
        'new_location', sm.new_location,
        'performed_by_email', sm.performed_by_email,
        'performed_by_role', sm.performed_by_role,
        'reason', sm.reason,
        'created_at', sm.created_at
      ) AS m_obj
      FROM public.stock_movements sm
      JOIN public.equipment_items ei ON ei.id = sm.equipment_item_id
      WHERE (p_date_from IS NULL OR sm.created_at::date >= p_date_from)
        AND (p_date_to IS NULL OR sm.created_at::date <= p_date_to)
      ORDER BY sm.created_at DESC
      LIMIT 12
    ) m;

    SELECT COALESCE(jsonb_agg(mm_obj ORDER BY month_key ASC), '[]'::jsonb)
    INTO v_monthly_movements
    FROM (
      SELECT
        to_char(date_trunc('month', sm.created_at), 'YYYY-MM') AS month_key,
        jsonb_build_object(
          'month', to_char(date_trunc('month', sm.created_at), 'Mon YYYY'),
          'month_key', to_char(date_trunc('month', sm.created_at), 'YYYY-MM'),
          'total_events', COUNT(*),
          'intake_events', COUNT(*) FILTER (WHERE sm.movement_type IN ('STOCK_RECEIVED', 'STOCK_INCREASED', 'BULK_IMPORTED')),
          'release_events', COUNT(*) FILTER (WHERE sm.movement_type IN ('REQUEST_RESERVED', 'REQUEST_RELEASED', 'EQUIPMENT_INSTALLED')),
          'return_events', COUNT(*) FILTER (WHERE sm.movement_type IN ('RETURN_TO_AVAILABLE', 'RETURN_TO_MAINTENANCE', 'RETURN_TO_FAULTY', 'RETURN_DISCREPANCY_RESOLVED'))
        ) AS mm_obj
      FROM public.stock_movements sm
      WHERE sm.created_at >= COALESCE(p_date_from::timestamptz, date_trunc('month', now()) - interval '5 months')
        AND (p_date_to IS NULL OR sm.created_at::date <= p_date_to)
      GROUP BY date_trunc('month', sm.created_at)
    ) mm;
  ELSE
    v_recent_movements := '[]'::jsonb;
    v_monthly_movements := '[]'::jsonb;
  END IF;

  -- H. Requests Awaiting Management Action
  SELECT COALESCE(jsonb_agg(aq_obj), '[]'::jsonb)
  INTO v_action_queue
  FROM (
    SELECT jsonb_build_object(
      'id', r.id,
      'request_ref', r.request_ref,
      'status', r.status,
      'requester_name', r.requester_name,
      'department_code', r.department_code,
      'department_name', r.department_name,
      'client_or_recipient', r.client_or_recipient,
      'purpose', r.purpose,
      'submitted_at', COALESCE(r.submitted_at, r.created_at),
      'requested_units', (
        SELECT COALESCE(SUM(l.requested_quantity), 0)
        FROM public.equipment_request_lines l
        WHERE l.request_id = r.id AND l.approval_revision = r.approval_revision
      )
    ) AS aq_obj
    FROM public.equipment_requests r
    WHERE r.status IN (
      'Pending Stock Verification',
      'Pending Finance Approval',
      'Pending MD Approval',
      'Awaiting Security Verification'
    )
      AND (v_can_dept_oversight OR r.requester_id = v_emp.id)
      AND (v_effective_dept_id IS NULL OR r.department_id = v_effective_dept_id)
      AND (p_date_from IS NULL OR COALESCE(r.submitted_at, r.created_at)::date >= p_date_from)
      AND (p_date_to IS NULL OR COALESCE(r.submitted_at, r.created_at)::date <= p_date_to)
    ORDER BY COALESCE(r.submitted_at, r.created_at) ASC
    LIMIT 10
  ) aq;

  RETURN jsonb_build_object(
    'role', v_emp.role,
    'filters', jsonb_build_object(
      'date_from', p_date_from,
      'date_to', p_date_to,
      'department_id', v_effective_dept_id
    ),
    'inventory', v_inventory,
    'requests', v_requests,
    'request_stages_chart', v_stage_chart,
    'returns', v_returns,
    'outstanding', v_outstanding,
    'installations', v_installations,
    'department_usage', v_dept_usage,
    'recent_movements', v_recent_movements,
    'monthly_movements_chart', v_monthly_movements,
    'awaiting_action_requests', v_action_queue
  );
END;
$$;

-- Prevent manual alert dispatch by Requesters, including direct RPC calls.
CREATE OR REPLACE FUNCTION public.sync_overdue_return_notifications()
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE actor public.employees;
BEGIN
  actor := tcems_private.assert_authenticated_employee_context();
  IF actor.role = 'Requester' THEN
    RAISE EXCEPTION 'You are not authorized to synchronize overdue alerts.' USING ERRCODE='42501';
  END IF;
  RETURN tcems_private.run_overdue_scheduler_phase6(actor.id,actor.email,actor.role::text,'manual');
END $$;

COMMIT;
