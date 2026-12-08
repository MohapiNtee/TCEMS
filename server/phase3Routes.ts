import type { Express, NextFunction, Request, Response } from 'express';
import type { SupabaseClient } from '@supabase/supabase-js';
import {
  EQUIPMENT_CONDITIONS,
  EQUIPMENT_RETURN_STATUSES,
  INSTALLATION_OUTCOMES,
  RETURN_DISCREPANCY_DISPOSITIONS,
  type Employee,
  type EquipmentReturnStatus,
  type TcemsRole,
} from '../src/types/tcems.ts';
import { dispatchConfiguredExternalNotifications } from './notifications.ts';

const UUID_REGEX = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const DATE_REGEX = /^\d{4}-\d{2}-\d{2}$/;

function sanitizeSearchTerm(raw: string): string {
  return raw.replace(/[.,()'"\\*%_]/g, '').replace(/\s+/g, ' ').trim();
}

export interface AuthenticatedPhase3Request extends Request {
  employee?: Employee;
  accessToken?: string;
  userClient?: SupabaseClient;
}

interface Phase3RouteDeps {
  requireActiveEmployee: (req: AuthenticatedPhase3Request, res: Response, next: NextFunction) => void;
  requireRole: (roles: TcemsRole[]) => (req: AuthenticatedPhase3Request, res: Response, next: NextFunction) => void;
}

function isMissingPhase3Schema(error: { code?: string; message?: string } | null | undefined): boolean {
  if (!error) return false;
  return (
    error.code === '42P01' ||
    error.code === '42883' ||
    error.code === 'PGRST205' ||
    Boolean(error.message?.includes('does not exist')) ||
    Boolean(error.message?.includes('Could not find the function'))
  );
}

function getReturnQueueStatusForRole(role: TcemsRole): EquipmentReturnStatus | null {
  switch (role) {
    case 'Security Officer':
      return 'Awaiting Security Entry';
    case 'Stock Controller':
      return 'Awaiting Stock Confirmation';
    default:
      return null;
  }
}

async function fetchFullReturn(userClient: SupabaseClient, id: string, actorRole?: TcemsRole) {
  const canReadFullId = actorRole === 'Security Officer' || actorRole === 'Administrator';
  const [{ data: retRow, error: retErr }, { data: items }, { data: verification }, { data: discrepancies }, fullIdRes] =
    await Promise.all([
      userClient.from('equipment_returns').select('*').eq('id', id).maybeSingle(),
      userClient.from('equipment_return_items').select('*').eq('return_id', id).order('created_at', { ascending: true }),
      userClient.from('return_security_verifications').select('*').eq('return_id', id).maybeSingle(),
      userClient.from('return_discrepancies').select('*').eq('return_id', id).order('created_at', { ascending: false }),
      canReadFullId
        ? userClient.from('return_security_id_records').select('returner_id_number').eq('return_id', id).maybeSingle()
        : Promise.resolve({ data: null }),
    ]);

  if (retErr || !retRow) return null;

  const enrichedVerification = verification
    ? {
        ...verification,
        returner_id_number:
          canReadFullId && fullIdRes?.data?.returner_id_number
            ? fullIdRes.data.returner_id_number
            : verification.returner_id_number,
      }
    : null;

  return {
    ...retRow,
    items: items || [],
    security_verification: enrichedVerification,
    discrepancies: discrepancies || [],
  };
}

async function fetchFullInstallation(userClient: SupabaseClient, id: string) {
  const [{ data: instRow, error: instErr }, { data: items }, { data: events }] = await Promise.all([
    userClient.from('equipment_installations').select('*').eq('id', id).maybeSingle(),
    userClient
      .from('equipment_installation_items')
      .select('*')
      .eq('installation_id', id)
      .order('created_at', { ascending: true }),
    userClient
      .from('equipment_installation_events')
      .select('*')
      .eq('installation_id', id)
      .order('created_at', { ascending: true }),
  ]);

  if (instErr || !instRow) return null;

  return {
    ...instRow,
    items: items || [],
    events: events || [],
  };
}

export function registerPhase3Routes(app: Express, deps: Phase3RouteDeps) {
  const { requireActiveEmployee, requireRole } = deps;

  // Eligible Released / Installed allocations for Return Initiation & Installation Close-out
  app.get('/api/returns/eligible', requireActiveEmployee, async (req: AuthenticatedPhase3Request, res: Response) => {
    const { data, error } = await req.userClient!.rpc('get_phase3_eligible_allocations');

    if (error) {
      if (isMissingPhase3Schema(error)) {
        res.json({ allocations: [], migrationRequired: true });
        return;
      }
      res.status(500).json({ error: error.message || 'Unable to load eligible equipment allocations.' });
      return;
    }

    res.json({
      allocations: Array.isArray(data) ? data : [],
      migrationRequired: false,
    });
  });

  // List Equipment Returns with optional status / scope / search filters
  app.get('/api/returns', requireActiveEmployee, async (req: AuthenticatedPhase3Request, res: Response) => {
    const userClient = req.userClient!;
    const actor = req.employee!;
    const statusFilter = typeof req.query.status === 'string' ? req.query.status.trim() : '';
    const scope = typeof req.query.scope === 'string' ? req.query.scope.trim() : 'all';
    const search = typeof req.query.search === 'string' ? req.query.search.trim().slice(0, 80) : '';

    let query = userClient
      .from('equipment_returns')
      .select('*, items:equipment_return_items(*)')
      .order('initiated_at', { ascending: false });

    if (scope === 'mine') {
      query = query.or(`original_requester_id.eq.${actor.id},initiated_by.eq.${actor.id}`);
    } else if (scope === 'queue') {
      const queueStatus = getReturnQueueStatusForRole(actor.role);
      if (!queueStatus) {
        res.json({ returns: [], migrationRequired: false });
        return;
      }
      query = query.eq('status', queueStatus);
    }

    if (statusFilter && statusFilter !== 'ALL' && (EQUIPMENT_RETURN_STATUSES as readonly string[]).includes(statusFilter)) {
      query = query.eq('status', statusFilter);
    }

    if (search) {
      const escaped = sanitizeSearchTerm(search);
      if (escaped) {
        query = query.or(
          `return_ref.ilike.%${escaped}%,request_ref.ilike.%${escaped}%,gate_pass_number.ilike.%${escaped}%,client_or_recipient.ilike.%${escaped}%,returner_name.ilike.%${escaped}%,deployment_site.ilike.%${escaped}%`
        );
      }
    }

    const { data: returns, error } = await query;
    if (error) {
      if (isMissingPhase3Schema(error)) {
        res.json({ returns: [], migrationRequired: true });
        return;
      }
      res.status(500).json({ error: 'Unable to load equipment returns.' });
      return;
    }

    const list = returns || [];
    if (list.length === 0) {
      res.json({ returns: [], migrationRequired: false });
      return;
    }

    const returnIds = list.map((r) => r.id);
    const canReadFullId = actor.role === 'Security Officer' || actor.role === 'Administrator';

    const [{ data: verifications }, { data: discrepancies }, fullIdsRes] = await Promise.all([
      userClient.from('return_security_verifications').select('*').in('return_id', returnIds),
      userClient.from('return_discrepancies').select('*').in('return_id', returnIds).order('created_at', { ascending: false }),
      canReadFullId
        ? userClient.from('return_security_id_records').select('return_id, returner_id_number').in('return_id', returnIds)
        : Promise.resolve({ data: null }),
    ]);

    const fullIdByReturn = new Map(
      (fullIdsRes?.data || []).map((row: { return_id: string; returner_id_number: string }) => [
        row.return_id,
        row.returner_id_number,
      ])
    );
    const verByReturn = new Map(
      (verifications || []).map((v) => [
        v.return_id,
        canReadFullId && fullIdByReturn.has(v.return_id)
          ? { ...v, returner_id_number: fullIdByReturn.get(v.return_id)! }
          : v,
      ])
    );
    const discByReturn = new Map<string, typeof discrepancies>();
    for (const disc of discrepancies || []) {
      const existing = discByReturn.get(disc.return_id) || [];
      existing.push(disc);
      discByReturn.set(disc.return_id, existing);
    }

    res.json({
      returns: list.map((r) => ({
        ...r,
        items: Array.isArray(r.items) ? r.items : [],
        security_verification: verByReturn.get(r.id) || null,
        discrepancies: discByReturn.get(r.id) || [],
      })),
      migrationRequired: false,
    });
  });

  // Get Single Equipment Return Details
  app.get('/api/returns/:id', requireActiveEmployee, async (req: AuthenticatedPhase3Request, res: Response) => {
    const id = String(req.params.id || '');
    if (!UUID_REGEX.test(id)) {
      res.status(400).json({ error: 'Invalid equipment return identifier.' });
      return;
    }

    const full = await fetchFullReturn(req.userClient!, id, req.employee?.role);
    if (!full) {
      res.status(404).json({ error: 'Equipment return not found or not accessible.' });
      return;
    }

    res.json({ returnRecord: full });
  });

  // Initiate Equipment Return (Original Requester OR Authorized Technician)
  app.post('/api/returns', requireActiveEmployee, async (req: AuthenticatedPhase3Request, res: Response) => {
    const userClient = req.userClient!;
    const requestId = typeof req.body?.request_id === 'string' ? req.body.request_id.trim() : '';
    const returnReason = typeof req.body?.return_reason === 'string' ? req.body.return_reason.trim().slice(0, 400) : '';
    const returnerName = typeof req.body?.returner_name === 'string' ? req.body.returner_name.trim().slice(0, 120) : '';
    const returnerContact = typeof req.body?.returner_contact === 'string' ? req.body.returner_contact.trim().slice(0, 80) : '';
    const remarks = typeof req.body?.remarks === 'string' ? req.body.remarks.trim().slice(0, 500) : '';
    const rawItems = Array.isArray(req.body?.items) ? req.body.items : [];

    if (!UUID_REGEX.test(requestId)) {
      res.status(400).json({ error: 'Valid original equipment request identifier is required.' });
      return;
    }
    if (returnReason.length < 3) {
      res.status(400).json({ error: 'Return reason is required (minimum 3 characters).' });
      return;
    }
    if (returnerName.length < 2) {
      res.status(400).json({ error: 'Returner name is required.' });
      return;
    }
    if (rawItems.length === 0) {
      res.status(400).json({ error: 'Select at least one equipment item and return quantity.' });
      return;
    }

    const normalizedItems: Array<{
      allocation_id: string;
      source_state: 'Released' | 'Installed';
      returned_quantity: number;
      reported_condition: string;
      item_remarks: string;
    }> = [];

    for (const item of rawItems) {
      const allocId = typeof item?.allocation_id === 'string' ? item.allocation_id.trim() : '';
      const sourceState = item?.source_state === 'Installed' ? 'Installed' : item?.source_state === 'Released' ? 'Released' : null;
      const qty = Number(item?.returned_quantity);
      const cond = item?.reported_condition;
      const itemRemarks = typeof item?.item_remarks === 'string' ? item.item_remarks.trim().slice(0, 300) : '';

      if (!UUID_REGEX.test(allocId)) {
        res.status(400).json({ error: 'Each returned item must reference a valid allocation_id.' });
        return;
      }
      if (!sourceState) {
        res.status(400).json({ error: 'Return item source_state must be Released or Installed.' });
        return;
      }
      if (!Number.isInteger(qty) || qty < 1) {
        res.status(400).json({ error: 'Returned quantity must be a positive integer.' });
        return;
      }
      if (!EQUIPMENT_CONDITIONS.includes(cond)) {
        res.status(400).json({ error: 'Valid reported equipment condition is required for every item.' });
        return;
      }

      normalizedItems.push({
        allocation_id: allocId,
        source_state: sourceState,
        returned_quantity: qty,
        reported_condition: cond,
        item_remarks: itemRemarks,
      });
    }

    const { data: created, error } = await userClient.rpc('initiate_equipment_return', {
      p_request_id: requestId,
      p_return_reason: returnReason,
      p_returner_name: returnerName,
      p_returner_contact: returnerContact,
      p_remarks: remarks,
      p_items: normalizedItems,
    });

    if (error || !created) {
      const isConflict =
        error?.message?.includes('Duplicate') ||
        error?.message?.includes('over-quantity') ||
        error?.message?.includes('Return blocked');
      res.status(isConflict ? 409 : 400).json({ error: error?.message || 'Unable to initiate equipment return.' });
      return;
    }

    await dispatchConfiguredExternalNotifications({
      eventType: 'RETURN_INITIATED',
      requestRef: created.request_ref,
      gatePassNumber: created.gate_pass_number,
      title: `Incoming Equipment Return: ${created.return_ref}`,
      summary: `${created.initiated_by_name} initiated return ${created.return_ref} for ${created.client_or_recipient}. Awaiting Security gate entry verification.`,
    }).catch(() => undefined);

    const full = await fetchFullReturn(userClient, created.id, req.employee?.role);
    res.status(201).json({ returnRecord: full || created });
  });

  // Security Officer Entry Verification (Awaiting Security Entry -> Awaiting Stock Confirmation)
  app.post(
    '/api/returns/:id/security-verify',
    requireActiveEmployee,
    requireRole(['Security Officer']),
    async (req: AuthenticatedPhase3Request, res: Response) => {
      const userClient = req.userClient!;
      const id = String(req.params.id || '');
      const returnerName = typeof req.body?.returner_name === 'string' ? req.body.returner_name.trim().slice(0, 120) : '';
      const returnerIdNumber = typeof req.body?.returner_id_number === 'string' ? req.body.returner_id_number.trim().slice(0, 64) : '';
      const vehicleReg = typeof req.body?.vehicle_registration === 'string' ? req.body.vehicle_registration.trim().slice(0, 40) : '';
      const rawConfirmed = req.body?.security_confirmed;
      const inspectionRemarks = typeof req.body?.inspection_remarks === 'string' ? req.body.inspection_remarks.trim().slice(0, 400) : '';
      const rawVerifiedItems = Array.isArray(req.body?.verified_items) ? req.body.verified_items : [];

      if (!UUID_REGEX.test(id)) {
        res.status(400).json({ error: 'Invalid equipment return identifier.' });
        return;
      }
      if (returnerName.length < 2 || returnerIdNumber.length < 2 || vehicleReg.length < 2) {
        res.status(400).json({ error: 'Returner name, employee/national ID number, and vehicle registration are required.' });
        return;
      }
      if (rawConfirmed !== true) {
        res.status(400).json({ error: 'Explicit boolean Security Officer confirmation (true) is required.' });
        return;
      }
      if (rawVerifiedItems.length === 0) {
        res.status(400).json({ error: 'Verify physical count and serials for all returned equipment items.' });
        return;
      }

      const normalizedVerifiedItems: Array<{
        return_item_id: string;
        received_quantity: number;
        physical_verified: boolean;
        serial_verified: boolean;
        item_notes: string;
      }> = [];

      for (const item of rawVerifiedItems) {
        const itemId = typeof item?.return_item_id === 'string' ? item.return_item_id.trim() : '';
        const receivedQty = item?.received_quantity;
        const physicalVerified = item?.physical_verified;
        const serialVerified = item?.serial_verified;
        const itemNotes = typeof item?.item_notes === 'string' ? item.item_notes.trim().slice(0, 300) : '';

        if (!UUID_REGEX.test(itemId)) {
          res.status(400).json({ error: 'Each verified return item requires a valid return_item_id.' });
          return;
        }
        if (typeof receivedQty !== 'number' || !Number.isInteger(receivedQty) || receivedQty < 0) {
          res.status(400).json({ error: 'Received quantity must be an explicit non-negative integer.' });
          return;
        }
        if (typeof physicalVerified !== 'boolean' || physicalVerified !== true) {
          res.status(400).json({ error: 'Explicit boolean physical_verified = true confirmation is required for every item.' });
          return;
        }
        if (typeof serialVerified !== 'boolean') {
          res.status(400).json({ error: 'Explicit boolean serial_verified confirmation is required for every item.' });
          return;
        }

        normalizedVerifiedItems.push({
          return_item_id: itemId,
          received_quantity: receivedQty,
          physical_verified: physicalVerified,
          serial_verified: serialVerified,
          item_notes: itemNotes,
        });
      }

      const { data: result, error } = await userClient.rpc('verify_equipment_return_security', {
        p_return_id: id,
        p_returner_name: returnerName,
        p_returner_id_number: returnerIdNumber,
        p_vehicle_registration: vehicleReg,
        p_verified_items: normalizedVerifiedItems,
        p_security_confirmed: true,
        p_inspection_remarks: inspectionRemarks,
      });

      if (error || !result) {
        const isConflict = error?.message?.includes('Duplicate');
        res.status(isConflict ? 409 : 400).json({ error: error?.message || 'Unable to verify equipment return at security gate.' });
        return;
      }

      const retRow = result.return;
      await dispatchConfiguredExternalNotifications({
        eventType: 'RETURN_SECURITY_VERIFIED',
        requestRef: retRow?.request_ref || '',
        gatePassNumber: retRow?.gate_pass_number || null,
        title: `Return Verified at Gate: ${retRow?.return_ref}`,
        summary: `Security verified ${retRow?.return_ref} (${vehicleReg.toUpperCase()}). Stock Controller confirmation required.`,
      }).catch(() => undefined);

      const full = await fetchFullReturn(userClient, id, req.employee?.role);
      res.json({ returnRecord: full || retRow, verification: full?.security_verification || result.verification });
    }
  );

  // Cancel Return Before Security Entry Verification (Initiator or Administrator only)
  app.post('/api/returns/:id/cancel', requireActiveEmployee, async (req: AuthenticatedPhase3Request, res: Response) => {
    const userClient = req.userClient!;
    const id = String(req.params.id || '');
    const reason = typeof req.body?.reason === 'string' ? req.body.reason.trim().slice(0, 400) : '';

    if (!UUID_REGEX.test(id)) {
      res.status(400).json({ error: 'Invalid equipment return identifier.' });
      return;
    }
    if (reason.length < 3) {
      res.status(400).json({ error: 'Cancellation reason is required (minimum 3 characters).' });
      return;
    }

    const { data: cancelled, error } = await userClient.rpc('cancel_equipment_return', {
      p_return_id: id,
      p_reason: reason,
    });

    if (error || !cancelled) {
      const isConflict = error?.message?.includes('blocked');
      const isDenied = error?.message?.includes('Permission denied');
      res.status(isDenied ? 403 : isConflict ? 409 : 400).json({
        error: error?.message || 'Unable to cancel equipment return.',
      });
      return;
    }

    await dispatchConfiguredExternalNotifications({
      eventType: 'RETURN_CANCELLED',
      requestRef: cancelled.request_ref,
      gatePassNumber: cancelled.gate_pass_number,
      title: `Return Cancelled: ${cancelled.return_ref}`,
      summary: `Return ${cancelled.return_ref} was cancelled prior to gate entry: ${reason}`,
    }).catch(() => undefined);

    const full = await fetchFullReturn(userClient, id, req.employee?.role);
    res.json({ returnRecord: full || cancelled });
  });

  // Resolve Open Warehouse Return Discrepancy (Stock Controller OR Administrator only)
  app.post(
    '/api/returns/discrepancies/:id/resolve',
    requireActiveEmployee,
    requireRole(['Stock Controller', 'Administrator']),
    async (req: AuthenticatedPhase3Request, res: Response) => {
      const userClient = req.userClient!;
      const id = String(req.params.id || '');
      const disposition = typeof req.body?.disposition === 'string' ? req.body.disposition.trim() : '';
      const resolutionNotes = typeof req.body?.resolution_notes === 'string' ? req.body.resolution_notes.trim().slice(0, 500) : '';
      const actualCondition =
        typeof req.body?.actual_condition === 'string' && req.body.actual_condition.trim()
          ? req.body.actual_condition.trim()
          : null;
      const storageLocation =
        typeof req.body?.storage_location === 'string' && req.body.storage_location.trim()
          ? req.body.storage_location.trim().slice(0, 140)
          : null;

      if (!UUID_REGEX.test(id)) {
        res.status(400).json({ error: 'Invalid discrepancy identifier.' });
        return;
      }
      if (disposition === 'Confirmed Lost / Written Off') {
        res.status(400).json({
          error:
            'Permanent equipment write-off is disabled pending an authorized T-Connect write-off policy. Discrepancy equipment must remain Open in reconciliation until recovered.',
        });
        return;
      }
      if (!(RETURN_DISCREPANCY_DISPOSITIONS as readonly string[]).includes(disposition)) {
        res.status(400).json({ error: 'Valid discrepancy recovery disposition is required.' });
        return;
      }
      if (resolutionNotes.length < 3) {
        res.status(400).json({ error: 'Resolution notes are required (minimum 3 characters).' });
        return;
      }
      if (!actualCondition || !(EQUIPMENT_CONDITIONS as readonly string[]).includes(actualCondition)) {
        res.status(400).json({ error: 'Actual inspected condition is required when recovering equipment.' });
        return;
      }
      if (!storageLocation || storageLocation.length < 2) {
        res.status(400).json({ error: 'Warehouse storage location is required when recovering equipment.' });
        return;
      }
      if (disposition === 'Recovered to Available' && actualCondition === 'Damaged') {
        res.status(400).json({ error: 'Damaged equipment cannot be recovered to Available stock.' });
        return;
      }

      const { data: resolved, error } = await userClient.rpc('resolve_return_discrepancy', {
        p_discrepancy_id: id,
        p_disposition: disposition,
        p_resolution_notes: resolutionNotes,
        p_actual_condition: actualCondition,
        p_storage_location: storageLocation,
      });

      if (error || !resolved) {
        const isConflict = error?.message?.includes('already resolved') || error?.message?.includes('Damaged');
        res.status(isConflict ? 409 : 400).json({ error: error?.message || 'Unable to resolve return discrepancy.' });
        return;
      }

      await dispatchConfiguredExternalNotifications({
        eventType: 'RETURN_DISCREPANCY_RESOLVED',
        requestRef: '',
        gatePassNumber: null,
        title: `Return Discrepancy Resolved: ${resolved.discrepancy_ref}`,
        summary: `Discrepancy ${resolved.discrepancy_ref} (${resolved.asset_id}) resolved as ${disposition}.`,
      }).catch(() => undefined);

      res.json({ discrepancy: resolved });
    }
  );

  // Stock Controller Receipt Confirmation & Condition Classification
  // Finance Manager and Managing Director CANNOT call this endpoint.
  app.post(
    '/api/returns/:id/stock-confirm',
    requireActiveEmployee,
    requireRole(['Stock Controller']),
    async (req: AuthenticatedPhase3Request, res: Response) => {
      const userClient = req.userClient!;
      const id = String(req.params.id || '');
      const confirmedItems = Array.isArray(req.body?.confirmed_items) ? req.body.confirmed_items : [];
      const inspectionNotes = typeof req.body?.inspection_notes === 'string' ? req.body.inspection_notes.trim().slice(0, 500) : '';

      if (!UUID_REGEX.test(id)) {
        res.status(400).json({ error: 'Invalid equipment return identifier.' });
        return;
      }
      if (confirmedItems.length === 0) {
        res.status(400).json({ error: 'Classify received equipment quantities, condition, and storage location.' });
        return;
      }

      const normalizedItems: Array<Record<string, unknown>> = [];
      for (const item of confirmedItems) {
        const itemId = typeof item?.return_item_id === 'string' ? item.return_item_id.trim() : '';
        const availQty = Number(item?.available_qty ?? 0);
        const maintQty = Number(item?.under_maintenance_qty ?? 0);
        const faultyQty = Number(item?.faulty_qty ?? 0);

        const fallbackCondition = typeof item?.actual_condition === 'string' ? item.actual_condition.trim() : '';
        const fallbackLocation = typeof item?.storage_location === 'string' ? item.storage_location.trim().slice(0, 140) : '';

        const availCondition =
          typeof item?.available_condition === 'string' && item.available_condition.trim()
            ? item.available_condition.trim()
            : fallbackCondition;
        const availLocation =
          typeof item?.available_location === 'string' && item.available_location.trim()
            ? item.available_location.trim().slice(0, 140)
            : fallbackLocation;

        const maintCondition =
          typeof item?.maintenance_condition === 'string' && item.maintenance_condition.trim()
            ? item.maintenance_condition.trim()
            : fallbackCondition;
        const maintLocation =
          typeof item?.maintenance_location === 'string' && item.maintenance_location.trim()
            ? item.maintenance_location.trim().slice(0, 140)
            : fallbackLocation;

        const faultyCondition =
          typeof item?.faulty_condition === 'string' && item.faulty_condition.trim()
            ? item.faulty_condition.trim()
            : fallbackCondition;
        const faultyLocation =
          typeof item?.faulty_location === 'string' && item.faulty_location.trim()
            ? item.faulty_location.trim().slice(0, 140)
            : fallbackLocation;

        if (!UUID_REGEX.test(itemId)) {
          res.status(400).json({ error: 'Each classification entry requires a valid return_item_id.' });
          return;
        }
        if (
          !Number.isInteger(availQty) || availQty < 0 ||
          !Number.isInteger(maintQty) || maintQty < 0 ||
          !Number.isInteger(faultyQty) || faultyQty < 0
        ) {
          res.status(400).json({ error: 'Classification quantities must be non-negative integers.' });
          return;
        }

        if (availQty > 0) {
          if (!(EQUIPMENT_CONDITIONS as readonly string[]).includes(availCondition)) {
            res.status(400).json({ error: 'Actual inspected condition is required for Available stock.' });
            return;
          }
          if (availCondition === 'Damaged') {
            res.status(400).json({ error: 'Damaged equipment cannot be restored to Available stock. Classify as Faulty or Under Maintenance.' });
            return;
          }
          if (availLocation.length < 2) {
            res.status(400).json({ error: 'Warehouse storage location is required for Available stock.' });
            return;
          }
        }

        if (maintQty > 0) {
          if (!(EQUIPMENT_CONDITIONS as readonly string[]).includes(maintCondition)) {
            res.status(400).json({ error: 'Actual inspected condition is required for Under Maintenance stock.' });
            return;
          }
          if (maintLocation.length < 2) {
            res.status(400).json({ error: 'Warehouse storage location is required for Under Maintenance stock.' });
            return;
          }
        }

        if (faultyQty > 0) {
          if (!(EQUIPMENT_CONDITIONS as readonly string[]).includes(faultyCondition)) {
            res.status(400).json({ error: 'Actual inspected condition is required for Faulty stock.' });
            return;
          }
          if (faultyLocation.length < 2) {
            res.status(400).json({ error: 'Warehouse storage location is required for Faulty stock.' });
            return;
          }
        }

        const primaryCondition =
          availQty > 0
            ? availCondition
            : maintQty > 0
              ? maintCondition
              : faultyQty > 0
                ? faultyCondition
                : fallbackCondition;
        const primaryLocation =
          availQty > 0
            ? availLocation
            : maintQty > 0
              ? maintLocation
              : faultyQty > 0
                ? faultyLocation
                : fallbackLocation;

        if (!(EQUIPMENT_CONDITIONS as readonly string[]).includes(primaryCondition)) {
          res.status(400).json({ error: 'Actual inspected condition is required.' });
          return;
        }
        if (primaryLocation.length < 2) {
          res.status(400).json({ error: 'Warehouse storage location is required for all returned items.' });
          return;
        }

        normalizedItems.push({
          return_item_id: itemId,
          available_qty: availQty,
          under_maintenance_qty: maintQty,
          faulty_qty: faultyQty,
          actual_condition: primaryCondition,
          storage_location: primaryLocation,
          available_condition: availQty > 0 ? availCondition : null,
          available_location: availQty > 0 ? availLocation : null,
          maintenance_condition: maintQty > 0 ? maintCondition : null,
          maintenance_location: maintQty > 0 ? maintLocation : null,
          faulty_condition: faultyQty > 0 ? faultyCondition : null,
          faulty_location: faultyQty > 0 ? faultyLocation : null,
          discrepancy_notes: typeof item?.discrepancy_notes === 'string' ? item.discrepancy_notes.trim().slice(0, 500) : '',
          inspection_notes: typeof item?.inspection_notes === 'string' ? item.inspection_notes.trim().slice(0, 500) : '',
        });
      }

      const { data: updated, error } = await userClient.rpc('confirm_equipment_return_receipt', {
        p_return_id: id,
        p_confirmed_items: normalizedItems,
        p_inspection_notes: inspectionNotes,
      });

      if (error || !updated) {
        const isConflict = error?.message?.includes('Sequential') || error?.message?.includes('Damaged');
        res.status(isConflict ? 409 : 400).json({ error: error?.message || 'Unable to confirm return receipt in inventory.' });
        return;
      }

      await dispatchConfiguredExternalNotifications({
        eventType: updated.has_discrepancy ? 'RETURN_DISCREPANCY' : 'RETURN_COMPLETED',
        requestRef: updated.request_ref,
        gatePassNumber: updated.gate_pass_number,
        title: `Return Completed: ${updated.return_ref}`,
        summary: `Stock Controller ${updated.stock_confirmed_by_name} confirmed ${updated.return_ref} (${updated.status}). Finance & MD notified.`,
      }).catch(() => undefined);

      const full = await fetchFullReturn(userClient, id, req.employee?.role);
      res.json({ returnRecord: full || updated });
    }
  );

  // List Equipment Installations
  app.get('/api/installations', requireActiveEmployee, async (req: AuthenticatedPhase3Request, res: Response) => {
    const userClient = req.userClient!;
    const actor = req.employee!;
    const outcomeFilter = typeof req.query.outcome === 'string' ? req.query.outcome.trim() : '';
    const scope = typeof req.query.scope === 'string' ? req.query.scope.trim() : 'all';
    const search = typeof req.query.search === 'string' ? req.query.search.trim().slice(0, 80) : '';

    let query = userClient
      .from('equipment_installations')
      .select('*, items:equipment_installation_items(*), events:equipment_installation_events(*)')
      .order('installed_at', { ascending: false });

    if (scope === 'mine') {
      query = query.eq('installer_id', actor.id);
    }

    if (outcomeFilter && outcomeFilter !== 'ALL' && (INSTALLATION_OUTCOMES as readonly string[]).includes(outcomeFilter)) {
      query = query.eq('outcome', outcomeFilter);
    }

    if (search) {
      const escaped = sanitizeSearchTerm(search);
      if (escaped) {
        query = query.or(
          `installation_ref.ilike.%${escaped}%,request_ref.ilike.%${escaped}%,gate_pass_number.ilike.%${escaped}%,client_or_recipient.ilike.%${escaped}%,actual_installation_location.ilike.%${escaped}%,installer_name.ilike.%${escaped}%`
        );
      }
    }

    const { data, error } = await query;
    if (error) {
      if (isMissingPhase3Schema(error)) {
        res.json({ installations: [], migrationRequired: true });
        return;
      }
      res.status(500).json({ error: 'Unable to load equipment installation records.' });
      return;
    }

    res.json({
      installations: (data || []).map((row) => ({
        ...row,
        items: Array.isArray(row.items) ? row.items : [],
        events: Array.isArray(row.events) ? row.events : [],
      })),
      migrationRequired: false,
    });
  });

  app.get('/api/installations/:id', requireActiveEmployee, async (req: AuthenticatedPhase3Request, res: Response) => {
    const id = String(req.params.id || '');
    if (!UUID_REGEX.test(id)) {
      res.status(400).json({ error: 'Invalid installation identifier.' });
      return;
    }

    const full = await fetchFullInstallation(req.userClient!, id);
    if (!full) {
      res.status(404).json({ error: 'Installation record not found or not accessible.' });
      return;
    }

    res.json({ installation: full });
  });

  // Record Installation & Activation Close-out (Technician only)
  app.post(
    '/api/installations',
    requireActiveEmployee,
    requireRole(['Technician']),
    async (req: AuthenticatedPhase3Request, res: Response) => {
      const userClient = req.userClient!;
      const requestId = typeof req.body?.request_id === 'string' ? req.body.request_id.trim() : '';
      const installationDate = typeof req.body?.installation_date === 'string' ? req.body.installation_date.trim() : '';
      const activationDate =
        typeof req.body?.activation_date === 'string' && req.body.activation_date.trim()
          ? req.body.activation_date.trim()
          : null;
      const actualLocation =
        typeof req.body?.actual_installation_location === 'string'
          ? req.body.actual_installation_location.trim().slice(0, 180)
          : '';
      const outcome = req.body?.outcome;
      const technicalRemarks =
        typeof req.body?.technical_remarks === 'string' ? req.body.technical_remarks.trim().slice(0, 600) : '';
      const installerConfirmed = req.body?.installer_confirmed === true;
      const rawItems = Array.isArray(req.body?.items) ? req.body.items : [];
      const todayIso = new Date().toISOString().slice(0, 10);

      if (!UUID_REGEX.test(requestId)) {
        res.status(400).json({ error: 'Valid equipment request identifier is required.' });
        return;
      }
      if (!DATE_REGEX.test(installationDate)) {
        res.status(400).json({ error: 'Installation date (YYYY-MM-DD) is required.' });
        return;
      }
      if (installationDate > todayIso) {
        res.status(400).json({ error: 'Installation date cannot be in the future.' });
        return;
      }
      if (activationDate && !DATE_REGEX.test(activationDate)) {
        res.status(400).json({ error: 'Activation date must be in YYYY-MM-DD format.' });
        return;
      }
      if (activationDate && activationDate > todayIso) {
        res.status(400).json({ error: 'Activation date cannot be in the future.' });
        return;
      }
      if (activationDate && activationDate < installationDate) {
        res.status(400).json({ error: 'Activation date cannot be earlier than installation date.' });
        return;
      }
      if (actualLocation.length < 2) {
        res.status(400).json({ error: 'Actual installation location is required.' });
        return;
      }
      if (!INSTALLATION_OUTCOMES.includes(outcome)) {
        res.status(400).json({ error: 'Valid installation outcome is required.' });
        return;
      }
      if (outcome === 'Completed & Activated' && !activationDate) {
        res.status(400).json({ error: 'Activation date is required when outcome is Completed & Activated.' });
        return;
      }
      if (outcome === 'Installed - Pending Activation' && activationDate) {
        res.status(400).json({ error: 'Activation date must be omitted when outcome is Installed - Pending Activation.' });
        return;
      }
      if (!installerConfirmed) {
        res.status(400).json({ error: 'Digital installer confirmation is required.' });
        return;
      }
      if (rawItems.length === 0) {
        res.status(400).json({ error: 'Select at least one released equipment item to record installation.' });
        return;
      }

      const normalizedItems: Array<{ allocation_id: string; installed_quantity: number; item_notes: string }> = [];
      for (const item of rawItems) {
        const allocId = typeof item?.allocation_id === 'string' ? item.allocation_id.trim() : '';
        const qty = Number(item?.installed_quantity);
        const notes = typeof item?.item_notes === 'string' ? item.item_notes.trim().slice(0, 300) : '';
        if (!UUID_REGEX.test(allocId)) {
          res.status(400).json({ error: 'Each installation item requires a valid allocation_id.' });
          return;
        }
        if (!Number.isInteger(qty) || qty < 1) {
          res.status(400).json({ error: 'Installed quantity must be a positive integer.' });
          return;
        }
        normalizedItems.push({ allocation_id: allocId, installed_quantity: qty, item_notes: notes });
      }

      const { data: created, error } = await userClient.rpc('record_equipment_installation', {
        p_request_id: requestId,
        p_installation_date: installationDate,
        p_activation_date: activationDate,
        p_actual_installation_location: actualLocation,
        p_outcome: outcome,
        p_technical_remarks: technicalRemarks,
        p_installer_confirmed: installerConfirmed,
        p_items: normalizedItems,
      });

      if (error || !created) {
        const isConflict = error?.message?.includes('Overlapping') || error?.message?.includes('blocked');
        res.status(isConflict ? 409 : 400).json({ error: error?.message || 'Unable to record equipment installation close-out.' });
        return;
      }

      await dispatchConfiguredExternalNotifications({
        eventType: 'EQUIPMENT_INSTALLED',
        requestRef: created.request_ref,
        gatePassNumber: created.gate_pass_number,
        title: `Installation Recorded: ${created.installation_ref}`,
        summary: `Technician ${created.installer_name} recorded ${created.installation_ref} at ${created.actual_installation_location} (${created.outcome}).`,
      }).catch(() => undefined);

      const full = await fetchFullInstallation(userClient, created.id);
      res.status(201).json({ installation: full || created });
    }
  );

  // Technician Activation Confirmation (Installed - Pending Activation -> Completed & Activated)
  app.post(
    '/api/installations/:id/confirm-activation',
    requireActiveEmployee,
    requireRole(['Technician']),
    async (req: AuthenticatedPhase3Request, res: Response) => {
      const userClient = req.userClient!;
      const id = String(req.params.id || '');
      const activationDate = typeof req.body?.activation_date === 'string' ? req.body.activation_date.trim() : '';
      const activationRemarks =
        typeof req.body?.activation_remarks === 'string' ? req.body.activation_remarks.trim().slice(0, 500) : '';
      const todayIso = new Date().toISOString().slice(0, 10);

      if (!UUID_REGEX.test(id)) {
        res.status(400).json({ error: 'Invalid installation identifier.' });
        return;
      }
      if (!DATE_REGEX.test(activationDate)) {
        res.status(400).json({ error: 'Activation date (YYYY-MM-DD) is required.' });
        return;
      }
      if (activationDate > todayIso) {
        res.status(400).json({ error: 'Activation date cannot be in the future.' });
        return;
      }

      const { data: updated, error } = await userClient.rpc('confirm_installation_activation', {
        p_installation_id: id,
        p_activation_date: activationDate,
        p_activation_remarks: activationRemarks,
      });

      if (error || !updated) {
        const isConflict = error?.message?.includes('blocked');
        res.status(isConflict ? 409 : 400).json({ error: error?.message || 'Unable to confirm equipment activation.' });
        return;
      }

      await dispatchConfiguredExternalNotifications({
        eventType: 'EQUIPMENT_ACTIVATED',
        requestRef: updated.request_ref,
        gatePassNumber: updated.gate_pass_number,
        title: `Equipment Activated: ${updated.installation_ref}`,
        summary: `Technician ${updated.activation_confirmed_by_name || updated.installer_name} confirmed service activation for ${updated.installation_ref} (${updated.actual_installation_location}) effective ${activationDate}.`,
      }).catch(() => undefined);

      const full = await fetchFullInstallation(userClient, id);
      res.json({ installation: full || updated });
    }
  );

  // Outstanding & Overdue Equipment Overview
  app.get('/api/outstanding-equipment', requireActiveEmployee, async (req: AuthenticatedPhase3Request, res: Response) => {
    const userClient = req.userClient!;
    const shouldSync = req.query.sync === '1';

    if (shouldSync) {
      const { data: syncedCount } = await userClient.rpc('sync_overdue_return_notifications');
      const newlyAlerted = Number(syncedCount ?? 0);
      if (newlyAlerted > 0) {
        await dispatchConfiguredExternalNotifications({
          eventType: 'RETURN_OVERDUE',
          requestRef: 'OVERDUE-SYNC',
          title: `${newlyAlerted} Overdue Equipment Return Alert(s)`,
          summary: `${newlyAlerted} equipment allocation(s) passed expected return dates and triggered overdue notifications.`,
        }).catch(() => undefined);
      }
    }

    const { data, error } = await userClient.rpc('get_outstanding_equipment_overview');
    if (error) {
      if (isMissingPhase3Schema(error)) {
        res.json({
          migrationRequired: true,
          allocations: [],
          faultyAndMaintenanceItems: [],
          openDiscrepancies: [],
          openDiscrepanciesCount: 0,
          returnsAwaitingSecurityCount: 0,
          returnsAwaitingStockCount: 0,
        });
        return;
      }
      res.status(500).json({ error: error.message || 'Unable to load outstanding equipment overview.' });
      return;
    }

    res.json({
      migrationRequired: false,
      allocations: Array.isArray(data?.allocations) ? data.allocations : [],
      faultyAndMaintenanceItems: Array.isArray(data?.faultyAndMaintenanceItems) ? data.faultyAndMaintenanceItems : [],
      openDiscrepancies: Array.isArray(data?.openDiscrepancies) ? data.openDiscrepancies : [],
      openDiscrepanciesCount: Number(data?.openDiscrepanciesCount ?? 0),
      returnsAwaitingSecurityCount: Number(data?.returnsAwaitingSecurityCount ?? 0),
      returnsAwaitingStockCount: Number(data?.returnsAwaitingStockCount ?? 0),
    });
  });

  // Deduplicated Overdue Return Alert Sync
  app.post('/api/outstanding-equipment/sync-overdue', requireActiveEmployee, async (req: AuthenticatedPhase3Request, res: Response) => {
    const { data, error } = await req.userClient!.rpc('sync_overdue_return_notifications');
    if (error) {
      if (isMissingPhase3Schema(error)) {
        res.json({ newlyAlertedCount: 0, migrationRequired: true });
        return;
      }
      res.status(400).json({ error: error.message || 'Unable to synchronize overdue return notifications.' });
      return;
    }

    const newlyAlertedCount = Number(data ?? 0);
    if (newlyAlertedCount > 0) {
      await dispatchConfiguredExternalNotifications({
        eventType: 'RETURN_OVERDUE',
        requestRef: 'OVERDUE-SYNC',
        title: `${newlyAlertedCount} Overdue Equipment Return Alert(s)`,
        summary: `${newlyAlertedCount} overdue equipment return alert(s) were generated during scheduled/manual custody reconciliation.`,
      }).catch(() => undefined);
    }

    res.json({ newlyAlertedCount, migrationRequired: false });
  });
}
