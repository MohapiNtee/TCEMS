import React, { useCallback, useEffect, useMemo, useState } from 'react';
import { motion } from 'motion/react';
import { jsPDF } from 'jspdf';
import {
  AlertTriangle,
  CheckCircle2,
  ClipboardCheck,
  Download,
  Eye,
  PackageCheck,
  Plus,
  Printer,
  RotateCcw,
  Search,
  ShieldCheck,
  X,
} from 'lucide-react';
import { tcemsApi } from '../lib/api';
import { formatDateTime, getSystemBranding } from '../lib/roles';
import { applyCorporatePdfFooters, renderCorporatePdfHeader, renderWrappedMetaRows } from '../lib/pdfLayout';
import {
  EQUIPMENT_CONDITIONS,
  EQUIPMENT_RETURN_STATUSES,
  RETURN_DISCREPANCY_DISPOSITIONS,
  type EligibleReleasedAllocation,
  type Employee,
  type EquipmentCondition,
  type EquipmentReturn,
  type EquipmentReturnStatus,
  type ReturnDiscrepancy,
  type ReturnDiscrepancyDisposition,
} from '../types/tcems';

interface ReturnsViewProps {
  token: string;
  currentUser: Employee;
  onWorkflowUpdated?: () => void;
  onOpenPassport?: (itemId: string) => void;
}

function getReturnStatusClasses(status: EquipmentReturnStatus): string {
  switch (status) {
    case 'Awaiting Security Entry':
      return 'border-amber-200 bg-amber-50 text-amber-800';
    case 'Awaiting Stock Confirmation':
      return 'border-blue-200 bg-blue-50 text-blue-800';
    case 'Completed':
      return 'border-emerald-200 bg-emerald-50 text-emerald-700';
    case 'Completed with Discrepancy':
      return 'border-red-200 bg-red-50 text-red-700';
    case 'Cancelled':
      return 'border-slate-200 bg-slate-100 text-slate-600';
  }
}

interface ReturnBucketOption {
  key: string;
  allocation: EligibleReleasedAllocation;
  source_state: 'Released' | 'Installed';
  maxQty: number;
}

interface ReturnDraftLine {
  selected: boolean;
  returned_quantity: number;
  reported_condition: EquipmentCondition;
  item_remarks: string;
}

interface SecurityItemDraft {
  received_quantity: number;
  physical_verified: boolean;
  serial_verified: boolean;
  item_notes: string;
}

interface StockItemDraft {
  available_qty: number;
  under_maintenance_qty: number;
  faulty_qty: number;
  actual_condition: EquipmentCondition;
  storage_location: string;
  available_condition: EquipmentCondition;
  available_location: string;
  maintenance_condition: EquipmentCondition;
  maintenance_location: string;
  faulty_condition: EquipmentCondition;
  faulty_location: string;
  discrepancy_notes: string;
  inspection_notes: string;
}

export const ReturnsView: React.FC<ReturnsViewProps> = ({
  token,
  currentUser,
  onWorkflowUpdated,
  onOpenPassport,
}) => {
  const [returnsList, setReturnsList] = useState<EquipmentReturn[]>([]);
  const [eligibleAllocations, setEligibleAllocations] = useState<EligibleReleasedAllocation[]>([]);
  const [loading, setLoading] = useState(true);
  const [migrationRequired, setMigrationRequired] = useState(false);
  const [errorMsg, setErrorMsg] = useState<string | null>(null);
  const [successMsg, setSuccessMsg] = useState<string | null>(null);

  const isSecurity = currentUser.role === 'Security Officer';
  const isStockController = currentUser.role === 'Stock Controller';
  const canOpenPassport =
    currentUser.role === 'Administrator' ||
    currentUser.role === 'Stock Controller' ||
    currentUser.role === 'Finance Manager' ||
    currentUser.role === 'Managing Director' ||
    currentUser.role === 'Technician' ||
    currentUser.role === 'Security Officer';

  const [scope, setScope] = useState<'all' | 'mine' | 'queue'>(
    isSecurity || isStockController ? 'queue' : 'all'
  );
  const [statusFilter, setStatusFilter] = useState<EquipmentReturnStatus | 'ALL'>('ALL');
  const [searchTerm, setSearchTerm] = useState('');

  // Modal states
  const [showInitiateModal, setShowInitiateModal] = useState(false);
  const [selectedRequestId, setSelectedRequestId] = useState<string>('');
  const [returnReason, setReturnReason] = useState('');
  const [returnerName, setReturnerName] = useState(currentUser.full_name);
  const [returnerContact, setReturnerContact] = useState(currentUser.phone || currentUser.email);
  const [returnRemarks, setReturnRemarks] = useState('');
  const [draftLines, setDraftLines] = useState<Record<string, ReturnDraftLine>>({});
  const [submittingInitiate, setSubmittingInitiate] = useState(false);

  const [detailReturn, setDetailReturn] = useState<EquipmentReturn | null>(null);
  const [downloadingPdf, setDownloadingPdf] = useState(false);

  const [securityTarget, setSecurityTarget] = useState<EquipmentReturn | null>(null);
  const [secReturnerName, setSecReturnerName] = useState('');
  const [secReturnerId, setSecReturnerId] = useState('');
  const [secVehicleReg, setSecVehicleReg] = useState('');
  const [secRemarks, setSecRemarks] = useState('');
  const [secConfirmed, setSecConfirmed] = useState(false);
  const [secItemsDraft, setSecItemsDraft] = useState<Record<string, SecurityItemDraft>>({});
  const [submittingSecurity, setSubmittingSecurity] = useState(false);

  const [stockTarget, setStockTarget] = useState<EquipmentReturn | null>(null);
  const [stockNotes, setStockNotes] = useState('');
  const [stockItemsDraft, setStockItemsDraft] = useState<Record<string, StockItemDraft>>({});
  const [submittingStock, setSubmittingStock] = useState(false);

  const [cancelTarget, setCancelTarget] = useState<EquipmentReturn | null>(null);
  const [cancelReason, setCancelReason] = useState('');
  const [submittingCancel, setSubmittingCancel] = useState(false);

  const [resolveTarget, setResolveTarget] = useState<ReturnDiscrepancy | null>(null);
  const [resolveDisposition, setResolveDisposition] = useState<ReturnDiscrepancyDisposition>('Recovered to Available');
  const [resolveCondition, setResolveCondition] = useState<EquipmentCondition>('Good');
  const [resolveLocation, setResolveLocation] = useState('Central Warehouse · Intake Bay');
  const [resolveNotes, setResolveNotes] = useState('');
  const [submittingResolve, setSubmittingResolve] = useState(false);

  const loadData = useCallback(async () => {
    setLoading(true);
    setErrorMsg(null);
    try {
      const [retRes, eligRes] = await Promise.all([
        tcemsApi.getEquipmentReturns(token, {
          scope,
          status: statusFilter,
          search: searchTerm.trim(),
        }),
        tcemsApi.getEligibleReturnAllocations(token),
      ]);
      setReturnsList(retRes.returns || []);
      setEligibleAllocations(eligRes.allocations || []);
      setMigrationRequired(Boolean(retRes.migrationRequired || eligRes.migrationRequired));
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : 'Unable to load equipment returns.');
    } finally {
      setLoading(false);
    }
  }, [token, scope, statusFilter, searchTerm]);

  useEffect(() => {
    loadData();
  }, [loadData]);

  // Eligible requests that current user (Original Requester or Technician) can initiate a return for
  const initiatableRequests = useMemo(() => {
    const grouped = new Map<
      string,
      {
        request_id: string;
        request_ref: string;
        gate_pass_number: string;
        requester_name: string;
        requester_employee_code: string;
        department_name: string;
        department_code: string;
        client_or_recipient: string;
        delivery_site: string;
        buckets: ReturnBucketOption[];
      }
    >();

    for (const alloc of eligibleAllocations) {
      const canInitiate =
        currentUser.role === 'Technician' || alloc.requester_id === currentUser.id;
      if (!canInitiate || alloc.total_returnable_qty <= 0) continue;

      if (!grouped.has(alloc.request_id)) {
        grouped.set(alloc.request_id, {
          request_id: alloc.request_id,
          request_ref: alloc.request_ref,
          gate_pass_number: alloc.gate_pass_number,
          requester_name: alloc.requester_name,
          requester_employee_code: alloc.requester_employee_code,
          department_name: alloc.department_name,
          department_code: alloc.department_code,
          client_or_recipient: alloc.client_or_recipient,
          delivery_site: alloc.delivery_site,
          buckets: [],
        });
      }
      const entry = grouped.get(alloc.request_id)!;
      if (alloc.released_outstanding_qty > 0) {
        entry.buckets.push({
          key: `${alloc.allocation_id}:Released`,
          allocation: alloc,
          source_state: 'Released',
          maxQty: alloc.released_outstanding_qty,
        });
      }
      if (alloc.installed_active_qty > 0) {
        entry.buckets.push({
          key: `${alloc.allocation_id}:Installed`,
          allocation: alloc,
          source_state: 'Installed',
          maxQty: alloc.installed_active_qty,
        });
      }
    }

    return Array.from(grouped.values()).filter((g) => g.buckets.length > 0);
  }, [eligibleAllocations, currentUser.id, currentUser.role]);

  const selectedRequestGroup = useMemo(
    () => initiatableRequests.find((r) => r.request_id === selectedRequestId) || null,
    [initiatableRequests, selectedRequestId]
  );

  const openInitiateModal = () => {
    setErrorMsg(null);
    setSuccessMsg(null);
    const first = initiatableRequests[0] || null;
    setSelectedRequestId(first?.request_id || '');
    setReturnReason('');
    setReturnerName(currentUser.full_name);
    setReturnerContact(currentUser.phone || currentUser.email);
    setReturnRemarks('');

    if (first) {
      const initialDraft: Record<string, ReturnDraftLine> = {};
      for (const b of first.buckets) {
        initialDraft[b.key] = {
          selected: true,
          returned_quantity: b.maxQty,
          reported_condition: b.allocation.verified_condition || 'Good',
          item_remarks: '',
        };
      }
      setDraftLines(initialDraft);
    } else {
      setDraftLines({});
    }
    setShowInitiateModal(true);
  };

  const handleRequestSelectChange = (reqId: string) => {
    setSelectedRequestId(reqId);
    const group = initiatableRequests.find((r) => r.request_id === reqId);
    if (!group) {
      setDraftLines({});
      return;
    }
    const nextDraft: Record<string, ReturnDraftLine> = {};
    for (const b of group.buckets) {
      nextDraft[b.key] = {
        selected: true,
        returned_quantity: b.maxQty,
        reported_condition: b.allocation.verified_condition || 'Good',
        item_remarks: '',
      };
    }
    setDraftLines(nextDraft);
  };

  const handleInitiateSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!selectedRequestGroup) return;
    setErrorMsg(null);

    const selectedItems = selectedRequestGroup.buckets
      .filter((b) => draftLines[b.key]?.selected)
      .map((b) => {
        const line = draftLines[b.key];
        return {
          allocation_id: b.allocation.allocation_id,
          source_state: b.source_state,
          returned_quantity: line.returned_quantity,
          reported_condition: line.reported_condition,
          item_remarks: line.item_remarks.trim(),
        };
      });

    if (selectedItems.length === 0) {
      setErrorMsg('Select at least one equipment item to return.');
      return;
    }

    setSubmittingInitiate(true);
    try {
      const res = await tcemsApi.initiateEquipmentReturn(token, {
        request_id: selectedRequestGroup.request_id,
        return_reason: returnReason.trim(),
        returner_name: returnerName.trim(),
        returner_contact: returnerContact.trim(),
        remarks: returnRemarks.trim(),
        items: selectedItems,
      });
      setShowInitiateModal(false);
      setSuccessMsg(
        `Equipment return ${res.returnRecord.return_ref} initiated and routed to Security Officer for gate entry verification.`
      );
      await loadData();
      onWorkflowUpdated?.();
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : 'Unable to initiate equipment return.');
    } finally {
      setSubmittingInitiate(false);
    }
  };

  const openDetailModal = async (ret: EquipmentReturn) => {
    setDetailReturn(ret);
    try {
      const res = await tcemsApi.getEquipmentReturnDetail(token, ret.id);
      setDetailReturn(res.returnRecord);
    } catch {
      // Keep summary record
    }
  };

  const openSecurityModal = async (ret: EquipmentReturn) => {
    setErrorMsg(null);
    setSuccessMsg(null);
    let full = ret;
    try {
      const res = await tcemsApi.getEquipmentReturnDetail(token, ret.id);
      full = res.returnRecord;
    } catch {
      // Fallback to list row
    }
    setSecurityTarget(full);
    setSecReturnerName(full.returner_name || '');
    setSecReturnerId('');
    setSecVehicleReg('');
    setSecRemarks('');
    setSecConfirmed(false);

    const draft: Record<string, SecurityItemDraft> = {};
    for (const item of full.items || []) {
      draft[item.id] = {
        received_quantity: item.initiated_quantity,
        physical_verified: true,
        serial_verified: true,
        item_notes: '',
      };
    }
    setSecItemsDraft(draft);
  };

  const handleSecurityVerifySubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!securityTarget) return;
    setErrorMsg(null);
    setSubmittingSecurity(true);
    try {
      const verified_items = (securityTarget.items || []).map((item) => {
        const d = secItemsDraft[item.id];
        return {
          return_item_id: item.id,
          received_quantity: d?.received_quantity ?? item.initiated_quantity,
          physical_verified: Boolean(d?.physical_verified),
          serial_verified: Boolean(d?.serial_verified),
          item_notes: d?.item_notes?.trim() || '',
        };
      });

      const res = await tcemsApi.verifyEquipmentReturnSecurity(token, securityTarget.id, {
        returner_name: secReturnerName.trim(),
        returner_id_number: secReturnerId.trim(),
        vehicle_registration: secVehicleReg.trim().toUpperCase(),
        verified_items,
        security_confirmed: secConfirmed,
        inspection_remarks: secRemarks.trim(),
      });

      setSecurityTarget(null);
      setSuccessMsg(
        `Security entry verified for ${res.returnRecord.return_ref}. Routed to Stock Controller for receipt confirmation.`
      );
      await loadData();
      onWorkflowUpdated?.();
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : 'Unable to complete Security verification.');
    } finally {
      setSubmittingSecurity(false);
    }
  };

  const openStockModal = async (ret: EquipmentReturn) => {
    setErrorMsg(null);
    setSuccessMsg(null);
    let full = ret;
    try {
      const res = await tcemsApi.getEquipmentReturnDetail(token, ret.id);
      full = res.returnRecord;
    } catch {
      // Fallback to list row
    }
    setStockTarget(full);
    setStockNotes('');
    const draft: Record<string, StockItemDraft> = {};
    for (const item of full.items || []) {
      const received = item.security_received_quantity ?? item.initiated_quantity;
      const isDamaged = item.reported_condition === 'Damaged';
      const defaultAvailCond: EquipmentCondition = isDamaged ? 'Good' : item.reported_condition || 'Good';
      const defaultMaintCond: EquipmentCondition = item.reported_condition || 'Fair';
      const defaultFaultyCond: EquipmentCondition = isDamaged ? 'Damaged' : 'Fair';
      draft[item.id] = {
        available_qty: isDamaged ? 0 : received,
        under_maintenance_qty: 0,
        faulty_qty: isDamaged ? received : 0,
        actual_condition: item.reported_condition || 'Good',
        storage_location: 'Central Warehouse · Intake Bay',
        available_condition: defaultAvailCond,
        available_location: 'Central Warehouse · Intake Bay',
        maintenance_condition: defaultMaintCond,
        maintenance_location: 'Maintenance Workshop',
        faulty_condition: defaultFaultyCond,
        faulty_location: 'Faulty / Quarantine Cage',
        discrepancy_notes: '',
        inspection_notes: '',
      };
    }
    setStockItemsDraft(draft);
  };

  const handleStockConfirmSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!stockTarget) return;
    setErrorMsg(null);

    const items = stockTarget.items || [];
    const payloadItems: Array<{
      return_item_id: string;
      available_qty: number;
      under_maintenance_qty: number;
      faulty_qty: number;
      actual_condition: EquipmentCondition;
      storage_location: string;
      available_condition?: EquipmentCondition;
      available_location?: string;
      maintenance_condition?: EquipmentCondition;
      maintenance_location?: string;
      faulty_condition?: EquipmentCondition;
      faulty_location?: string;
      discrepancy_notes?: string;
      inspection_notes?: string;
    }> = [];

    for (const item of items) {
      const d = stockItemsDraft[item.id];
      const maxQty = item.security_received_quantity ?? item.initiated_quantity;
      const availQty = d?.available_qty ?? 0;
      const maintQty = d?.under_maintenance_qty ?? 0;
      const faultyQty = d?.faulty_qty ?? 0;
      const totalClassified = availQty + maintQty + faultyQty;
      const isSerialized = item.tracking_mode === 'serialized';

      if (totalClassified > maxQty) {
        setErrorMsg(
          `${item.asset_id}: Classified quantities (${totalClassified}) exceed Security received count (${maxQty}).`
        );
        return;
      }

      if (isSerialized) {
        if (d?.actual_condition === 'Damaged' && availQty > 0) {
          setErrorMsg(
            `${item.asset_id}: Damaged hardware cannot be classified as Available. Route to Faulty or Under Maintenance.`
          );
          return;
        }
        const serLoc = d?.storage_location?.trim() || '';
        if (serLoc.length < 2) {
          setErrorMsg(`${item.asset_id}: Warehouse storage location is required.`);
          return;
        }
        payloadItems.push({
          return_item_id: item.id,
          available_qty: availQty,
          under_maintenance_qty: maintQty,
          faulty_qty: faultyQty,
          actual_condition: d.actual_condition,
          storage_location: serLoc,
          available_condition: availQty > 0 ? d.actual_condition : undefined,
          available_location: availQty > 0 ? serLoc : undefined,
          maintenance_condition: maintQty > 0 ? d.actual_condition : undefined,
          maintenance_location: maintQty > 0 ? serLoc : undefined,
          faulty_condition: faultyQty > 0 ? d.actual_condition : undefined,
          faulty_location: faultyQty > 0 ? serLoc : undefined,
          discrepancy_notes: d.discrepancy_notes.trim(),
          inspection_notes: d.inspection_notes.trim(),
        });
      } else {
        if (availQty > 0) {
          if (d?.available_condition === 'Damaged') {
            setErrorMsg(
              `${item.asset_id}: Damaged hardware cannot be classified as Available. Route to Faulty or Under Maintenance.`
            );
            return;
          }
          if ((d?.available_location?.trim() || '').length < 2) {
            setErrorMsg(`${item.asset_id}: Storage location is required for Available units.`);
            return;
          }
        }
        if (maintQty > 0 && (d?.maintenance_location?.trim() || '').length < 2) {
          setErrorMsg(`${item.asset_id}: Storage location is required for Under Maintenance units.`);
          return;
        }
        if (faultyQty > 0 && (d?.faulty_location?.trim() || '').length < 2) {
          setErrorMsg(`${item.asset_id}: Storage location is required for Faulty units.`);
          return;
        }
        if (totalClassified === 0 && (d?.storage_location?.trim() || '').length < 2) {
          setErrorMsg(`${item.asset_id}: Warehouse storage location is required.`);
          return;
        }

        const primaryCondition: EquipmentCondition =
          availQty > 0
            ? d.available_condition
            : maintQty > 0
              ? d.maintenance_condition
              : faultyQty > 0
                ? d.faulty_condition
                : d.actual_condition;
        const primaryLocation =
          availQty > 0
            ? d.available_location.trim()
            : maintQty > 0
              ? d.maintenance_location.trim()
              : faultyQty > 0
                ? d.faulty_location.trim()
                : d.storage_location.trim();

        payloadItems.push({
          return_item_id: item.id,
          available_qty: availQty,
          under_maintenance_qty: maintQty,
          faulty_qty: faultyQty,
          actual_condition: primaryCondition,
          storage_location: primaryLocation,
          available_condition: availQty > 0 ? d.available_condition : undefined,
          available_location: availQty > 0 ? d.available_location.trim() : undefined,
          maintenance_condition: maintQty > 0 ? d.maintenance_condition : undefined,
          maintenance_location: maintQty > 0 ? d.maintenance_location.trim() : undefined,
          faulty_condition: faultyQty > 0 ? d.faulty_condition : undefined,
          faulty_location: faultyQty > 0 ? d.faulty_location.trim() : undefined,
          discrepancy_notes: d.discrepancy_notes.trim(),
          inspection_notes: d.inspection_notes.trim(),
        });
      }
    }

    setSubmittingStock(true);
    try {
      const res = await tcemsApi.confirmEquipmentReturnReceipt(token, stockTarget.id, {
        confirmed_items: payloadItems,
        inspection_notes: stockNotes.trim(),
      });
      setStockTarget(null);
      setSuccessMsg(
        `Return ${res.returnRecord.return_ref} finalized (${res.returnRecord.status}). Inventory updated and Finance/MD notified.`
      );
      await loadData();
      onWorkflowUpdated?.();
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : 'Unable to confirm return receipt.');
    } finally {
      setSubmittingStock(false);
    }
  };

  const handleCancelReturnSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!cancelTarget) return;
    setErrorMsg(null);
    setSubmittingCancel(true);
    try {
      const res = await tcemsApi.cancelEquipmentReturn(token, cancelTarget.id, cancelReason.trim());
      setCancelTarget(null);
      setCancelReason('');
      if (detailReturn?.id === res.returnRecord.id) {
        setDetailReturn(res.returnRecord);
      }
      setSuccessMsg(`Return ${res.returnRecord.return_ref} cancelled and field allocation balances restored.`);
      await loadData();
      onWorkflowUpdated?.();
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : 'Unable to cancel equipment return.');
    } finally {
      setSubmittingCancel(false);
    }
  };

  const openResolveDiscrepancyModal = (disc: ReturnDiscrepancy) => {
    setErrorMsg(null);
    setResolveTarget(disc);
    setResolveDisposition('Recovered to Available');
    setResolveCondition('Good');
    setResolveLocation('Central Warehouse · Intake Bay');
    setResolveNotes('');
  };

  const handleResolveDiscrepancySubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!resolveTarget) return;
    setErrorMsg(null);
    setSubmittingResolve(true);
    try {
      await tcemsApi.resolveReturnDiscrepancy(token, resolveTarget.id, {
        disposition: resolveDisposition,
        resolution_notes: resolveNotes.trim(),
        actual_condition: resolveCondition,
        storage_location: resolveLocation.trim(),
      });
      setResolveTarget(null);
      setSuccessMsg(`Discrepancy ${resolveTarget.discrepancy_ref} resolved as ${resolveDisposition}.`);
      if (detailReturn) {
        const refreshed = await tcemsApi.getEquipmentReturnDetail(token, detailReturn.id).catch(() => null);
        if (refreshed) setDetailReturn(refreshed.returnRecord);
      }
      await loadData();
      onWorkflowUpdated?.();
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : 'Unable to resolve return discrepancy.');
    } finally {
      setSubmittingResolve(false);
    }
  };

  const handleDownloadReturnPdf = async (ret: EquipmentReturn) => {
    setDownloadingPdf(true);
    try {
      const branding = getSystemBranding();
      const doc = new jsPDF({ unit: 'pt', format: 'a4' });
      const pageWidth = doc.internal.pageSize.getWidth();
      const pageHeight = doc.internal.pageSize.getHeight();
      const shortName = (branding.company_short_name || 'T-Connect').toUpperCase();

      let y = await renderCorporatePdfHeader(
        doc,
        `${shortName} EQUIPMENT RETURN ACKNOWLEDGEMENT`,
        `Return Ref: ${ret.return_ref}  |  Gate Pass: ${ret.gate_pass_number}  |  Status: ${ret.status}`
      );

      doc.setTextColor(15, 23, 42);
      doc.setFont('helvetica', 'bold');
      doc.setFontSize(11);
      doc.text('Return Origin & Custody Details', 40, y);
      y += 16;

      const metaRows: Array<[string, string]> = [
        ['Original Request', `${ret.request_ref} (${ret.gate_pass_number})`],
        ['Requester & Dept', `${ret.original_requester_name} (${ret.department_code})`],
        ['Client & Site', `${ret.client_or_recipient} · ${ret.deployment_site}`],
        ['Initiated By', `${ret.initiated_by_name} (${ret.initiated_by_role}) · ${formatDateTime(ret.initiated_at)}`],
        ['Return Reason', ret.return_reason],
        ['Returner', `${ret.returner_name}${ret.returner_contact ? ` (${ret.returner_contact})` : ''}`],
      ];
      if (ret.security_verification) {
        metaRows.push([
          'Security Entry',
          `${ret.security_verification.security_officer_name} · Veh: ${ret.security_verification.vehicle_registration} · ID: ${ret.security_verification.returner_id_number}`,
        ]);
      }
      if (ret.stock_confirmed_by_name) {
        metaRows.push([
          'Stock Receipt',
          `${ret.stock_confirmed_by_name} · ${formatDateTime(ret.stock_confirmed_at)}`,
        ]);
      }

      y = renderWrappedMetaRows(doc, metaRows, y, { labelX: 40, valueX: 152 });
      y += 14;
      if (y > pageHeight - 130) {
        doc.addPage();
        y = 48;
      }

      doc.setFont('helvetica', 'bold');
      doc.setFontSize(11);
      doc.setTextColor(15, 23, 42);
      doc.text('Returned Equipment & Inspection Breakdown', 40, y);
      y += 12;

      const drawReturnHeader = (topY: number) => {
        doc.setFillColor(241, 245, 249);
        doc.rect(40, topY, pageWidth - 80, 20, 'F');
        doc.setFont('helvetica', 'bold');
        doc.setFontSize(8);
        doc.setTextColor(51, 65, 85);
        doc.text('Asset ID', 46, topY + 13);
        doc.text('Equipment', 112, topY + 13);
        doc.text('Src', 228, topY + 13);
        doc.text('Init/Sec/Stk', 274, topY + 13);
        doc.text('Avail/Mnt/Flt', 346, topY + 13);
        doc.text('Condition & Storage', 422, topY + 13);
        return topY + 30;
      };

      y = drawReturnHeader(y);

      doc.setFont('helvetica', 'normal');
      doc.setFontSize(8);
      for (const item of ret.items || []) {
        const bucketNotes = [
          item.classified_available_qty > 0 && item.available_storage_location
            ? `Avail: ${item.available_condition || item.actual_condition} @ ${item.available_storage_location}`
            : '',
          item.classified_maintenance_qty > 0 && item.maintenance_storage_location
            ? `Maint: ${item.maintenance_condition || item.actual_condition} @ ${item.maintenance_storage_location}`
            : '',
          item.classified_faulty_qty > 0 && item.faulty_storage_location
            ? `Faulty: ${item.faulty_condition || item.actual_condition} @ ${item.faulty_storage_location}`
            : '',
        ].filter(Boolean);
        const condLocText =
          bucketNotes.length > 0
            ? bucketNotes.join(' | ')
            : `${item.actual_condition || item.reported_condition} · ${item.storage_location || 'Pending'}`;

        const eqLines = doc.splitTextToSize(item.equipment_name, 110) as string[];
        const condLines = doc.splitTextToSize(condLocText, pageWidth - 462) as string[];
        const rowH = Math.max(18, Math.max(eqLines.length, condLines.length) * 10 + 6);

        if (y + rowH > pageHeight - 70) {
          doc.addPage();
          y = drawReturnHeader(44);
          doc.setFont('helvetica', 'normal');
          doc.setFontSize(8);
        }

        doc.setTextColor(15, 23, 42);
        doc.text(item.asset_id, 46, y);
        doc.text(eqLines, 112, y);
        doc.text(item.source_state, 228, y);
        doc.text(
          `${item.initiated_quantity} / ${item.security_received_quantity ?? '—'} / ${item.stock_confirmed_quantity ?? '—'}`,
          274,
          y
        );
        doc.text(
          `${item.classified_available_qty} / ${item.classified_maintenance_qty} / ${item.classified_faulty_qty}`,
          346,
          y
        );
        doc.text(condLines, 422, y);
        y += rowH;
      }

      if (ret.has_discrepancy && ret.discrepancy_summary) {
        y += 12;
        const discLines = doc.splitTextToSize(`Discrepancy Note: ${ret.discrepancy_summary}`, pageWidth - 84) as string[];
        if (y + discLines.length * 12 > pageHeight - 64) {
          doc.addPage();
          y = 48;
        }
        doc.setTextColor(185, 28, 28);
        doc.setFont('helvetica', 'bold');
        doc.setFontSize(8.5);
        doc.text(discLines, 40, y);
      }

      applyCorporatePdfFooters(doc, ret.return_ref);
      doc.save(`${ret.return_ref}.pdf`);
    } finally {
      setDownloadingPdf(false);
    }
  };

  const stats = useMemo(() => {
    const awaitingSec = returnsList.filter((r) => r.status === 'Awaiting Security Entry').length;
    const awaitingStk = returnsList.filter((r) => r.status === 'Awaiting Stock Confirmation').length;
    const discrepancies = returnsList.filter((r) => r.status === 'Completed with Discrepancy').length;
    const completed = returnsList.filter((r) => r.status === 'Completed').length;
    return { total: returnsList.length, awaitingSec, awaitingStk, completed, discrepancies };
  }, [returnsList]);

  return (
    <motion.div
      initial={{ opacity: 0, y: 6 }}
      animate={{ opacity: 1, y: 0 }}
      transition={{ duration: 0.2 }}
      className="space-y-6"
    >
      {/* Header */}
      <div className="flex flex-col justify-between gap-4 rounded-xl border border-slate-200 bg-white p-6 sm:flex-row sm:items-center">
        <div>
          <p className="text-xs font-semibold tracking-wider text-blue-700 uppercase">
            Asset Recovery & Intake
          </p>
          <h1 className="font-display mt-1 text-xl font-semibold text-slate-900">
            Equipment Returns & Verification
          </h1>
          <p className="mt-1 text-xs text-slate-600">
            Sequential return intake: Requester/Technician Initiation → Security Gate Verification → Stock Controller Receipt Confirmation.
          </p>
        </div>

        <div className="flex flex-wrap items-center gap-2.5 shrink-0">
          {initiatableRequests.length > 0 && (
            <button
              type="button"
              onClick={openInitiateModal}
              className="inline-flex items-center gap-2 rounded-lg bg-[#2563EB] px-4 py-2.5 text-xs font-medium text-white transition-colors hover:bg-[#1D4ED8] whitespace-nowrap"
            >
              <Plus className="h-4 w-4" />
              Initiate Return
            </button>
          )}
          <button
            type="button"
            onClick={loadData}
            className="inline-flex items-center gap-1.5 rounded-lg border border-slate-200 bg-white px-3.5 py-2.5 text-xs font-medium text-slate-700 hover:bg-slate-50 whitespace-nowrap"
          >
            <RotateCcw className="h-3.5 w-3.5" />
            Refresh
          </button>
        </div>
      </div>

      {migrationRequired && (
        <div className="flex items-start gap-3 rounded-xl border border-amber-200 bg-amber-50 p-4 text-xs text-amber-900">
          <AlertTriangle className="mt-0.5 h-4 w-4 shrink-0 text-amber-700" />
          <div>
            <p className="font-semibold">Database Migration Required</p>
            <p className="mt-0.5 text-amber-800">
              Apply <span className="font-mono">supabase/migrations/005_equipment_returns_and_closeout.sql</span> in Supabase SQL Editor to enable equipment returns, installation close-out, and custody tracking.
            </p>
          </div>
        </div>
      )}

      {errorMsg && (
        <div role="alert" className="flex items-start gap-2.5 rounded-lg border border-red-200 bg-red-50 p-3.5 text-xs text-red-800">
          <AlertTriangle className="mt-0.5 h-4 w-4 shrink-0" />
          <span>{errorMsg}</span>
        </div>
      )}

      {successMsg && (
        <div className="flex items-start gap-2.5 rounded-lg border border-emerald-200 bg-emerald-50 p-3.5 text-xs text-emerald-800">
          <CheckCircle2 className="mt-0.5 h-4 w-4 shrink-0" />
          <span>{successMsg}</span>
        </div>
      )}

      {/* Metrics Strip */}
      <div className="grid grid-cols-2 gap-4 lg:grid-cols-4">
        <div className="rounded-xl border border-slate-200 bg-white p-4">
          <p className="text-xs text-slate-500">Visible Returns</p>
          <p className="font-display mt-1 text-2xl font-semibold text-slate-900 tabular-nums">
            {stats.total}
          </p>
        </div>
        <div className="rounded-xl border border-slate-200 bg-white p-4">
          <p className="text-xs text-slate-500">Awaiting Security Entry</p>
          <p className="font-display mt-1 text-2xl font-semibold text-amber-700 tabular-nums">
            {stats.awaitingSec}
          </p>
        </div>
        <div className="rounded-xl border border-slate-200 bg-white p-4">
          <p className="text-xs text-slate-500">Awaiting Stock Confirm</p>
          <p className="font-display mt-1 text-2xl font-semibold text-blue-700 tabular-nums">
            {stats.awaitingStk}
          </p>
        </div>
        <div className="rounded-xl border border-slate-200 bg-white p-4">
          <p className="text-xs text-slate-500">Completed / Discrepancies</p>
          <p className="font-display mt-1 text-2xl font-semibold text-emerald-700 tabular-nums">
            {stats.completed}
            {stats.discrepancies > 0 && (
              <span className="ml-2 text-sm font-medium text-red-700">
                ({stats.discrepancies} disc.)
              </span>
            )}
          </p>
        </div>
      </div>

      {/* Filters */}
      <div className="flex flex-col gap-3 rounded-xl border border-slate-200 bg-white p-4 sm:flex-row sm:items-center sm:justify-between">
        <div className="flex flex-wrap items-center gap-1.5">
          {(isSecurity || isStockController) && (
            <button
              type="button"
              onClick={() => setScope('queue')}
              className={`rounded-lg px-3 py-1.5 text-xs font-medium transition-colors ${
                scope === 'queue'
                  ? 'bg-[#0F172A] text-white'
                  : 'bg-slate-100 text-slate-700 hover:bg-slate-200'
              }`}
            >
              My Verification Queue
            </button>
          )}
          <button
            type="button"
            onClick={() => setScope('all')}
            className={`rounded-lg px-3 py-1.5 text-xs font-medium transition-colors ${
              scope === 'all'
                ? 'bg-[#0F172A] text-white'
                : 'bg-slate-100 text-slate-700 hover:bg-slate-200'
            }`}
          >
            All Returns
          </button>
          <button
            type="button"
            onClick={() => setScope('mine')}
            className={`rounded-lg px-3 py-1.5 text-xs font-medium transition-colors ${
              scope === 'mine'
                ? 'bg-[#0F172A] text-white'
                : 'bg-slate-100 text-slate-700 hover:bg-slate-200'
            }`}
          >
            My Initiated / Requests
          </button>
        </div>

        <div className="flex flex-wrap items-center gap-2.5">
          <select
            value={statusFilter}
            onChange={(e) => setStatusFilter(e.target.value as EquipmentReturnStatus | 'ALL')}
            aria-label="Filter by return status"
            className="rounded-lg border border-slate-200 bg-white px-3 py-1.5 text-xs text-slate-700 focus:border-blue-600 focus:outline-none"
          >
            <option value="ALL">All Statuses</option>
            {EQUIPMENT_RETURN_STATUSES.map((s) => (
              <option key={s} value={s}>
                {s}
              </option>
            ))}
          </select>

          <div className="relative">
            <Search className="pointer-events-none absolute top-1/2 left-2.5 h-3.5 w-3.5 -translate-y-1/2 text-slate-400" />
            <input
              type="search"
              value={searchTerm}
              onChange={(e) => setSearchTerm(e.target.value)}
              placeholder="Search ref, gate pass, client..."
              className="w-56 rounded-lg border border-slate-200 py-1.5 pr-3 pl-8 text-xs text-slate-800 placeholder:text-slate-400 focus:border-blue-600 focus:outline-none"
            />
          </div>
        </div>
      </div>

      {/* Returns Table */}
      <div className="overflow-hidden rounded-xl border border-slate-200 bg-white">
        <div className="overflow-x-auto">
          <table className="w-full text-left text-xs">
            <thead>
              <tr className="border-b border-slate-200 bg-slate-50 text-slate-500">
                <th className="px-4 py-3 font-medium">Return Ref</th>
                <th className="px-4 py-3 font-medium">Request & Gate Pass</th>
                <th className="px-4 py-3 font-medium">Client & Deployment Site</th>
                <th className="px-4 py-3 font-medium">Initiated By</th>
                <th className="px-4 py-3 font-medium">Items</th>
                <th className="px-4 py-3 font-medium">Status</th>
                <th className="px-4 py-3 text-right font-medium">Actions</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-slate-100">
              {loading ? (
                <tr>
                  <td colSpan={7} className="px-4 py-10 text-center text-slate-500">
                    Loading equipment returns...
                  </td>
                </tr>
              ) : returnsList.length === 0 ? (
                <tr>
                  <td colSpan={7} className="px-4 py-10 text-center text-slate-500">
                    No equipment returns match the selected filter.
                  </td>
                </tr>
              ) : (
                returnsList.map((ret) => {
                  const totalUnits = (ret.items || []).reduce((acc, i) => acc + i.initiated_quantity, 0);
                  const canSecurityVerify = isSecurity && ret.status === 'Awaiting Security Entry';
                  const canStockConfirm = isStockController && ret.status === 'Awaiting Stock Confirmation';
                  const canCancel =
                    ret.status === 'Awaiting Security Entry' &&
                    (ret.initiated_by === currentUser.id || currentUser.role === 'Administrator');

                  return (
                    <tr key={ret.id} className="hover:bg-slate-50/70">
                      <td className="px-4 py-3">
                        <p className="font-mono font-semibold text-slate-900 tabular-nums">
                          {ret.return_ref}
                        </p>
                        <p className="font-mono text-[11px] text-slate-500 tabular-nums">
                          {formatDateTime(ret.initiated_at)}
                        </p>
                      </td>
                      <td className="px-4 py-3">
                        <p className="font-mono font-medium text-slate-800">{ret.request_ref}</p>
                        <p className="font-mono text-[11px] text-slate-500">{ret.gate_pass_number}</p>
                      </td>
                      <td className="px-4 py-3">
                        <p className="font-medium text-slate-900">{ret.client_or_recipient}</p>
                        <p className="text-[11px] text-slate-500">{ret.deployment_site}</p>
                      </td>
                      <td className="px-4 py-3">
                        <p className="font-medium text-slate-900">{ret.initiated_by_name}</p>
                        <p className="text-[11px] text-slate-500">
                          {ret.initiated_by_role} · {ret.department_code}
                        </p>
                      </td>
                      <td className="px-4 py-3 font-mono text-slate-700 tabular-nums">
                        {(ret.items || []).length} line(s) · {totalUnits} unit(s)
                      </td>
                      <td className="px-4 py-3">
                        <span
                          className={`inline-flex items-center rounded-md border px-2 py-0.5 text-[11px] font-medium whitespace-nowrap ${getReturnStatusClasses(
                            ret.status
                          )}`}
                        >
                          {ret.status}
                        </span>
                      </td>
                      <td className="px-4 py-3 text-right">
                        <div className="inline-flex items-center justify-end gap-2">
                          {canSecurityVerify && (
                            <button
                              type="button"
                              onClick={() => openSecurityModal(ret)}
                              className="inline-flex items-center gap-1 rounded-md bg-[#2563EB] px-2.5 py-1 text-[11px] font-medium text-white hover:bg-[#1D4ED8] whitespace-nowrap"
                            >
                              <ShieldCheck className="h-3.5 w-3.5" />
                              Verify Entry
                            </button>
                          )}
                          {canStockConfirm && (
                            <button
                              type="button"
                              onClick={() => openStockModal(ret)}
                              className="inline-flex items-center gap-1 rounded-md bg-[#0F172A] px-2.5 py-1 text-[11px] font-medium text-white hover:bg-[#1E293B] whitespace-nowrap"
                            >
                              <PackageCheck className="h-3.5 w-3.5" />
                              Confirm Receipt
                            </button>
                          )}
                          {canCancel && (
                            <button
                              type="button"
                              onClick={() => {
                                setCancelTarget(ret);
                                setCancelReason('');
                              }}
                              className="inline-flex items-center gap-1 rounded-md border border-red-200 bg-white px-2.5 py-1 text-[11px] font-medium text-red-700 hover:bg-red-50 whitespace-nowrap"
                            >
                              Cancel Return
                            </button>
                          )}
                          <button
                            type="button"
                            onClick={() => openDetailModal(ret)}
                            className="inline-flex items-center gap-1 rounded-md border border-slate-200 bg-white px-2.5 py-1 text-[11px] font-medium text-slate-700 hover:bg-slate-50 whitespace-nowrap"
                          >
                            <Eye className="h-3.5 w-3.5" />
                            Details
                          </button>
                        </div>
                      </td>
                    </tr>
                  );
                })
              )}
            </tbody>
          </table>
        </div>
      </div>

      {/* Initiate Return Modal */}
      {showInitiateModal && (
        <div
          className="fixed inset-0 z-50 flex items-center justify-center bg-[#060B18]/75 p-4 backdrop-blur-xs"
          role="dialog"
          aria-modal="true"
          aria-label="Initiate Equipment Return"
        >
          <div className="flex max-h-[92vh] w-full max-w-4xl flex-col overflow-hidden rounded-xl border border-slate-200 bg-white shadow-2xl">
            <div className="flex items-center justify-between border-b border-slate-200 bg-[#080E1F] px-6 py-4 text-white">
              <div>
                <h2 className="font-display text-base font-semibold">Initiate Equipment Return</h2>
                <p className="text-xs text-slate-300">
                  Submit full or partial equipment returns against released or installed allocations.
                </p>
              </div>
              <button
                type="button"
                onClick={() => setShowInitiateModal(false)}
                className="rounded-lg p-1.5 text-slate-300 hover:bg-white/10 hover:text-white"
              >
                <X className="h-5 w-5" />
              </button>
            </div>

            <form onSubmit={handleInitiateSubmit} className="flex-1 space-y-5 overflow-y-auto p-6 text-xs">
              <div>
                <label className="block font-medium text-slate-700">
                  Select Original Released Request & Gate Pass
                </label>
                <select
                  value={selectedRequestId}
                  onChange={(e) => handleRequestSelectChange(e.target.value)}
                  className="mt-1.5 w-full rounded-lg border border-slate-200 bg-white px-3 py-2 text-xs text-slate-900 focus:border-blue-600 focus:outline-none"
                  required
                >
                  {initiatableRequests.map((reqGroup) => (
                    <option key={reqGroup.request_id} value={reqGroup.request_id}>
                      {reqGroup.request_ref} · {reqGroup.gate_pass_number} · {reqGroup.client_or_recipient} ({reqGroup.delivery_site})
                    </option>
                  ))}
                </select>
              </div>

              {selectedRequestGroup && (
                <>
                  {/* Auto-populated Origin Info */}
                  <div className="grid grid-cols-1 gap-3 rounded-lg border border-slate-200 bg-slate-50 p-4 sm:grid-cols-4">
                    <div>
                      <p className="text-[11px] text-slate-500">Request / Gate Pass</p>
                      <p className="mt-0.5 font-mono font-semibold text-slate-900">
                        {selectedRequestGroup.request_ref} · {selectedRequestGroup.gate_pass_number}
                      </p>
                    </div>
                    <div>
                      <p className="text-[11px] text-slate-500">Original Requester</p>
                      <p className="mt-0.5 font-medium text-slate-900">
                        {selectedRequestGroup.requester_name} ({selectedRequestGroup.requester_employee_code})
                      </p>
                    </div>
                    <div>
                      <p className="text-[11px] text-slate-500">Department</p>
                      <p className="mt-0.5 font-medium text-slate-900">
                        {selectedRequestGroup.department_name} ({selectedRequestGroup.department_code})
                      </p>
                    </div>
                    <div>
                      <p className="text-[11px] text-slate-500">Client & Site</p>
                      <p className="mt-0.5 font-medium text-slate-900">
                        {selectedRequestGroup.client_or_recipient} · {selectedRequestGroup.delivery_site}
                      </p>
                    </div>
                  </div>

                  {/* Equipment Selection */}
                  <div>
                    <p className="font-semibold text-slate-900">
                      Equipment & Outstanding Returnable Quantities
                    </p>
                    <div className="mt-2 space-y-2.5">
                      {selectedRequestGroup.buckets.map((bucket) => {
                        const draft = draftLines[bucket.key];
                        const a = bucket.allocation;
                        const serials = [
                          a.kit_serial_number ? `Kit: ${a.kit_serial_number}` : '',
                          a.ut_id ? `UT: ${a.ut_id}` : '',
                          a.router_serial_number ? `Router: ${a.router_serial_number}` : '',
                        ]
                          .filter(Boolean)
                          .join(' · ');

                        return (
                          <div
                            key={bucket.key}
                            className={`rounded-lg border p-3.5 transition-colors ${
                              draft?.selected ? 'border-blue-300 bg-blue-50/30' : 'border-slate-200 bg-white'
                            }`}
                          >
                            <div className="flex flex-col gap-3 sm:flex-row sm:items-start sm:justify-between">
                              <label className="flex items-start gap-2.5 cursor-pointer">
                                <input
                                  type="checkbox"
                                  checked={Boolean(draft?.selected)}
                                  onChange={(e) =>
                                    setDraftLines((prev) => ({
                                      ...prev,
                                      [bucket.key]: {
                                        ...prev[bucket.key],
                                        selected: e.target.checked,
                                      },
                                    }))
                                  }
                                  className="mt-0.5 h-4 w-4 rounded border-slate-300 text-blue-600"
                                />
                                <div>
                                  <div className="flex flex-wrap items-center gap-2">
                                    <span className="font-mono font-semibold text-slate-900">
                                      {a.asset_id}
                                    </span>
                                    <span className="font-medium text-slate-900">{a.equipment_name}</span>
                                    <span className="rounded border border-slate-200 bg-slate-100 px-1.5 py-0.5 font-mono text-[10px] text-slate-700">
                                      State: {bucket.source_state}
                                    </span>
                                  </div>
                                  <p className="mt-0.5 font-mono text-[11px] text-slate-500">
                                    {serials || 'Quantity-tracked accessory'} · Max returnable: {bucket.maxQty}
                                  </p>
                                </div>
                              </label>

                              {draft?.selected && (
                                <div className="grid grid-cols-1 gap-2 sm:grid-cols-3 sm:w-[390px]">
                                  <div>
                                    <label className="block text-[11px] text-slate-600">Return Qty</label>
                                    <input
                                      type="number"
                                      min={1}
                                      max={bucket.maxQty}
                                      disabled={a.tracking_mode === 'serialized'}
                                      value={draft.returned_quantity}
                                      onChange={(e) =>
                                        setDraftLines((prev) => ({
                                          ...prev,
                                          [bucket.key]: {
                                            ...prev[bucket.key],
                                            returned_quantity: Math.max(
                                              1,
                                              Math.min(bucket.maxQty, Number(e.target.value) || 1)
                                            ),
                                          },
                                        }))
                                      }
                                      className="mt-0.5 w-full rounded border border-slate-200 px-2 py-1 font-mono text-xs disabled:bg-slate-100"
                                    />
                                  </div>
                                  <div>
                                    <label className="block text-[11px] text-slate-600">Reported Cond.</label>
                                    <select
                                      value={draft.reported_condition}
                                      onChange={(e) =>
                                        setDraftLines((prev) => ({
                                          ...prev,
                                          [bucket.key]: {
                                            ...prev[bucket.key],
                                            reported_condition: e.target.value as EquipmentCondition,
                                          },
                                        }))
                                      }
                                      className="mt-0.5 w-full rounded border border-slate-200 bg-white px-2 py-1 text-xs"
                                    >
                                      {EQUIPMENT_CONDITIONS.map((c) => (
                                        <option key={c} value={c}>
                                          {c}
                                        </option>
                                      ))}
                                    </select>
                                  </div>
                                  <div>
                                    <label className="block text-[11px] text-slate-600">Item Note</label>
                                    <input
                                      type="text"
                                      value={draft.item_remarks}
                                      onChange={(e) =>
                                        setDraftLines((prev) => ({
                                          ...prev,
                                          [bucket.key]: {
                                            ...prev[bucket.key],
                                            item_remarks: e.target.value,
                                          },
                                        }))
                                      }
                                      placeholder="Optional..."
                                      className="mt-0.5 w-full rounded border border-slate-200 px-2 py-1 text-xs"
                                    />
                                  </div>
                                </div>
                              )}
                            </div>
                          </div>
                        );
                      })}
                    </div>
                  </div>

                  {/* Returner & Reason */}
                  <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">
                    <div>
                      <label className="block font-medium text-slate-700">Reason for Return *</label>
                      <input
                        type="text"
                        required
                        minLength={3}
                        value={returnReason}
                        onChange={(e) => setReturnReason(e.target.value)}
                        placeholder="e.g., Trial completed, Replacement swap, Unused spares"
                        className="mt-1 w-full rounded-lg border border-slate-200 px-3 py-2 text-xs"
                      />
                    </div>
                    <div>
                      <label className="block font-medium text-slate-700">Person Returning Equipment *</label>
                      <input
                        type="text"
                        required
                        minLength={2}
                        value={returnerName}
                        onChange={(e) => setReturnerName(e.target.value)}
                        placeholder="Full name of courier or employee"
                        className="mt-1 w-full rounded-lg border border-slate-200 px-3 py-2 text-xs"
                      />
                    </div>
                    <div>
                      <label className="block font-medium text-slate-700">Returner Contact</label>
                      <input
                        type="text"
                        value={returnerContact}
                        onChange={(e) => setReturnerContact(e.target.value)}
                        placeholder="Phone or corporate email"
                        className="mt-1 w-full rounded-lg border border-slate-200 px-3 py-2 text-xs"
                      />
                    </div>
                    <div>
                      <label className="block font-medium text-slate-700">Additional Remarks</label>
                      <input
                        type="text"
                        value={returnRemarks}
                        onChange={(e) => setReturnRemarks(e.target.value)}
                        placeholder="Packaging, accessories, or transport context"
                        className="mt-1 w-full rounded-lg border border-slate-200 px-3 py-2 text-xs"
                      />
                    </div>
                  </div>
                </>
              )}

              <div className="flex items-center justify-end gap-2.5 border-t border-slate-200 pt-4">
                <button
                  type="button"
                  onClick={() => setShowInitiateModal(false)}
                  className="rounded-lg border border-slate-200 bg-white px-4 py-2 text-xs font-medium text-slate-700 hover:bg-slate-50"
                >
                  Cancel
                </button>
                <button
                  type="submit"
                  disabled={submittingInitiate || !selectedRequestGroup}
                  className="inline-flex items-center gap-1.5 rounded-lg bg-[#2563EB] px-4 py-2 text-xs font-medium text-white hover:bg-[#1D4ED8] disabled:opacity-60"
                >
                  <ClipboardCheck className="h-4 w-4" />
                  {submittingInitiate ? 'Submitting Return...' : 'Submit Return for Security Gate Entry'}
                </button>
              </div>
            </form>
          </div>
        </div>
      )}

      {/* Security Entry Verification Modal */}
      {securityTarget && (
        <div
          className="fixed inset-0 z-50 flex items-center justify-center bg-[#060B18]/75 p-4 backdrop-blur-xs"
          role="dialog"
          aria-modal="true"
          aria-label="Security Entry Verification"
        >
          <div className="flex max-h-[92vh] w-full max-w-3xl flex-col overflow-hidden rounded-xl border border-slate-200 bg-white shadow-2xl">
            <div className="flex items-center justify-between border-b border-slate-200 bg-[#080E1F] px-6 py-4 text-white">
              <div>
                <h2 className="font-display text-base font-semibold">
                  Security Entry Verification · {securityTarget.return_ref}
                </h2>
                <p className="text-xs text-slate-300">
                  Gate Pass {securityTarget.gate_pass_number} · Client: {securityTarget.client_or_recipient}
                </p>
              </div>
              <button
                type="button"
                onClick={() => setSecurityTarget(null)}
                className="rounded-lg p-1.5 text-slate-300 hover:bg-white/10 hover:text-white"
              >
                <X className="h-5 w-5" />
              </button>
            </div>

            <form onSubmit={handleSecurityVerifySubmit} className="flex-1 space-y-5 overflow-y-auto p-6 text-xs">
              <div className="grid grid-cols-1 gap-4 sm:grid-cols-3">
                <div>
                  <label className="block font-medium text-slate-700">Returner Full Name *</label>
                  <input
                    type="text"
                    required
                    value={secReturnerName}
                    onChange={(e) => setSecReturnerName(e.target.value)}
                    className="mt-1 w-full rounded-lg border border-slate-200 px-3 py-2 text-xs"
                  />
                </div>
                <div>
                  <label className="block font-medium text-slate-700">Employee / National ID *</label>
                  <input
                    type="text"
                    required
                    value={secReturnerId}
                    onChange={(e) => setSecReturnerId(e.target.value)}
                    placeholder="Restricted to Security & Admin"
                    className="mt-1 w-full rounded-lg border border-slate-200 px-3 py-2 font-mono text-xs"
                  />
                </div>
                <div>
                  <label className="block font-medium text-slate-700">Vehicle Registration *</label>
                  <input
                    type="text"
                    required
                    value={secVehicleReg}
                    onChange={(e) => setSecVehicleReg(e.target.value)}
                    placeholder="e.g. KDL 412T"
                    className="mt-1 w-full rounded-lg border border-slate-200 px-3 py-2 font-mono text-xs uppercase"
                  />
                </div>
              </div>

              <div className="space-y-2.5">
                <p className="font-semibold text-slate-900">Physical Count & Serial Inspection</p>
                {(securityTarget.items || []).map((item) => {
                  const d = secItemsDraft[item.id];
                  const shortfall = (d?.received_quantity ?? item.initiated_quantity) < item.initiated_quantity;
                  return (
                    <div key={item.id} className="rounded-lg border border-slate-200 bg-slate-50/60 p-3.5">
                      <div className="flex flex-col gap-3 sm:flex-row sm:items-center sm:justify-between">
                        <div>
                          <p className="font-mono font-semibold text-slate-900">
                            {item.asset_id} · {item.equipment_name}
                          </p>
                          <p className="mt-0.5 font-mono text-[11px] text-slate-500">
                            Initiated: {item.initiated_quantity} ({item.source_state}) · Reported Condition: {item.reported_condition}
                          </p>
                          {(item.kit_serial_number || item.ut_id || item.router_serial_number) && (
                            <p className="mt-0.5 font-mono text-[11px] text-slate-600">
                              {[
                                item.kit_serial_number ? `Kit: ${item.kit_serial_number}` : '',
                                item.ut_id ? `UT: ${item.ut_id}` : '',
                                item.router_serial_number ? `Router: ${item.router_serial_number}` : '',
                              ]
                                .filter(Boolean)
                                .join(' · ')}
                            </p>
                          )}
                        </div>

                        <div className="flex flex-wrap items-center gap-3">
                          <div>
                            <label className="block text-[11px] text-slate-600">Gate Received Qty</label>
                            <input
                              type="number"
                              min={0}
                              max={item.initiated_quantity}
                              value={d?.received_quantity ?? item.initiated_quantity}
                              onChange={(e) =>
                                setSecItemsDraft((prev) => ({
                                  ...prev,
                                  [item.id]: {
                                    ...prev[item.id],
                                    received_quantity: Math.max(
                                      0,
                                      Math.min(item.initiated_quantity, Number(e.target.value) || 0)
                                    ),
                                  },
                                }))
                              }
                              className="mt-0.5 w-24 rounded border border-slate-200 bg-white px-2 py-1 font-mono text-xs"
                            />
                          </div>
                          <label className="flex items-center gap-1.5 text-[11px] text-slate-700">
                            <input
                              type="checkbox"
                              checked={Boolean(d?.physical_verified)}
                              onChange={(e) =>
                                setSecItemsDraft((prev) => ({
                                  ...prev,
                                  [item.id]: { ...prev[item.id], physical_verified: e.target.checked },
                                }))
                              }
                            />
                            Physical Verified
                          </label>
                          <label className="flex items-center gap-1.5 text-[11px] text-slate-700">
                            <input
                              type="checkbox"
                              checked={Boolean(d?.serial_verified)}
                              onChange={(e) =>
                                setSecItemsDraft((prev) => ({
                                  ...prev,
                                  [item.id]: { ...prev[item.id], serial_verified: e.target.checked },
                                }))
                              }
                            />
                            Serial Verified
                          </label>
                        </div>
                      </div>
                      {shortfall && (
                        <p className="mt-2 rounded border border-amber-200 bg-amber-50 px-2.5 py-1 text-[11px] text-amber-800">
                          Shortfall detected: unreceived units ({item.initiated_quantity - (d?.received_quantity ?? 0)}) will revert to {item.source_state} and log a discrepancy.
                        </p>
                      )}
                    </div>
                  );
                })}
              </div>

              <div>
                <label className="block font-medium text-slate-700">Gate Inspection Remarks</label>
                <textarea
                  rows={2}
                  value={secRemarks}
                  onChange={(e) => setSecRemarks(e.target.value)}
                  placeholder="Condition notes, seal checks, or discrepancy explanation..."
                  className="mt-1 w-full rounded-lg border border-slate-200 px-3 py-2 text-xs"
                />
              </div>

              <label className="flex items-start gap-2.5 rounded-lg border border-slate-200 bg-slate-50 p-3 cursor-pointer">
                <input
                  type="checkbox"
                  checked={secConfirmed}
                  onChange={(e) => setSecConfirmed(e.target.checked)}
                  className="mt-0.5 h-4 w-4 rounded border-slate-300 text-blue-600"
                />
                <span className="text-xs text-slate-700">
                  I confirm physical gate entry verification and serial inspection have been completed for this incoming return.
                </span>
              </label>

              <div className="flex items-center justify-end gap-2.5 border-t border-slate-200 pt-4">
                <button
                  type="button"
                  onClick={() => setSecurityTarget(null)}
                  className="rounded-lg border border-slate-200 bg-white px-4 py-2 text-xs font-medium text-slate-700 hover:bg-slate-50"
                >
                  Cancel
                </button>
                <button
                  type="submit"
                  disabled={submittingSecurity || !secConfirmed}
                  className="inline-flex items-center gap-1.5 rounded-lg bg-[#2563EB] px-4 py-2 text-xs font-medium text-white hover:bg-[#1D4ED8] disabled:opacity-60"
                >
                  <ShieldCheck className="h-4 w-4" />
                  {submittingSecurity ? 'Recording Gate Entry...' : 'Confirm Security Gate Entry'}
                </button>
              </div>
            </form>
          </div>
        </div>
      )}

      {/* Stock Controller Receipt Confirmation Modal */}
      {stockTarget && (
        <div
          className="fixed inset-0 z-50 flex items-center justify-center bg-[#060B18]/75 p-4 backdrop-blur-xs"
          role="dialog"
          aria-modal="true"
          aria-label="Stock Controller Receipt Confirmation"
        >
          <div className="flex max-h-[92vh] w-full max-w-4xl flex-col overflow-hidden rounded-xl border border-slate-200 bg-white shadow-2xl">
            <div className="flex items-center justify-between border-b border-slate-200 bg-[#080E1F] px-6 py-4 text-white">
              <div>
                <h2 className="font-display text-base font-semibold">
                  Stock Controller Receipt Confirmation · {stockTarget.return_ref}
                </h2>
                <p className="text-xs text-slate-300">
                  Classify returned units into Available, Under Maintenance, or Faulty stock and record warehouse storage location.
                </p>
              </div>
              <button
                type="button"
                onClick={() => setStockTarget(null)}
                className="rounded-lg p-1.5 text-slate-300 hover:bg-white/10 hover:text-white"
              >
                <X className="h-5 w-5" />
              </button>
            </div>

            <form onSubmit={handleStockConfirmSubmit} className="flex-1 space-y-5 overflow-y-auto p-6 text-xs">
              {(stockTarget.items || [])
                .filter((item) => (item.security_received_quantity ?? item.initiated_quantity) > 0)
                .map((item) => {
                  const maxQty = item.security_received_quantity ?? item.initiated_quantity;
                  const d = stockItemsDraft[item.id];
                  const isSerialized = item.tracking_mode === 'serialized';
                  const availQty = d?.available_qty ?? 0;
                  const maintQty = d?.under_maintenance_qty ?? 0;
                  const faultyQty = d?.faulty_qty ?? 0;
                  const sumQty = availQty + maintQty + faultyQty;
                  const damagedBlocked = isSerialized
                    ? d?.actual_condition === 'Damaged' && availQty > 0
                    : availQty > 0 && d?.available_condition === 'Damaged';

                  return (
                    <div key={item.id} className="rounded-lg border border-slate-200 bg-slate-50/50 p-4 space-y-3">
                      <div className="flex flex-wrap items-center justify-between gap-2">
                        <div>
                          <p className="font-mono font-semibold text-slate-900">
                            {item.asset_id} · {item.equipment_name}
                          </p>
                          <p className="font-mono text-[11px] text-slate-500">
                            Security Gate Count: {maxQty} · Reported: {item.reported_condition}
                          </p>
                        </div>
                        <span className="font-mono text-[11px] font-medium text-slate-700 tabular-nums">
                          Classified: {sumQty} / {maxQty}
                        </span>
                      </div>

                      {isSerialized ? (
                        <div className="grid grid-cols-1 gap-3 sm:grid-cols-2 lg:grid-cols-5">
                          <div className="sm:col-span-2">
                            <label className="block text-[11px] font-medium text-slate-700">
                              Target Inventory Status
                            </label>
                            <select
                              value={
                                availQty === 1
                                  ? 'Available'
                                  : maintQty === 1
                                    ? 'Under Maintenance'
                                    : faultyQty === 1
                                      ? 'Faulty'
                                      : 'None'
                              }
                              onChange={(e) => {
                                const val = e.target.value;
                                setStockItemsDraft((prev) => ({
                                  ...prev,
                                  [item.id]: {
                                    ...prev[item.id],
                                    available_qty: val === 'Available' ? 1 : 0,
                                    under_maintenance_qty: val === 'Under Maintenance' ? 1 : 0,
                                    faulty_qty: val === 'Faulty' ? 1 : 0,
                                  },
                                }));
                              }}
                              className="mt-1 w-full rounded border border-slate-200 bg-white px-2.5 py-1.5 text-xs"
                            >
                              <option value="Available">Available</option>
                              <option value="Under Maintenance">Under Maintenance</option>
                              <option value="Faulty">Faulty</option>
                              <option value="None">Not Received (0 / Discrepancy)</option>
                            </select>
                          </div>

                          <div>
                            <label className="block text-[11px] font-medium text-slate-700">Inspected Condition</label>
                            <select
                              value={d?.actual_condition ?? 'Good'}
                              onChange={(e) => {
                                const cond = e.target.value as EquipmentCondition;
                                setStockItemsDraft((prev) => {
                                  const cur = prev[item.id];
                                  const shouldShift = cond === 'Damaged' && cur.available_qty > 0;
                                  return {
                                    ...prev,
                                    [item.id]: {
                                      ...cur,
                                      actual_condition: cond,
                                      available_qty: shouldShift ? 0 : cur.available_qty,
                                      faulty_qty: shouldShift ? cur.faulty_qty + cur.available_qty : cur.faulty_qty,
                                    },
                                  };
                                });
                              }}
                              className="mt-1 w-full rounded border border-slate-200 bg-white px-2.5 py-1.5 text-xs"
                            >
                              {EQUIPMENT_CONDITIONS.map((c) => (
                                <option key={c} value={c}>
                                  {c}
                                </option>
                              ))}
                            </select>
                          </div>

                          <div className="lg:col-span-2">
                            <label className="block text-[11px] font-medium text-slate-700">
                              Warehouse Storage Location *
                            </label>
                            <input
                              type="text"
                              required
                              value={d?.storage_location ?? ''}
                              onChange={(e) =>
                                setStockItemsDraft((prev) => ({
                                  ...prev,
                                  [item.id]: { ...prev[item.id], storage_location: e.target.value },
                                }))
                              }
                              placeholder="e.g. Rack B2 / Quarantine Cage"
                              className="mt-1 w-full rounded border border-slate-200 bg-white px-2.5 py-1.5 text-xs"
                            />
                          </div>
                        </div>
                      ) : (
                        <div className="space-y-3">
                          <div className="grid grid-cols-1 gap-3 sm:grid-cols-3">
                            <div>
                              <label className="block text-[11px] font-medium text-emerald-700">Available Qty</label>
                              <input
                                type="number"
                                min={0}
                                max={maxQty}
                                value={availQty}
                                onChange={(e) =>
                                  setStockItemsDraft((prev) => ({
                                    ...prev,
                                    [item.id]: {
                                      ...prev[item.id],
                                      available_qty: Math.max(0, Number(e.target.value) || 0),
                                    },
                                  }))
                                }
                                className="mt-1 w-full rounded border border-slate-200 bg-white px-2 py-1.5 font-mono text-xs"
                              />
                            </div>
                            <div>
                              <label className="block text-[11px] font-medium text-orange-700">Maintenance Qty</label>
                              <input
                                type="number"
                                min={0}
                                max={maxQty}
                                value={maintQty}
                                onChange={(e) =>
                                  setStockItemsDraft((prev) => ({
                                    ...prev,
                                    [item.id]: {
                                      ...prev[item.id],
                                      under_maintenance_qty: Math.max(0, Number(e.target.value) || 0),
                                    },
                                  }))
                                }
                                className="mt-1 w-full rounded border border-slate-200 bg-white px-2 py-1.5 font-mono text-xs"
                              />
                            </div>
                            <div>
                              <label className="block text-[11px] font-medium text-red-700">Faulty Qty</label>
                              <input
                                type="number"
                                min={0}
                                max={maxQty}
                                value={faultyQty}
                                onChange={(e) =>
                                  setStockItemsDraft((prev) => ({
                                    ...prev,
                                    [item.id]: {
                                      ...prev[item.id],
                                      faulty_qty: Math.max(0, Number(e.target.value) || 0),
                                    },
                                  }))
                                }
                                className="mt-1 w-full rounded border border-slate-200 bg-white px-2 py-1.5 font-mono text-xs"
                              />
                            </div>
                          </div>

                          <div className="space-y-2">
                            {availQty > 0 && (
                              <div className="grid grid-cols-1 gap-2.5 rounded border border-emerald-200 bg-emerald-50/50 p-2.5 sm:grid-cols-2">
                                <div>
                                  <label className="block text-[11px] font-medium text-emerald-800">
                                    Available ({availQty}) · Inspected Condition *
                                  </label>
                                  <select
                                    value={d?.available_condition ?? 'Good'}
                                    onChange={(e) => {
                                      const cond = e.target.value as EquipmentCondition;
                                      setStockItemsDraft((prev) => ({
                                        ...prev,
                                        [item.id]: { ...prev[item.id], available_condition: cond },
                                      }));
                                    }}
                                    className="mt-1 w-full rounded border border-slate-200 bg-white px-2.5 py-1.5 text-xs"
                                  >
                                    {EQUIPMENT_CONDITIONS.map((c) => (
                                      <option key={c} value={c}>
                                        {c}
                                      </option>
                                    ))}
                                  </select>
                                </div>
                                <div>
                                  <label className="block text-[11px] font-medium text-emerald-800">
                                    Available ({availQty}) · Storage Location *
                                  </label>
                                  <input
                                    type="text"
                                    required
                                    minLength={2}
                                    value={d?.available_location ?? ''}
                                    onChange={(e) =>
                                      setStockItemsDraft((prev) => ({
                                        ...prev,
                                        [item.id]: { ...prev[item.id], available_location: e.target.value },
                                      }))
                                    }
                                    placeholder="e.g. Rack A1 / Central Warehouse"
                                    className="mt-1 w-full rounded border border-slate-200 bg-white px-2.5 py-1.5 text-xs"
                                  />
                                </div>
                              </div>
                            )}

                            {maintQty > 0 && (
                              <div className="grid grid-cols-1 gap-2.5 rounded border border-orange-200 bg-orange-50/50 p-2.5 sm:grid-cols-2">
                                <div>
                                  <label className="block text-[11px] font-medium text-orange-800">
                                    Maintenance ({maintQty}) · Inspected Condition *
                                  </label>
                                  <select
                                    value={d?.maintenance_condition ?? 'Fair'}
                                    onChange={(e) => {
                                      const cond = e.target.value as EquipmentCondition;
                                      setStockItemsDraft((prev) => ({
                                        ...prev,
                                        [item.id]: { ...prev[item.id], maintenance_condition: cond },
                                      }));
                                    }}
                                    className="mt-1 w-full rounded border border-slate-200 bg-white px-2.5 py-1.5 text-xs"
                                  >
                                    {EQUIPMENT_CONDITIONS.map((c) => (
                                      <option key={c} value={c}>
                                        {c}
                                      </option>
                                    ))}
                                  </select>
                                </div>
                                <div>
                                  <label className="block text-[11px] font-medium text-orange-800">
                                    Maintenance ({maintQty}) · Storage Location *
                                  </label>
                                  <input
                                    type="text"
                                    required
                                    minLength={2}
                                    value={d?.maintenance_location ?? ''}
                                    onChange={(e) =>
                                      setStockItemsDraft((prev) => ({
                                        ...prev,
                                        [item.id]: { ...prev[item.id], maintenance_location: e.target.value },
                                      }))
                                    }
                                    placeholder="e.g. Maintenance Workshop Bay M2"
                                    className="mt-1 w-full rounded border border-slate-200 bg-white px-2.5 py-1.5 text-xs"
                                  />
                                </div>
                              </div>
                            )}

                            {faultyQty > 0 && (
                              <div className="grid grid-cols-1 gap-2.5 rounded border border-red-200 bg-red-50/50 p-2.5 sm:grid-cols-2">
                                <div>
                                  <label className="block text-[11px] font-medium text-red-800">
                                    Faulty ({faultyQty}) · Inspected Condition *
                                  </label>
                                  <select
                                    value={d?.faulty_condition ?? 'Damaged'}
                                    onChange={(e) => {
                                      const cond = e.target.value as EquipmentCondition;
                                      setStockItemsDraft((prev) => ({
                                        ...prev,
                                        [item.id]: { ...prev[item.id], faulty_condition: cond },
                                      }));
                                    }}
                                    className="mt-1 w-full rounded border border-slate-200 bg-white px-2.5 py-1.5 text-xs"
                                  >
                                    {EQUIPMENT_CONDITIONS.map((c) => (
                                      <option key={c} value={c}>
                                        {c}
                                      </option>
                                    ))}
                                  </select>
                                </div>
                                <div>
                                  <label className="block text-[11px] font-medium text-red-800">
                                    Faulty ({faultyQty}) · Storage Location *
                                  </label>
                                  <input
                                    type="text"
                                    required
                                    minLength={2}
                                    value={d?.faulty_location ?? ''}
                                    onChange={(e) =>
                                      setStockItemsDraft((prev) => ({
                                        ...prev,
                                        [item.id]: { ...prev[item.id], faulty_location: e.target.value },
                                      }))
                                    }
                                    placeholder="e.g. Faulty / Quarantine Cage"
                                    className="mt-1 w-full rounded border border-slate-200 bg-white px-2.5 py-1.5 text-xs"
                                  />
                                </div>
                              </div>
                            )}

                            {sumQty === 0 && (
                              <div className="grid grid-cols-1 gap-2.5 rounded border border-slate-200 bg-white p-2.5 sm:grid-cols-2">
                                <div>
                                  <label className="block text-[11px] font-medium text-slate-700">
                                    Inspected Condition *
                                  </label>
                                  <select
                                    value={d?.actual_condition ?? 'Good'}
                                    onChange={(e) => {
                                      const cond = e.target.value as EquipmentCondition;
                                      setStockItemsDraft((prev) => ({
                                        ...prev,
                                        [item.id]: { ...prev[item.id], actual_condition: cond },
                                      }));
                                    }}
                                    className="mt-1 w-full rounded border border-slate-200 bg-white px-2.5 py-1.5 text-xs"
                                  >
                                    {EQUIPMENT_CONDITIONS.map((c) => (
                                      <option key={c} value={c}>
                                        {c}
                                      </option>
                                    ))}
                                  </select>
                                </div>
                                <div>
                                  <label className="block text-[11px] font-medium text-slate-700">
                                    Warehouse Intake / Discrepancy Location *
                                  </label>
                                  <input
                                    type="text"
                                    required
                                    minLength={2}
                                    value={d?.storage_location ?? ''}
                                    onChange={(e) =>
                                      setStockItemsDraft((prev) => ({
                                        ...prev,
                                        [item.id]: { ...prev[item.id], storage_location: e.target.value },
                                      }))
                                    }
                                    placeholder="e.g. Central Warehouse · Intake Bay"
                                    className="mt-1 w-full rounded border border-slate-200 bg-white px-2.5 py-1.5 text-xs"
                                  />
                                </div>
                              </div>
                            )}
                          </div>
                        </div>
                      )}

                      {damagedBlocked && (
                        <p className="rounded border border-red-200 bg-red-50 px-2.5 py-1.5 text-[11px] text-red-800">
                          Damaged equipment cannot be restored to Available inventory.
                        </p>
                      )}

                      <div className="grid grid-cols-1 gap-3 sm:grid-cols-2">
                        <input
                          type="text"
                          value={d?.inspection_notes ?? ''}
                          onChange={(e) =>
                            setStockItemsDraft((prev) => ({
                              ...prev,
                              [item.id]: { ...prev[item.id], inspection_notes: e.target.value },
                            }))
                          }
                          placeholder="Item technical inspection notes..."
                          className="rounded border border-slate-200 bg-white px-2.5 py-1.5 text-xs"
                        />
                        <input
                          type="text"
                          value={d?.discrepancy_notes ?? ''}
                          onChange={(e) =>
                            setStockItemsDraft((prev) => ({
                              ...prev,
                              [item.id]: { ...prev[item.id], discrepancy_notes: e.target.value },
                            }))
                          }
                          placeholder="Discrepancy / missing accessories note (if any)..."
                          className="rounded border border-slate-200 bg-white px-2.5 py-1.5 text-xs"
                        />
                      </div>
                    </div>
                  );
                })}

              <div>
                <label className="block font-medium text-slate-700">Overall Stock Receipt Remarks</label>
                <textarea
                  rows={2}
                  value={stockNotes}
                  onChange={(e) => setStockNotes(e.target.value)}
                  placeholder="Optional warehouse intake summary..."
                  className="mt-1 w-full rounded-lg border border-slate-200 px-3 py-2 text-xs"
                />
              </div>

              <div className="flex items-center justify-end gap-2.5 border-t border-slate-200 pt-4">
                <button
                  type="button"
                  onClick={() => setStockTarget(null)}
                  className="rounded-lg border border-slate-200 bg-white px-4 py-2 text-xs font-medium text-slate-700 hover:bg-slate-50"
                >
                  Cancel
                </button>
                <button
                  type="submit"
                  disabled={submittingStock}
                  className="inline-flex items-center gap-1.5 rounded-lg bg-[#0F172A] px-4 py-2 text-xs font-medium text-white hover:bg-[#1E293B] disabled:opacity-60"
                >
                  <PackageCheck className="h-4 w-4" />
                  {submittingStock ? 'Confirming & Updating Stock...' : 'Confirm Receipt & Update Inventory'}
                </button>
              </div>
            </form>
          </div>
        </div>
      )}

      {/* Return Detail & Printable Acknowledgement Modal */}
      {detailReturn && (
        <div
          className="fixed inset-0 z-50 flex items-center justify-center bg-[#060B18]/75 p-4 backdrop-blur-xs print:static print:bg-white print:p-0"
          role="dialog"
          aria-modal="true"
          aria-label="Equipment Return Details"
        >
          <div className="flex max-h-[92vh] w-full max-w-4xl flex-col overflow-hidden rounded-xl border border-slate-200 bg-white shadow-2xl print:max-h-none print:border-0 print:shadow-none">
            <div className="flex flex-wrap items-center justify-between gap-3 border-b border-slate-200 bg-[#080E1F] px-6 py-4 text-white print:hidden">
              <div>
                <h2 className="font-display text-base font-semibold">
                  Return Acknowledgement · {detailReturn.return_ref}
                </h2>
                <p className="text-xs text-slate-300">
                  {detailReturn.request_ref} · {detailReturn.gate_pass_number} · Status: {detailReturn.status}
                </p>
              </div>

              <div className="flex items-center gap-2">
                <button
                  type="button"
                  onClick={() => window.print()}
                  className="inline-flex items-center gap-1.5 rounded-lg border border-white/15 bg-white/10 px-3 py-1.5 text-xs font-medium text-white hover:bg-white/15"
                >
                  <Printer className="h-3.5 w-3.5" />
                  Print
                </button>
                <button
                  type="button"
                  disabled={downloadingPdf}
                  onClick={() => handleDownloadReturnPdf(detailReturn)}
                  className="inline-flex items-center gap-1.5 rounded-lg bg-[#2563EB] px-3 py-1.5 text-xs font-medium text-white hover:bg-[#1D4ED8] disabled:opacity-60"
                >
                  <Download className="h-3.5 w-3.5" />
                  {downloadingPdf ? 'Generating PDF...' : 'Download Return PDF'}
                </button>
                <button
                  type="button"
                  onClick={() => setDetailReturn(null)}
                  className="rounded-lg p-1.5 text-slate-300 hover:bg-white/10 hover:text-white"
                >
                  <X className="h-5 w-5" />
                </button>
              </div>
            </div>

            <div className="flex-1 space-y-6 overflow-y-auto p-6 text-xs print:overflow-visible">
              <div className="grid grid-cols-1 gap-4 sm:grid-cols-3">
                <div className="rounded-lg border border-slate-200 bg-slate-50/70 p-3.5">
                  <p className="text-slate-500">Original Request & Gate Pass</p>
                  <p className="mt-1 font-mono font-semibold text-slate-900">
                    {detailReturn.request_ref} · {detailReturn.gate_pass_number}
                  </p>
                  <p className="mt-1 text-slate-700">
                    {detailReturn.original_requester_name} ({detailReturn.department_code})
                  </p>
                </div>
                <div className="rounded-lg border border-slate-200 bg-slate-50/70 p-3.5">
                  <p className="text-slate-500">Client & Deployment Site</p>
                  <p className="mt-1 font-semibold text-slate-900">{detailReturn.client_or_recipient}</p>
                  <p className="mt-1 text-slate-700">{detailReturn.deployment_site}</p>
                </div>
                <div className="rounded-lg border border-slate-200 bg-slate-50/70 p-3.5">
                  <p className="text-slate-500">Return Reason & Returner</p>
                  <p className="mt-1 font-semibold text-slate-900">{detailReturn.return_reason}</p>
                  <p className="mt-1 text-slate-700">
                    {detailReturn.returner_name}
                    {detailReturn.returner_contact ? ` · ${detailReturn.returner_contact}` : ''}
                  </p>
                </div>
              </div>

              {detailReturn.status === 'Cancelled' && (
                <div className="rounded-lg border border-slate-200 bg-slate-100 p-3.5 text-slate-800">
                  <strong>Cancelled Pre-Gate Entry:</strong> {detailReturn.cancellation_reason || 'Cancelled prior to gate verification'}
                  {detailReturn.cancelled_by_name ? ` · By ${detailReturn.cancelled_by_name}` : ''}
                </div>
              )}

              {detailReturn.has_discrepancy && (
                <div className="rounded-lg border border-red-200 bg-red-50 p-3.5 text-red-900">
                  <strong>Discrepancy Recorded:</strong> {detailReturn.discrepancy_summary || 'Quantity shortfall or inspection variance logged.'}
                </div>
              )}

              {detailReturn.discrepancies && detailReturn.discrepancies.length > 0 && (
                <div className="rounded-lg border border-slate-200 bg-white">
                  <div className="border-b border-slate-100 px-4 py-2.5">
                    <h3 className="font-display text-sm font-semibold text-slate-900">
                      Warehouse Discrepancy Holds & Resolutions
                    </h3>
                  </div>
                  <div className="divide-y divide-slate-100">
                    {detailReturn.discrepancies.map((disc) => (
                      <div key={disc.id} className="flex flex-col gap-2 px-4 py-3 sm:flex-row sm:items-center sm:justify-between">
                        <div>
                          <div className="flex flex-wrap items-center gap-2">
                            <span className="font-mono font-semibold text-slate-900">{disc.discrepancy_ref}</span>
                            <span className="font-mono text-slate-700">{disc.asset_id}</span>
                            <span
                              className={`rounded border px-2 py-0.5 text-[11px] font-medium ${
                                disc.status === 'Open'
                                  ? 'border-amber-200 bg-amber-50 text-amber-800'
                                  : 'border-emerald-200 bg-emerald-50 text-emerald-700'
                              }`}
                            >
                              {disc.status} · Held Qty {disc.discrepancy_quantity}
                            </span>
                          </div>
                          <p className="mt-1 text-slate-600">{disc.discrepancy_reason}</p>
                          {disc.status === 'Resolved' && (
                            <p className="mt-1 font-mono text-[11px] text-emerald-700">
                              Resolved: {disc.resolution_disposition} · {disc.resolution_notes}
                              {disc.resolved_by_name ? ` (${disc.resolved_by_name})` : ''}
                            </p>
                          )}
                        </div>
                        {disc.status === 'Open' &&
                          (currentUser.role === 'Stock Controller' || currentUser.role === 'Administrator') && (
                            <button
                              type="button"
                              onClick={() => openResolveDiscrepancyModal(disc)}
                              className="shrink-0 rounded-md bg-[#0F172A] px-3 py-1.5 text-[11px] font-medium text-white hover:bg-[#1E293B]"
                            >
                              Resolve Discrepancy
                            </button>
                          )}
                      </div>
                    ))}
                  </div>
                </div>
              )}

              <div>
                <h3 className="font-display text-sm font-semibold text-slate-900">Returned Items</h3>
                <div className="mt-2 overflow-x-auto rounded-lg border border-slate-200">
                  <table className="w-full text-left text-xs">
                    <thead>
                      <tr className="border-b border-slate-200 bg-slate-50 text-slate-500">
                        <th className="px-3.5 py-2 font-medium">Asset ID</th>
                        <th className="px-3.5 py-2 font-medium">Equipment & Serials</th>
                        <th className="px-3.5 py-2 font-medium">Src</th>
                        <th className="px-3.5 py-2 font-medium">Init / Sec / Stk</th>
                        <th className="px-3.5 py-2 font-medium">Avail / Maint / Faulty</th>
                        <th className="px-3.5 py-2 font-medium">Condition & Storage</th>
                      </tr>
                    </thead>
                    <tbody className="divide-y divide-slate-100">
                      {(detailReturn.items || []).map((item) => (
                        <tr key={item.id}>
                          <td className="px-3.5 py-2.5 font-mono font-semibold text-slate-900">
                            {canOpenPassport && onOpenPassport ? (
                              <button
                                type="button"
                                onClick={() => onOpenPassport(item.equipment_item_id)}
                                className="text-blue-700 hover:underline"
                              >
                                {item.asset_id}
                              </button>
                            ) : (
                              item.asset_id
                            )}
                          </td>
                          <td className="px-3.5 py-2.5">
                            <p className="font-medium text-slate-900">{item.equipment_name}</p>
                            {(item.kit_serial_number || item.ut_id || item.router_serial_number) && (
                              <p className="font-mono text-[11px] text-slate-500">
                                {[
                                  item.kit_serial_number ? `Kit:${item.kit_serial_number}` : '',
                                  item.ut_id ? `UT:${item.ut_id}` : '',
                                  item.router_serial_number ? `Rtr:${item.router_serial_number}` : '',
                                ]
                                  .filter(Boolean)
                                  .join(' · ')}
                              </p>
                            )}
                          </td>
                          <td className="px-3.5 py-2.5">{item.source_state}</td>
                          <td className="px-3.5 py-2.5 font-mono tabular-nums">
                            {item.initiated_quantity} / {item.security_received_quantity ?? '—'} / {item.stock_confirmed_quantity ?? '—'}
                          </td>
                          <td className="px-3.5 py-2.5 font-mono tabular-nums">
                            {item.classified_available_qty} / {item.classified_maintenance_qty} / {item.classified_faulty_qty}
                          </td>
                          <td className="px-3.5 py-2.5">
                            {item.available_storage_location ||
                            item.maintenance_storage_location ||
                            item.faulty_storage_location ? (
                              <div className="space-y-0.5 text-[11px]">
                                {item.classified_available_qty > 0 && (
                                  <p className="text-emerald-800">
                                    Avail ({item.classified_available_qty}):{' '}
                                    {item.available_condition || item.actual_condition} ·{' '}
                                    {item.available_storage_location || item.storage_location}
                                  </p>
                                )}
                                {item.classified_maintenance_qty > 0 && (
                                  <p className="text-orange-800">
                                    Maint ({item.classified_maintenance_qty}):{' '}
                                    {item.maintenance_condition || item.actual_condition} ·{' '}
                                    {item.maintenance_storage_location || item.storage_location}
                                  </p>
                                )}
                                {item.classified_faulty_qty > 0 && (
                                  <p className="text-red-800">
                                    Faulty ({item.classified_faulty_qty}):{' '}
                                    {item.faulty_condition || item.actual_condition} ·{' '}
                                    {item.faulty_storage_location || item.storage_location}
                                  </p>
                                )}
                                {item.classified_available_qty === 0 &&
                                  item.classified_maintenance_qty === 0 &&
                                  item.classified_faulty_qty === 0 && (
                                    <>
                                      <p className="font-medium text-slate-800">
                                        {item.actual_condition || item.reported_condition}
                                      </p>
                                      <p className="text-slate-500">
                                        {item.storage_location || 'Pending stock receipt'}
                                      </p>
                                    </>
                                  )}
                              </div>
                            ) : (
                              <>
                                <p className="font-medium text-slate-800">
                                  {item.actual_condition || item.reported_condition}
                                </p>
                                <p className="text-[11px] text-slate-500">
                                  {item.storage_location || 'Pending stock receipt'}
                                </p>
                              </>
                            )}
                          </td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                </div>
              </div>

              {/* Audit Trail Sign-Offs */}
              <div className="grid grid-cols-1 gap-3 sm:grid-cols-3">
                <div className="rounded-lg border border-slate-200 p-3.5">
                  <p className="font-medium text-slate-500">1. Return Initiated</p>
                  <p className="mt-1 font-semibold text-slate-900">{detailReturn.initiated_by_name}</p>
                  <p className="text-slate-600">{detailReturn.initiated_by_role}</p>
                  <p className="mt-1 font-mono text-[11px] text-slate-500 tabular-nums">
                    {formatDateTime(detailReturn.initiated_at)}
                  </p>
                </div>

                <div className="rounded-lg border border-slate-200 p-3.5">
                  <p className="font-medium text-slate-500">2. Security Entry Verification</p>
                  {detailReturn.security_verification ? (
                    <>
                      <p className="mt-1 font-semibold text-slate-900">
                        {detailReturn.security_verification.security_officer_name}
                      </p>
                      <p className="font-mono text-[11px] text-slate-600">
                        Veh: {detailReturn.security_verification.vehicle_registration} · ID: {detailReturn.security_verification.returner_id_number}
                      </p>
                      <p className="mt-1 font-mono text-[11px] text-slate-500 tabular-nums">
                        {formatDateTime(detailReturn.security_verification.entered_at)}
                      </p>
                    </>
                  ) : (
                    <p className="mt-1 text-slate-400">Pending Security Officer verification</p>
                  )}
                </div>

                <div className="rounded-lg border border-slate-200 p-3.5">
                  <p className="font-medium text-slate-500">3. Stock Controller Confirmation</p>
                  {detailReturn.stock_confirmed_by_name ? (
                    <>
                      <p className="mt-1 font-semibold text-slate-900">{detailReturn.stock_confirmed_by_name}</p>
                      <p className="text-slate-600">{detailReturn.stock_confirmed_by_designation}</p>
                      <p className="mt-1 font-mono text-[11px] text-slate-500 tabular-nums">
                        {formatDateTime(detailReturn.stock_confirmed_at)}
                      </p>
                    </>
                  ) : (
                    <p className="mt-1 text-slate-400">Pending Stock Controller intake</p>
                  )}
                </div>
              </div>
            </div>
          </div>
        </div>
      )}

      {/* Cancel Return Modal (Pre-Security Entry Only) */}
      {cancelTarget && (
        <div
          className="fixed inset-0 z-50 flex items-center justify-center bg-[#060B18]/75 p-4 backdrop-blur-xs"
          role="dialog"
          aria-modal="true"
          aria-label="Cancel Equipment Return"
        >
          <div className="w-full max-w-md overflow-hidden rounded-xl border border-slate-200 bg-white shadow-2xl">
            <div className="flex items-center justify-between border-b border-slate-200 bg-[#080E1F] px-5 py-3.5 text-white">
              <h2 className="font-display text-sm font-semibold">Cancel Return · {cancelTarget.return_ref}</h2>
              <button
                type="button"
                onClick={() => setCancelTarget(null)}
                className="rounded p-1 text-slate-300 hover:bg-white/10 hover:text-white"
              >
                <X className="h-4 w-4" />
              </button>
            </div>
            <form onSubmit={handleCancelReturnSubmit} className="space-y-4 p-5 text-xs">
              <p className="text-slate-600">
                Cancelling restores the pending return quantities back to active {cancelTarget.request_ref} field allocations.
              </p>
              <div>
                <label className="block font-medium text-slate-700">Cancellation Reason *</label>
                <textarea
                  rows={3}
                  required
                  minLength={3}
                  value={cancelReason}
                  onChange={(e) => setCancelReason(e.target.value)}
                  placeholder="Provide reason for cancelling before Security entry..."
                  className="mt-1 w-full rounded-lg border border-slate-200 px-3 py-2 text-xs"
                />
              </div>
              <div className="flex justify-end gap-2">
                <button
                  type="button"
                  onClick={() => setCancelTarget(null)}
                  className="rounded-lg border border-slate-200 bg-white px-3.5 py-2 font-medium text-slate-700 hover:bg-slate-50"
                >
                  Keep Return
                </button>
                <button
                  type="submit"
                  disabled={submittingCancel || cancelReason.trim().length < 3}
                  className="rounded-lg bg-red-600 px-3.5 py-2 font-medium text-white hover:bg-red-700 disabled:opacity-60"
                >
                  {submittingCancel ? 'Cancelling...' : 'Confirm Cancellation'}
                </button>
              </div>
            </form>
          </div>
        </div>
      )}

      {/* Resolve Warehouse Discrepancy Modal */}
      {resolveTarget && (
        <div
          className="fixed inset-0 z-50 flex items-center justify-center bg-[#060B18]/75 p-4 backdrop-blur-xs"
          role="dialog"
          aria-modal="true"
          aria-label="Resolve Return Discrepancy"
        >
          <div className="w-full max-w-lg overflow-hidden rounded-xl border border-slate-200 bg-white shadow-2xl">
            <div className="flex items-center justify-between border-b border-slate-200 bg-[#080E1F] px-5 py-3.5 text-white">
              <div>
                <h2 className="font-display text-sm font-semibold">
                  Resolve Discrepancy · {resolveTarget.discrepancy_ref}
                </h2>
                <p className="text-[11px] text-slate-300">
                  {resolveTarget.asset_id} · Held Qty: {resolveTarget.discrepancy_quantity} ({resolveTarget.source_state})
                </p>
              </div>
              <button
                type="button"
                onClick={() => setResolveTarget(null)}
                className="rounded p-1 text-slate-300 hover:bg-white/10 hover:text-white"
              >
                <X className="h-4 w-4" />
              </button>
            </div>
            <form onSubmit={handleResolveDiscrepancySubmit} className="space-y-4 p-5 text-xs">
              <div>
                <label className="block font-medium text-slate-700">Resolution Disposition *</label>
                <select
                  value={resolveDisposition}
                  onChange={(e) => {
                    const next = e.target.value as ReturnDiscrepancyDisposition;
                    setResolveDisposition(next);
                    if (next === 'Recovered to Available' && resolveCondition === 'Damaged') {
                      setResolveCondition('Good');
                    }
                  }}
                  className="mt-1 w-full rounded-lg border border-slate-200 bg-white px-3 py-2 text-xs"
                >
                  {RETURN_DISCREPANCY_DISPOSITIONS.map((disp) => (
                    <option key={disp} value={disp}>
                      {disp}
                    </option>
                  ))}
                </select>
              </div>

              <p className="rounded-lg border border-amber-200 bg-amber-50 px-3 py-2 text-[11px] text-amber-900">
                Permanent equipment write-off is disabled pending an authorized T-Connect policy. Unrecovered hardware must remain Open in discrepancy reconciliation until physically recovered.
              </p>

              <div className="grid grid-cols-1 gap-3 sm:grid-cols-2">
                <div>
                  <label className="block font-medium text-slate-700">Actual Condition *</label>
                  <select
                    value={resolveCondition}
                    onChange={(e) => setResolveCondition(e.target.value as EquipmentCondition)}
                    className="mt-1 w-full rounded-lg border border-slate-200 bg-white px-3 py-2 text-xs"
                  >
                    {EQUIPMENT_CONDITIONS.map((cond) => (
                      <option key={cond} value={cond}>
                        {cond}
                      </option>
                    ))}
                  </select>
                </div>
                <div>
                  <label className="block font-medium text-slate-700">Storage Location *</label>
                  <input
                    type="text"
                    required
                    minLength={2}
                    value={resolveLocation}
                    onChange={(e) => setResolveLocation(e.target.value)}
                    className="mt-1 w-full rounded-lg border border-slate-200 px-3 py-2 text-xs"
                  />
                </div>
              </div>

              <div>
                <label className="block font-medium text-slate-700">Resolution Notes *</label>
                <textarea
                  rows={3}
                  required
                  minLength={3}
                  value={resolveNotes}
                  onChange={(e) => setResolveNotes(e.target.value)}
                  placeholder="Document physical recovery outcome and assigned warehouse storage bay..."
                  className="mt-1 w-full rounded-lg border border-slate-200 px-3 py-2 text-xs"
                />
              </div>

              <div className="flex justify-end gap-2">
                <button
                  type="button"
                  onClick={() => setResolveTarget(null)}
                  className="rounded-lg border border-slate-200 bg-white px-3.5 py-2 font-medium text-slate-700 hover:bg-slate-50"
                >
                  Cancel
                </button>
                <button
                  type="submit"
                  disabled={submittingResolve || resolveNotes.trim().length < 3}
                  className="rounded-lg bg-[#0F172A] px-3.5 py-2 font-medium text-white hover:bg-[#1E293B] disabled:opacity-60"
                >
                  {submittingResolve ? 'Resolving...' : 'Finalize Discrepancy'}
                </button>
              </div>
            </form>
          </div>
        </div>
      )}
    </motion.div>
  );
};
