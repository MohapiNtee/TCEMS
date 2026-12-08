import type { Express, NextFunction, Request, Response } from 'express';
import type { SupabaseClient } from '@supabase/supabase-js';
import {
  EQUIPMENT_REQUEST_STATUSES,
  REQUEST_COMMERCIAL_STATUSES,
  REQUEST_PURPOSES,
  RETURN_DATE_MANDATORY_PURPOSES,
  type Employee,
  type EquipmentRequestStatus,
  type TcemsRole,
} from '../src/types/tcems.ts';
import {
  dispatchConfiguredExternalNotifications,
  getNotificationIntegrationStatus,
} from './notifications.ts';

const UUID_REGEX = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const DATE_REGEX = /^\d{4}-\d{2}-\d{2}$/;
const TOKEN_LOOKUP_REGEX = /^[A-Za-z0-9_-]{8,128}$/;

function sanitizeSearchTerm(raw: string): string {
  return raw.replace(/[.,()'"\\*%_]/g, '').replace(/\s+/g, ' ').trim();
}

export interface AuthenticatedWorkflowRequest extends Request {
  employee?: Employee;
  accessToken?: string;
  userClient?: SupabaseClient;
}

interface RouteDeps {
  requireActiveEmployee: (req: AuthenticatedWorkflowRequest, res: Response, next: NextFunction) => void;
  requireRole: (roles: TcemsRole[]) => (req: AuthenticatedWorkflowRequest, res: Response, next: NextFunction) => void;
}

function isMissingPhase2bSchema(error: { code?: string; message?: string } | null | undefined): boolean {
  if (!error) return false;
  return (
    error.code === '42P01' ||
    error.code === '42883' ||
    error.code === 'PGRST205' ||
    Boolean(error.message?.includes('does not exist'))
  );
}

function getActionRequiredStatusForRole(role: TcemsRole): EquipmentRequestStatus | null {
  switch (role) {
    case 'Stock Controller':
      return 'Pending Stock Verification';
    case 'Finance Manager':
      return 'Pending Finance Approval';
    case 'Managing Director':
      return 'Pending MD Approval';
    case 'Security Officer':
      return 'Awaiting Security Verification';
    default:
      return null;
  }
}

async function fetchFullRequest(userClient: SupabaseClient, id: string, actorRole?: TcemsRole) {
  const [
    { data: reqRow, error: reqErr },
    { data: allLines },
    { data: allocations },
    { data: history },
    { data: gatePasses },
    readinessRes,
  ] = await Promise.all([
    userClient.from('equipment_requests').select('*').eq('id', id).maybeSingle(),
    userClient.from('equipment_request_lines').select('*').eq('request_id', id).order('created_at', { ascending: true }),
    userClient.from('equipment_request_allocations').select('*').eq('request_id', id).order('allocated_at', { ascending: true }),
    userClient.from('request_approval_history').select('*').eq('request_id', id).order('created_at', { ascending: true }),
    userClient.from('digital_gate_passes').select('*').eq('request_id', id).order('issued_at', { ascending: false }).limit(1),
    userClient.rpc('get_request_approver_readiness', { p_request_id: id }).then(
      (res) => res,
      () => ({ data: null, error: null })
    ),
  ]);

  if (reqErr || !reqRow) return null;

  const canReadFullCollectorId = actorRole === 'Security Officer' || actorRole === 'Administrator';
  const currentRevision = reqRow.approval_revision ?? 1;
  const currentLines = (allLines || []).filter(
    (l) => (l.approval_revision ?? currentRevision) === currentRevision
  );
  const historicalLines = (allLines || []).filter(
    (l) => (l.approval_revision ?? 1) < currentRevision
  );

  let gatePass = gatePasses?.[0] || null;
  if (gatePass) {
    const [{ data: verification }, fullIdRes] = await Promise.all([
      userClient
        .from('gate_pass_verifications')
        .select('*')
        .eq('gate_pass_id', gatePass.id)
        .maybeSingle(),
      canReadFullCollectorId
        ? userClient
            .from('security_collector_id_records')
            .select('collector_id_number')
            .eq('gate_pass_id', gatePass.id)
            .maybeSingle()
        : Promise.resolve({ data: null }),
    ]);

    const enrichedVerification = verification
      ? {
          ...verification,
          collector_id_number:
            canReadFullCollectorId && fullIdRes?.data?.collector_id_number
              ? fullIdRes.data.collector_id_number
              : verification.collector_id_number,
        }
      : null;

    gatePass = {
      ...gatePass,
      allocations: (allocations || []).filter(
        (a) => (a.approval_revision ?? gatePass.approval_revision) === gatePass.approval_revision
      ),
      verification: enrichedVerification,
    };
  }

  return {
    ...reqRow,
    lines: currentLines,
    historical_lines: historicalLines,
    allocations: allocations || [],
    history: history || [],
    gate_pass: gatePass,
    approver_readiness: readinessRes?.data || null,
  };
}

export function registerPhase2bRoutes(app: Express, deps: RouteDeps) {
  const { requireActiveEmployee, requireRole } = deps;

  // Workflow dashboard summary
  app.get('/api/requests/summary', requireActiveEmployee, async (req: AuthenticatedWorkflowRequest, res: Response) => {
    const userClient = req.userClient!;
    const actor = req.employee!;

    const { data, error } = await userClient
      .from('equipment_requests')
      .select('id, status, requester_id');

    if (error) {
      if (isMissingPhase2bSchema(error)) {
        res.json({
          migrationRequired: true,
          totalVisibleRequests: 0,
          draftCount: 0,
          pendingStockCount: 0,
          pendingFinanceCount: 0,
          pendingMdCount: 0,
          awaitingSecurityCount: 0,
          releasedCount: 0,
          rejectedCount: 0,
          cancelledCount: 0,
          myActionRequiredCount: 0,
        });
        return;
      }
      res.status(500).json({ error: 'Unable to load equipment request metrics.' });
      return;
    }

    const rows = data || [];
    const queueStatus = getActionRequiredStatusForRole(actor.role);
    const counts = {
      Draft: 0,
      'Pending Stock Verification': 0,
      'Pending Finance Approval': 0,
      'Pending MD Approval': 0,
      'Awaiting Security Verification': 0,
      Released: 0,
      Rejected: 0,
      Cancelled: 0,
    };
    let myActionRequiredCount = 0;

    for (const row of rows) {
      const st = row.status as EquipmentRequestStatus;
      if (st in counts) {
        counts[st] += 1;
      }
      if (queueStatus && st === queueStatus && row.requester_id !== actor.id) {
        myActionRequiredCount += 1;
      }
    }

    res.json({
      migrationRequired: false,
      totalVisibleRequests: rows.length,
      draftCount: counts.Draft,
      pendingStockCount: counts['Pending Stock Verification'],
      pendingFinanceCount: counts['Pending Finance Approval'],
      pendingMdCount: counts['Pending MD Approval'],
      awaitingSecurityCount: counts['Awaiting Security Verification'],
      releasedCount: counts.Released,
      rejectedCount: counts.Rejected,
      cancelledCount: counts.Cancelled,
      myActionRequiredCount,
    });
  });

  // List authorized equipment requests
  app.get('/api/requests', requireActiveEmployee, async (req: AuthenticatedWorkflowRequest, res: Response) => {
    const userClient = req.userClient!;
    const actor = req.employee!;
    const statusFilter = typeof req.query.status === 'string' ? req.query.status.trim() : '';
    const scope = typeof req.query.scope === 'string' ? req.query.scope.trim() : 'all';
    const search = typeof req.query.search === 'string' ? req.query.search.trim().slice(0, 80) : '';

    let query = userClient
      .from('equipment_requests')
      .select('*, lines:equipment_request_lines(*), allocations:equipment_request_allocations(*), gate_pass:digital_gate_passes(*)')
      .order('created_at', { ascending: false });

    if (scope === 'mine') {
      query = query.eq('requester_id', actor.id);
    } else if (scope === 'queue') {
      const queueStatus = getActionRequiredStatusForRole(actor.role);
      if (!queueStatus) {
        res.json({ requests: [] });
        return;
      }
      query = query.eq('status', queueStatus).neq('requester_id', actor.id);
    }

    if (statusFilter && statusFilter !== 'ALL' && (EQUIPMENT_REQUEST_STATUSES as readonly string[]).includes(statusFilter)) {
      query = query.eq('status', statusFilter);
    }

    if (search) {
      const escaped = sanitizeSearchTerm(search);
      if (escaped) {
        query = query.or(
          `request_ref.ilike.%${escaped}%,client_or_recipient.ilike.%${escaped}%,delivery_site.ilike.%${escaped}%,requester_name.ilike.%${escaped}%,department_name.ilike.%${escaped}%`
        );
      }
    }

    const { data, error } = await query;
    if (error) {
      if (isMissingPhase2bSchema(error)) {
        res.json({ requests: [], migrationRequired: true });
        return;
      }
      res.status(500).json({ error: 'Unable to load equipment requests.' });
      return;
    }

    const normalized = (data || []).map((row) => {
      const currentRev = row.approval_revision ?? 1;
      return {
        ...row,
        lines: Array.isArray(row.lines)
          ? row.lines.filter((l: { approval_revision?: number }) => (l.approval_revision ?? currentRev) === currentRev)
          : [],
        gate_pass: Array.isArray(row.gate_pass)
          ? row.gate_pass.find((g: { status: string }) => g.status !== 'Voided') || row.gate_pass[0] || null
          : row.gate_pass || null,
      };
    });

    res.json({ requests: normalized });
  });

  // Get single request with full timeline, allocations & gate pass
  app.get('/api/requests/:id', requireActiveEmployee, async (req: AuthenticatedWorkflowRequest, res: Response) => {
    const id = String(req.params.id || '');
    if (!UUID_REGEX.test(id)) {
      res.status(400).json({ error: 'Invalid equipment request identifier.' });
      return;
    }

    const full = await fetchFullRequest(req.userClient!, id, req.employee?.role);
    if (!full) {
      res.status(404).json({ error: 'Equipment request not found or not accessible.' });
      return;
    }

    res.json({ request: full });
  });

  // Create new equipment request (Draft or Submitted; all active employees across active departments)
  app.post('/api/requests', requireActiveEmployee, async (req: AuthenticatedWorkflowRequest, res: Response) => {
    const userClient = req.userClient!;
    const clientOrRecipient = typeof req.body?.client_or_recipient === 'string' ? req.body.client_or_recipient.trim() : '';
    const deliverySite = typeof req.body?.delivery_site === 'string' ? req.body.delivery_site.trim() : '';
    const accountRef = typeof req.body?.account_or_contract_ref === 'string' ? req.body.account_or_contract_ref.trim().slice(0, 80) : '';
    const commercialStatus = req.body?.commercial_status;
    const purpose = req.body?.purpose;
    const expectedReturnDate =
      typeof req.body?.expected_return_date === 'string' && req.body.expected_return_date.trim()
        ? req.body.expected_return_date.trim()
        : null;
    const additionalNotes = typeof req.body?.additional_notes === 'string' ? req.body.additional_notes.trim().slice(0, 600) : '';
    const submit = req.body?.submit !== false;
    const rawLines = Array.isArray(req.body?.lines) ? req.body.lines : [];

    if (clientOrRecipient.length < 2 || clientOrRecipient.length > 140) {
      res.status(400).json({ error: 'Client or recipient name is required (2 to 140 characters).' });
      return;
    }
    if (deliverySite.length < 2 || deliverySite.length > 160) {
      res.status(400).json({ error: 'Delivery site is required (2 to 160 characters).' });
      return;
    }
    if (!REQUEST_COMMERCIAL_STATUSES.includes(commercialStatus)) {
      res.status(400).json({ error: 'Valid commercial status (Trial, Rental, Contract, or N/A) is required.' });
      return;
    }
    if (!REQUEST_PURPOSES.includes(purpose)) {
      res.status(400).json({ error: 'Valid request purpose is required.' });
      return;
    }
    if (expectedReturnDate && !DATE_REGEX.test(expectedReturnDate)) {
      res.status(400).json({ error: 'Expected return date must be in YYYY-MM-DD format.' });
      return;
    }
    if (RETURN_DATE_MANDATORY_PURPOSES.includes(purpose) && !expectedReturnDate) {
      res.status(400).json({ error: `Expected return date is mandatory for ${purpose} requests.` });
      return;
    }
    if (rawLines.length === 0) {
      res.status(400).json({ error: 'Add at least one equipment type and quantity.' });
      return;
    }

    const seenTypes = new Set<string>();
    const normalizedLines: Array<{ equipment_type_id: string; requested_quantity: number }> = [];
    for (const line of rawLines) {
      const typeId = typeof line?.equipment_type_id === 'string' ? line.equipment_type_id.trim() : '';
      const qty = Number(line?.requested_quantity);
      if (!UUID_REGEX.test(typeId)) {
        res.status(400).json({ error: 'Every request line must reference a valid equipment type.' });
        return;
      }
      if (!Number.isInteger(qty) || qty < 1) {
        res.status(400).json({ error: 'Requested quantity for each equipment type must be at least 1.' });
        return;
      }
      if (seenTypes.has(typeId)) {
        res.status(400).json({ error: 'Duplicate equipment type in request lines. Combine quantities on a single line.' });
        return;
      }
      seenTypes.add(typeId);
      normalizedLines.push({ equipment_type_id: typeId, requested_quantity: qty });
    }

    const { data: created, error } = await userClient.rpc('create_equipment_request', {
      p_client_or_recipient: clientOrRecipient,
      p_delivery_site: deliverySite,
      p_account_or_contract_ref: accountRef,
      p_commercial_status: commercialStatus,
      p_purpose: purpose,
      p_expected_return_date: expectedReturnDate,
      p_additional_notes: additionalNotes,
      p_lines: normalizedLines,
      p_submit: submit,
    });

    if (error || !created) {
      res.status(400).json({ error: error?.message || 'Unable to save equipment request.' });
      return;
    }

    if (submit) {
      await dispatchConfiguredExternalNotifications({
        eventType: 'REQUEST_SUBMITTED',
        requestRef: created.request_ref,
        title: `New Equipment Request ${created.request_ref}`,
        summary: `${created.requester_name} (${created.department_code}) submitted a ${created.purpose} request for ${created.client_or_recipient}.`,
      }).catch(() => undefined);
    }

    const full = await fetchFullRequest(userClient, created.id, req.employee?.role);
    res.status(201).json({ request: full || created });
  });

  // Update Draft or submit Draft
  app.patch('/api/requests/:id', requireActiveEmployee, async (req: AuthenticatedWorkflowRequest, res: Response) => {
    const userClient = req.userClient!;
    const id = String(req.params.id || '');
    if (!UUID_REGEX.test(id)) {
      res.status(400).json({ error: 'Invalid equipment request identifier.' });
      return;
    }

    const clientOrRecipient = typeof req.body?.client_or_recipient === 'string' ? req.body.client_or_recipient.trim() : '';
    const deliverySite = typeof req.body?.delivery_site === 'string' ? req.body.delivery_site.trim() : '';
    const accountRef = typeof req.body?.account_or_contract_ref === 'string' ? req.body.account_or_contract_ref.trim().slice(0, 80) : '';
    const commercialStatus = req.body?.commercial_status;
    const purpose = req.body?.purpose;
    const expectedReturnDate =
      typeof req.body?.expected_return_date === 'string' && req.body.expected_return_date.trim()
        ? req.body.expected_return_date.trim()
        : null;
    const additionalNotes = typeof req.body?.additional_notes === 'string' ? req.body.additional_notes.trim().slice(0, 600) : '';
    const submit = Boolean(req.body?.submit);
    const rawLines = Array.isArray(req.body?.lines) ? req.body.lines : [];

    if (clientOrRecipient.length < 2 || deliverySite.length < 2) {
      res.status(400).json({ error: 'Client/recipient and delivery site are required.' });
      return;
    }
    if (!REQUEST_COMMERCIAL_STATUSES.includes(commercialStatus) || !REQUEST_PURPOSES.includes(purpose)) {
      res.status(400).json({ error: 'Valid commercial status and purpose are required.' });
      return;
    }
    if (expectedReturnDate && !DATE_REGEX.test(expectedReturnDate)) {
      res.status(400).json({ error: 'Expected return date must be in YYYY-MM-DD format.' });
      return;
    }
    if (RETURN_DATE_MANDATORY_PURPOSES.includes(purpose) && !expectedReturnDate) {
      res.status(400).json({ error: `Expected return date is mandatory for ${purpose} requests.` });
      return;
    }
    if (rawLines.length === 0) {
      res.status(400).json({ error: 'At least one equipment line item is required.' });
      return;
    }

    const seenTypes = new Set<string>();
    const normalizedLines: Array<{ equipment_type_id: string; requested_quantity: number }> = [];
    for (const line of rawLines) {
      const typeId = typeof line?.equipment_type_id === 'string' ? line.equipment_type_id.trim() : '';
      const qty = Number(line?.requested_quantity);
      if (!UUID_REGEX.test(typeId)) {
        res.status(400).json({ error: 'Every request line must reference a valid equipment type.' });
        return;
      }
      if (!Number.isInteger(qty) || qty < 1) {
        res.status(400).json({ error: 'Requested quantity for each equipment type must be at least 1.' });
        return;
      }
      if (seenTypes.has(typeId)) {
        res.status(400).json({ error: 'Duplicate equipment type in request lines. Combine quantities on a single line.' });
        return;
      }
      seenTypes.add(typeId);
      normalizedLines.push({ equipment_type_id: typeId, requested_quantity: qty });
    }

    const { data: updated, error } = await userClient.rpc('update_equipment_request_draft', {
      p_request_id: id,
      p_client_or_recipient: clientOrRecipient,
      p_delivery_site: deliverySite,
      p_account_or_contract_ref: accountRef,
      p_commercial_status: commercialStatus,
      p_purpose: purpose,
      p_expected_return_date: expectedReturnDate,
      p_additional_notes: additionalNotes,
      p_lines: normalizedLines,
      p_submit: submit,
    });

    if (error || !updated) {
      res.status(400).json({ error: error?.message || 'Unable to update draft request.' });
      return;
    }

    if (submit) {
      await dispatchConfiguredExternalNotifications({
        eventType: 'REQUEST_SUBMITTED',
        requestRef: updated.request_ref,
        title: `Equipment Request Submitted: ${updated.request_ref}`,
        summary: `${updated.requester_name} (${updated.department_code}) submitted ${updated.request_ref} for ${updated.client_or_recipient}.`,
      }).catch(() => undefined);
    }

    const full = await fetchFullRequest(userClient, id, req.employee?.role);
    res.json({ request: full || updated });
  });

  // Reopen a submitted/approved request to Draft (resets approvals & releases reservations)
  app.post('/api/requests/:id/reopen', requireActiveEmployee, async (req: AuthenticatedWorkflowRequest, res: Response) => {
    const id = String(req.params.id || '');
    const reason = typeof req.body?.reason === 'string' ? req.body.reason.trim().slice(0, 240) : '';
    if (!UUID_REGEX.test(id)) {
      res.status(400).json({ error: 'Invalid equipment request identifier.' });
      return;
    }

    const { data: updated, error } = await req.userClient!.rpc('reopen_equipment_request_for_edit', {
      p_request_id: id,
      p_reason: reason || 'Requester initiated modification; restarting approvals',
    });

    if (error || !updated) {
      res.status(400).json({ error: error?.message || 'Unable to reopen equipment request.' });
      return;
    }

    await dispatchConfiguredExternalNotifications({
      eventType: 'REQUEST_SUBMITTED',
      requestRef: updated.request_ref,
      title: `Request Reopened for Revision: ${updated.request_ref}`,
      summary: `${req.employee?.full_name || 'Requester'} reopened ${updated.request_ref} to Draft (${reason || 'modification'}). Prior reservations/approvals were reset.`,
    }).catch(() => undefined);

    const full = await fetchFullRequest(req.userClient!, id, req.employee?.role);
    res.json({ request: full || updated });
  });

  // Available inventory items matching a request's current-revision requested equipment types (Stock Controller only)
  app.get(
    '/api/requests/:id/available-stock',
    requireActiveEmployee,
    requireRole(['Stock Controller']),
    async (req: AuthenticatedWorkflowRequest, res: Response) => {
      const userClient = req.userClient!;
      const id = String(req.params.id || '');
      if (!UUID_REGEX.test(id)) {
        res.status(400).json({ error: 'Invalid equipment request identifier.' });
        return;
      }

      const { data: reqRow, error: reqErr } = await userClient
        .from('equipment_requests')
        .select('id, approval_revision')
        .eq('id', id)
        .maybeSingle();

      if (reqErr || !reqRow) {
        res.status(404).json({ error: 'Equipment request not found.' });
        return;
      }

      const { data: lines, error: lineErr } = await userClient
        .from('equipment_request_lines')
        .select('equipment_type_id')
        .eq('request_id', id)
        .eq('approval_revision', reqRow.approval_revision ?? 1);

      if (lineErr || !lines || lines.length === 0) {
        res.status(404).json({ error: 'Request lines not found.' });
        return;
      }

      const typeIds = lines.map((l) => l.equipment_type_id);
      const { data: items, error: itemErr } = await userClient
        .from('equipment_items')
        .select('*, category:equipment_categories(*), equipment_type:equipment_types(*)')
        .in('equipment_type_id', typeIds)
        .gt('available_quantity', 0)
        .neq('condition', 'Damaged')
        .not('status', 'in', '("Faulty","Under Maintenance")')
        .order('asset_id', { ascending: true });

      if (itemErr) {
        res.status(500).json({ error: 'Unable to load available stock records for allocation.' });
        return;
      }

      const eligibleItems = (items || []).filter((item) => {
        const catActive = item.category ? item.category.is_active !== false : true;
        const typeActive = item.equipment_type ? item.equipment_type.is_active !== false : true;
        if (!catActive || !typeActive) return false;
        if (item.tracking_mode === 'serialized') {
          return item.status === 'Available' && item.available_quantity === 1;
        }
        return item.available_quantity > 0;
      });

      res.json({ items: eligibleItems });
    }
  );

  // Stock Controller verification & atomic reservation
  app.post(
    '/api/requests/:id/stock-verify',
    requireActiveEmployee,
    requireRole(['Stock Controller']),
    async (req: AuthenticatedWorkflowRequest, res: Response) => {
      const userClient = req.userClient!;
      const id = String(req.params.id || '');
      const allocations = Array.isArray(req.body?.allocations) ? req.body.allocations : [];
      const notes = typeof req.body?.notes === 'string' ? req.body.notes.trim().slice(0, 400) : '';

      if (!UUID_REGEX.test(id)) {
        res.status(400).json({ error: 'Invalid equipment request identifier.' });
        return;
      }
      if (allocations.length === 0) {
        res.status(400).json({ error: 'Allocate specific serialized units or accessory quantities before verifying.' });
        return;
      }

      const { data: updated, error } = await userClient.rpc('stock_verify_equipment_request', {
        p_request_id: id,
        p_allocations: allocations,
        p_notes: notes,
      });

      if (error || !updated) {
        const isConflict = error?.message?.includes('Duplicate allocation blocked') || error?.message?.includes('Insufficient');
        res.status(isConflict ? 409 : 400).json({ error: error?.message || 'Unable to verify stock and reserve equipment.' });
        return;
      }

      await dispatchConfiguredExternalNotifications({
        eventType: 'STOCK_VERIFIED',
        requestRef: updated.request_ref,
        title: `Finance Approval Needed: ${updated.request_ref}`,
        summary: `Stock Controller ${updated.stock_verified_by_name} verified stock and reserved equipment for ${updated.client_or_recipient}.`,
      }).catch(() => undefined);

      const full = await fetchFullRequest(userClient, id, req.employee?.role);
      res.json({ request: full || updated });
    }
  );

  // Finance Manager sequential approval
  app.post(
    '/api/requests/:id/finance-approve',
    requireActiveEmployee,
    requireRole(['Finance Manager']),
    async (req: AuthenticatedWorkflowRequest, res: Response) => {
      const userClient = req.userClient!;
      const id = String(req.params.id || '');
      const notes = typeof req.body?.notes === 'string' ? req.body.notes.trim().slice(0, 400) : '';

      if (!UUID_REGEX.test(id)) {
        res.status(400).json({ error: 'Invalid equipment request identifier.' });
        return;
      }

      const { data: updated, error } = await userClient.rpc('finance_approve_equipment_request', {
        p_request_id: id,
        p_notes: notes,
      });

      if (error || !updated) {
        res.status(400).json({ error: error?.message || 'Unable to record Finance Manager approval.' });
        return;
      }

      await dispatchConfiguredExternalNotifications({
        eventType: 'FINANCE_APPROVED',
        requestRef: updated.request_ref,
        title: `MD Approval Needed: ${updated.request_ref}`,
        summary: `Finance Manager ${updated.finance_approved_by_name} approved ${updated.request_ref}. Ready for Managing Director final sign-off.`,
      }).catch(() => undefined);

      const full = await fetchFullRequest(userClient, id, req.employee?.role);
      res.json({ request: full || updated });
    }
  );

  // Managing Director sequential approval + Gate Pass generation
  app.post(
    '/api/requests/:id/md-approve',
    requireActiveEmployee,
    requireRole(['Managing Director']),
    async (req: AuthenticatedWorkflowRequest, res: Response) => {
      const userClient = req.userClient!;
      const id = String(req.params.id || '');
      const notes = typeof req.body?.notes === 'string' ? req.body.notes.trim().slice(0, 400) : '';

      if (!UUID_REGEX.test(id)) {
        res.status(400).json({ error: 'Invalid equipment request identifier.' });
        return;
      }

      const { data: result, error } = await userClient.rpc('md_approve_equipment_request', {
        p_request_id: id,
        p_notes: notes,
      });

      if (error || !result) {
        res.status(400).json({ error: error?.message || 'Unable to complete Managing Director approval.' });
        return;
      }

      const gatePass = result.gate_pass;
      const reqRow = result.request;
      await dispatchConfiguredExternalNotifications({
        eventType: 'MD_APPROVED_GATE_PASS',
        requestRef: reqRow?.request_ref || '',
        gatePassNumber: gatePass?.gate_pass_number || null,
        title: `Gate Pass Issued: ${gatePass?.gate_pass_number}`,
        summary: `MD approved ${reqRow?.request_ref}. Gate Pass ${gatePass?.gate_pass_number} is ready for Security Exit Verification.`,
      }).catch(() => undefined);

      const full = await fetchFullRequest(userClient, id, req.employee?.role);
      res.json({ request: full || reqRow, gate_pass: full?.gate_pass || gatePass });
    }
  );

  // Reject request (mandatory reason + automatic reservation release)
  app.post(
    '/api/requests/:id/reject',
    requireActiveEmployee,
    requireRole(['Stock Controller', 'Finance Manager', 'Managing Director', 'Security Officer']),
    async (req: AuthenticatedWorkflowRequest, res: Response) => {
      const userClient = req.userClient!;
      const id = String(req.params.id || '');
      const reason = typeof req.body?.reason === 'string' ? req.body.reason.trim().slice(0, 400) : '';

      if (!UUID_REGEX.test(id)) {
        res.status(400).json({ error: 'Invalid equipment request identifier.' });
        return;
      }
      if (reason.length < 3) {
        res.status(400).json({ error: 'A rejection reason (minimum 3 characters) is required.' });
        return;
      }

      const { data: updated, error } = await userClient.rpc('reject_equipment_request', {
        p_request_id: id,
        p_reason: reason,
      });

      if (error || !updated) {
        res.status(400).json({ error: error?.message || 'Unable to reject equipment request.' });
        return;
      }

      await dispatchConfiguredExternalNotifications({
        eventType: 'REQUEST_REJECTED',
        requestRef: updated.request_ref,
        title: `Request Rejected: ${updated.request_ref}`,
        summary: `Request ${updated.request_ref} rejected: ${reason}`,
      }).catch(() => undefined);

      const full = await fetchFullRequest(userClient, id, req.employee?.role);
      res.json({ request: full || updated });
    }
  );

  // Cancel request (Requester or Administrator + automatic reservation release)
  app.post('/api/requests/:id/cancel', requireActiveEmployee, async (req: AuthenticatedWorkflowRequest, res: Response) => {
    const userClient = req.userClient!;
    const id = String(req.params.id || '');
    const reason = typeof req.body?.reason === 'string' ? req.body.reason.trim().slice(0, 300) : '';

    if (!UUID_REGEX.test(id)) {
      res.status(400).json({ error: 'Invalid equipment request identifier.' });
      return;
    }

    const { data: updated, error } = await userClient.rpc('cancel_equipment_request', {
      p_request_id: id,
      p_reason: reason || 'Cancelled by requester',
    });

    if (error || !updated) {
      res.status(400).json({ error: error?.message || 'Unable to cancel equipment request.' });
      return;
    }

    await dispatchConfiguredExternalNotifications({
      eventType: 'REQUEST_CANCELLED',
      requestRef: updated.request_ref,
      title: `Request Cancelled: ${updated.request_ref}`,
      summary: `Request ${updated.request_ref} cancelled (${reason || 'Cancelled by requester'}). Reserved stock was released if applicable.`,
    }).catch(() => undefined);

    const full = await fetchFullRequest(userClient, id, req.employee?.role);
    res.json({ request: full || updated });
  });

  // List authorized Digital Gate Passes (including allocations & exit verification records)
  app.get('/api/gate-passes', requireActiveEmployee, async (req: AuthenticatedWorkflowRequest, res: Response) => {
    const userClient = req.userClient!;
    const statusFilter = typeof req.query.status === 'string' ? req.query.status.trim() : '';
    const search = typeof req.query.search === 'string' ? req.query.search.trim().slice(0, 80) : '';

    let query = userClient
      .from('digital_gate_passes')
      .select('*')
      .order('issued_at', { ascending: false });

    if (statusFilter && statusFilter !== 'ALL' && ['Active', 'Used', 'Voided'].includes(statusFilter)) {
      query = query.eq('status', statusFilter);
    }

    if (search) {
      const escaped = sanitizeSearchTerm(search);
      if (escaped) {
        query = query.or(
          `gate_pass_number.ilike.%${escaped}%,request_ref.ilike.%${escaped}%,client_or_recipient.ilike.%${escaped}%,requester_name.ilike.%${escaped}%,delivery_site.ilike.%${escaped}%`
        );
      }
    }

    const { data: passes, error } = await query;
    if (error) {
      if (isMissingPhase2bSchema(error)) {
        res.json({ gatePasses: [], migrationRequired: true });
        return;
      }
      res.status(500).json({ error: 'Unable to load digital gate passes.' });
      return;
    }

    const passList = passes || [];
    if (passList.length === 0) {
      res.json({ gatePasses: [] });
      return;
    }

    const requestIds = [...new Set(passList.map((p) => p.request_id))];
    const passIds = passList.map((p) => p.id);
    const actorRole = req.employee?.role;
    const canReadFullCollectorId = actorRole === 'Security Officer' || actorRole === 'Administrator';

    const [{ data: allocs }, { data: verifications }, fullIdsRes] = await Promise.all([
      userClient.from('equipment_request_allocations').select('*').in('request_id', requestIds),
      userClient.from('gate_pass_verifications').select('*').in('gate_pass_id', passIds),
      canReadFullCollectorId
        ? userClient
            .from('security_collector_id_records')
            .select('gate_pass_id, collector_id_number')
            .in('gate_pass_id', passIds)
        : Promise.resolve({ data: null }),
    ]);

    const allocsByReq = new Map<string, typeof allocs>();
    for (const a of allocs || []) {
      const arr = allocsByReq.get(a.request_id) || [];
      arr.push(a);
      allocsByReq.set(a.request_id, arr);
    }
    const fullIdByPass = new Map(
      (fullIdsRes?.data || []).map((r: { gate_pass_id: string; collector_id_number: string }) => [
        r.gate_pass_id,
        r.collector_id_number,
      ])
    );
    const verByPass = new Map(
      (verifications || []).map((v) => [
        v.gate_pass_id,
        canReadFullCollectorId && fullIdByPass.has(v.gate_pass_id)
          ? { ...v, collector_id_number: fullIdByPass.get(v.gate_pass_id)! }
          : v,
      ])
    );

    const enriched = passList.map((gp) => ({
      ...gp,
      allocations: (allocsByReq.get(gp.request_id) || []).filter(
        (a) => (a.approval_revision ?? gp.approval_revision) === gp.approval_revision
      ),
      verification: verByPass.get(gp.id) || null,
    }));

    res.json({ gatePasses: enriched });
  });

  // Authenticated QR Verification Lookup (never exposes data unauthenticated & never releases equipment on scan)
  app.get('/api/gate-passes/verify-lookup', requireActiveEmployee, async (req: AuthenticatedWorkflowRequest, res: Response) => {
    const userClient = req.userClient!;
    const actorRole = req.employee?.role;
    const canReadFullCollectorId = actorRole === 'Security Officer' || actorRole === 'Administrator';
    let rawToken = typeof req.query.token === 'string' ? req.query.token.trim() : '';

    if (rawToken.startsWith('TCEMS-GP:')) {
      rawToken = rawToken.slice('TCEMS-GP:'.length).trim();
    } else if (rawToken.includes('gatePassToken=')) {
      try {
        const u = new URL(rawToken);
        rawToken = u.searchParams.get('gatePassToken') || rawToken;
      } catch {
        // fallback to rawToken
      }
    }

    if (!TOKEN_LOOKUP_REGEX.test(rawToken)) {
      res.status(400).json({
        error: 'Valid QR verification token or Gate Pass number (letters, digits, hyphens, underscores only) is required.',
      });
      return;
    }

    const byTokenRes = await userClient
      .from('digital_gate_passes')
      .select('*')
      .eq('qr_verification_token', rawToken)
      .maybeSingle();

    const gpRes =
      byTokenRes.data || byTokenRes.error
        ? byTokenRes
        : await userClient
            .from('digital_gate_passes')
            .select('*')
            .eq('gate_pass_number', rawToken.toUpperCase())
            .maybeSingle();

    const { data: gp, error } = gpRes;

    if (error || !gp) {
      res.status(404).json({ error: 'Gate pass not found or you are not authorized to inspect it.' });
      return;
    }

    const [{ data: allocs }, { data: verification }, fullIdRes] = await Promise.all([
      userClient.from('equipment_request_allocations').select('*').eq('request_id', gp.request_id),
      userClient.from('gate_pass_verifications').select('*').eq('gate_pass_id', gp.id).maybeSingle(),
      canReadFullCollectorId
        ? userClient
            .from('security_collector_id_records')
            .select('collector_id_number')
            .eq('gate_pass_id', gp.id)
            .maybeSingle()
        : Promise.resolve({ data: null }),
    ]);

    const enrichedVerification = verification
      ? {
          ...verification,
          collector_id_number:
            canReadFullCollectorId && fullIdRes?.data?.collector_id_number
              ? fullIdRes.data.collector_id_number
              : verification.collector_id_number,
        }
      : null;

    res.json({
      gatePass: {
        ...gp,
        allocations: (allocs || []).filter(
          (a) => (a.approval_revision ?? gp.approval_revision) === gp.approval_revision
        ),
        verification: enrichedVerification,
      },
    });
  });

  // Security Officer Exit Verification & Atomic Reserved -> Released transition
  app.post(
    '/api/gate-passes/:id/verify-exit',
    requireActiveEmployee,
    requireRole(['Security Officer']),
    async (req: AuthenticatedWorkflowRequest, res: Response) => {
      const userClient = req.userClient!;
      const id = String(req.params.id || '');
      const collectorName = typeof req.body?.collector_name === 'string' ? req.body.collector_name.trim() : '';
      const collectorIdNumber = typeof req.body?.collector_id_number === 'string' ? req.body.collector_id_number.trim() : '';
      const vehicleRegistration = typeof req.body?.vehicle_registration === 'string' ? req.body.vehicle_registration.trim() : '';
      const verifiedAllocations = Array.isArray(req.body?.verified_allocations) ? req.body.verified_allocations : [];
      const collectorConfirmed = Boolean(req.body?.collector_confirmed);
      const securityConfirmed = Boolean(req.body?.security_confirmed);
      const notes = typeof req.body?.notes === 'string' ? req.body.notes.trim().slice(0, 400) : '';

      if (!UUID_REGEX.test(id)) {
        res.status(400).json({ error: 'Invalid gate pass identifier.' });
        return;
      }
      if (collectorName.length < 2 || collectorIdNumber.length < 2 || vehicleRegistration.length < 2) {
        res.status(400).json({ error: 'Collector name, ID/employee number, and vehicle registration are required.' });
        return;
      }
      if (!collectorConfirmed || !securityConfirmed) {
        res.status(400).json({ error: 'Both collector confirmation and Security Officer confirmation are required.' });
        return;
      }

      const { data: result, error } = await userClient.rpc('verify_gate_pass_exit', {
        p_gate_pass_id: id,
        p_collector_name: collectorName,
        p_collector_id_number: collectorIdNumber,
        p_vehicle_registration: vehicleRegistration,
        p_verified_allocations: verifiedAllocations,
        p_collector_confirmed: collectorConfirmed,
        p_security_confirmed: securityConfirmed,
        p_notes: notes,
      });

      if (error || !result) {
        const isDuplicate = error?.message?.includes('Duplicate');
        res.status(isDuplicate ? 409 : 400).json({ error: error?.message || 'Unable to complete Security exit verification.' });
        return;
      }

      await dispatchConfiguredExternalNotifications({
        eventType: 'EQUIPMENT_RELEASED',
        requestRef: result.request?.request_ref || '',
        gatePassNumber: result.gate_pass?.gate_pass_number || null,
        title: `Equipment Released: ${result.gate_pass?.gate_pass_number}`,
        summary: `Security Officer cleared ${result.gate_pass?.gate_pass_number} for ${collectorName} (${vehicleRegistration.toUpperCase()}).`,
      }).catch(() => undefined);

      const full = result.request?.id ? await fetchFullRequest(userClient, result.request.id, req.employee?.role) : null;
      res.json({
        request: full || result.request,
        gate_pass: full?.gate_pass || result.gate_pass,
      });
    }
  );

  // Persistent In-App Notifications & External Channel Readiness Status
  app.get('/api/notifications', requireActiveEmployee, async (req: AuthenticatedWorkflowRequest, res: Response) => {
    const userClient = req.userClient!;
    const actor = req.employee!;

    const { data, error } = await userClient
      .from('notifications')
      .select('*')
      .eq('recipient_id', actor.id)
      .order('created_at', { ascending: false })
      .limit(50);

    if (error) {
      if (isMissingPhase2bSchema(error)) {
        res.json({
          notifications: [],
          unreadCount: 0,
          integrations: actor.role === 'Administrator' ? getNotificationIntegrationStatus() : null,
          migrationRequired: true,
        });
        return;
      }
      res.status(500).json({ error: 'Unable to load notifications.' });
      return;
    }

    const list = data || [];
    const unreadCount = list.filter((n) => !n.is_read).length;

    res.json({
      notifications: list,
      unreadCount,
      integrations: actor.role === 'Administrator' ? getNotificationIntegrationStatus() : null,
    });
  });

  app.post('/api/notifications/:id/read', requireActiveEmployee, async (req: AuthenticatedWorkflowRequest, res: Response) => {
    const userClient = req.userClient!;
    const actor = req.employee!;
    const id = String(req.params.id || '');
    if (!UUID_REGEX.test(id)) {
      res.status(400).json({ error: 'Invalid notification identifier.' });
      return;
    }

    const { data: updated, error } = await userClient
      .from('notifications')
      .update({ is_read: true, read_at: new Date().toISOString() })
      .eq('id', id)
      .eq('recipient_id', actor.id)
      .select('*')
      .single();

    if (error || !updated) {
      res.status(400).json({ error: error?.message || 'Unable to mark notification as read.' });
      return;
    }

    res.json({ notification: updated });
  });

  app.post('/api/notifications/read-all', requireActiveEmployee, async (req: AuthenticatedWorkflowRequest, res: Response) => {
    const userClient = req.userClient!;
    const actor = req.employee!;

    const { error } = await userClient
      .from('notifications')
      .update({ is_read: true, read_at: new Date().toISOString() })
      .eq('recipient_id', actor.id)
      .eq('is_read', false);

    if (error) {
      res.status(400).json({ error: error.message || 'Unable to mark notifications as read.' });
      return;
    }

    res.json({ ok: true });
  });
}
