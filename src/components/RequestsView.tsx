import React, { useCallback, useEffect, useMemo, useState } from 'react';
import { motion } from 'motion/react';
import {
  AlertTriangle,
  Ban,
  Check,
  CheckCircle2,
  ClipboardCopy,
  ClipboardList,
  Database,
  Edit3,
  Eye,
  FileCheck2,
  PackageCheck,
  Plus,
  Printer,
  RefreshCw,
  RotateCcw,
  Search,
  ShieldCheck,
  Trash2,
  Truck,
  X,
  XCircle,
} from 'lucide-react';
import { tcemsApi } from '../lib/api';
import { maseruToday, returnDateError } from '../lib/requestValidation';
import { formatDateTime } from '../lib/roles';
import { DigitalGatePassModal } from './DigitalGatePassModal';
import { RequestTimeline, getRequestStatusStyle } from './RequestTimeline';
import { SecurityExitModal } from './SecurityExitModal';
import { StockVerificationModal } from './StockVerificationModal';
import {
  EQUIPMENT_REQUEST_STATUSES,
  REQUEST_COMMERCIAL_STATUSES,
  REQUEST_PURPOSES,
  RETURN_DATE_MANDATORY_PURPOSES,
  type DigitalGatePass,
  type Employee,
  type EquipmentRequest,
  type EquipmentRequestStatus,
  type RequestCommercialStatus,
  type RequestPurpose,
  type RequestWorkflowSummary,
  type RequestableAvailabilityItem,
} from '../types/tcems';

interface RequestsViewProps {
  token: string;
  currentUser: Employee;
  onWorkflowUpdated?: () => Promise<void> | void;
}

interface DraftLineInput {
  equipment_type_id: string;
  requested_quantity: number;
}

type RequestScope = 'mine' | 'queue' | 'all';

const ACTION_ROLES = new Set([
  'Stock Controller',
  'Finance Manager',
  'Managing Director',
  'Security Officer',
]);

export const RequestsView: React.FC<RequestsViewProps> = ({
  token,
  currentUser,
  onWorkflowUpdated,
}) => {
  const hasActionQueue = ACTION_ROLES.has(currentUser.role);
  const canSeeAllScope =
    currentUser.role === 'Administrator' ||
    currentUser.role === 'Managing Director' ||
    currentUser.role === 'Finance Manager' ||
    currentUser.role === 'Stock Controller' ||
    currentUser.role === 'Security Officer';

  const [scope, setScope] = useState<RequestScope>(
    hasActionQueue ? 'queue' : currentUser.role === 'Administrator' ? 'all' : 'mine'
  );
  const [statusFilter, setStatusFilter] = useState<'ALL' | EquipmentRequestStatus>('ALL');
  const [search, setSearch] = useState('');

  const [loading, setLoading] = useState(true);
  const [migrationRequired, setMigrationRequired] = useState(false);
  const [summary, setSummary] = useState<RequestWorkflowSummary | null>(null);
  const [requests, setRequests] = useState<EquipmentRequest[]>([]);

  const [errorMsg, setErrorMsg] = useState<string | null>(null);
  const [successMsg, setSuccessMsg] = useState<string | null>(null);
  const [copiedMigration, setCopiedMigration] = useState(false);

  // Create / Edit Draft Modal state
  const [formOpen, setFormOpen] = useState(false);
  const [editingRequestId, setEditingRequestId] = useState<string | null>(null);
  const [availabilityLoading, setAvailabilityLoading] = useState(false);
  const [availabilityItems, setAvailabilityItems] = useState<RequestableAvailabilityItem[]>([]);
  const [clientOrRecipient, setClientOrRecipient] = useState('');
  const [deliverySite, setDeliverySite] = useState('');
  const [accountOrContractRef, setAccountOrContractRef] = useState('');
  const [commercialStatus, setCommercialStatus] = useState<RequestCommercialStatus>('Contract');
  const [purpose, setPurpose] = useState<RequestPurpose>('New installation');
  const [expectedReturnDate, setExpectedReturnDate] = useState('');
  const [additionalNotes, setAdditionalNotes] = useState('');
  const [formLines, setFormLines] = useState<DraftLineInput[]>([
    { equipment_type_id: '', requested_quantity: 1 },
  ]);
  const [formError, setFormError] = useState<string | null>(null);
  const [formSubmitting, setFormSubmitting] = useState(false);

  // Detail Modal & Action state
  const [detailLoading, setDetailLoading] = useState(false);
  const [selectedRequest, setSelectedRequest] = useState<EquipmentRequest | null>(null);
  const [actionNotes, setActionNotes] = useState('');
  const [rejectOpen, setRejectOpen] = useState(false);
  const [rejectReason, setRejectReason] = useState('');
  const [reopenOpen, setReopenOpen] = useState(false);
  const [reopenReason, setReopenReason] = useState('');
  const [cancelOpen, setCancelOpen] = useState(false);
  const [cancelReason, setCancelReason] = useState('');
  const [actionBusy, setActionBusy] = useState(false);

  // Sub-modals
  const [stockVerifyTarget, setStockVerifyTarget] = useState<EquipmentRequest | null>(null);
  const [gatePassPreview, setGatePassPreview] = useState<DigitalGatePass | null>(null);
  const [securityExitTarget, setSecurityExitTarget] = useState<DigitalGatePass | null>(null);

  const loadData = useCallback(async () => {
    setLoading(true);
    setErrorMsg(null);
    try {
      const [sumRes, listRes] = await Promise.all([
        tcemsApi.getRequestsSummary(token),
        tcemsApi.getEquipmentRequests(token, {
          scope,
          status: statusFilter,
          search: search.trim() || undefined,
        }),
      ]);
      setMigrationRequired(Boolean(sumRes.migrationRequired || listRes.migrationRequired));
      setSummary(sumRes);
      setRequests(listRes.requests || []);
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : 'Unable to load equipment requests.');
    } finally {
      setLoading(false);
    }
  }, [token, scope, statusFilter, search]);

  useEffect(() => {
    loadData();
  }, [loadData]);

  const refreshAll = async () => {
    await loadData();
    if (onWorkflowUpdated) {
      await onWorkflowUpdated();
    }
  };

  const openDetailModal = async (requestId: string) => {
    setDetailLoading(true);
    setErrorMsg(null);
    setActionNotes('');
    setRejectOpen(false);
    setRejectReason('');
    setReopenOpen(false);
    setReopenReason('');
    setCancelOpen(false);
    setCancelReason('');
    try {
      const res = await tcemsApi.getEquipmentRequestDetail(token, requestId);
      setSelectedRequest(res.request);
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : 'Unable to load request details.');
    } finally {
      setDetailLoading(false);
    }
  };

  const loadAvailabilityForForm = async () => {
    setAvailabilityLoading(true);
    try {
      const res = await tcemsApi.getRequestableAvailability(token);
      setAvailabilityItems(res.availability || []);
    } catch (err) {
      setFormError(err instanceof Error ? err.message : 'Unable to load available equipment types.');
    } finally {
      setAvailabilityLoading(false);
    }
  };

  const openCreateModal = async () => {
    setEditingRequestId(null);
    setClientOrRecipient('');
    setDeliverySite('');
    setAccountOrContractRef('');
    setCommercialStatus('Contract');
    setPurpose('New installation');
    setExpectedReturnDate('');
    setAdditionalNotes('');
    setFormLines([{ equipment_type_id: '', requested_quantity: 1 }]);
    setFormError(null);
    setFormOpen(true);
    await loadAvailabilityForForm();
  };

  const openEditDraftModal = async (req: EquipmentRequest) => {
    setEditingRequestId(req.id);
    setClientOrRecipient(req.client_or_recipient);
    setDeliverySite(req.delivery_site);
    setAccountOrContractRef(req.account_or_contract_ref || '');
    setCommercialStatus(req.commercial_status);
    setPurpose(req.purpose);
    setExpectedReturnDate(req.expected_return_date || '');
    setAdditionalNotes(req.additional_notes || '');
    setFormLines(
      (req.lines && req.lines.length > 0
        ? req.lines.map((l) => ({
            equipment_type_id: l.equipment_type_id,
            requested_quantity: l.requested_quantity,
          }))
        : [{ equipment_type_id: '', requested_quantity: 1 }])
    );
    setFormError(null);
    setSelectedRequest(null);
    setFormOpen(true);
    await loadAvailabilityForForm();
  };

  const returnDateMandatory = RETURN_DATE_MANDATORY_PURPOSES.includes(purpose);

  const availabilityByType = useMemo(() => {
    return new Map(availabilityItems.map((item) => [item.equipment_type_id, item]));
  }, [availabilityItems]);

  const handleSaveRequest = async (submit: boolean) => {
    setFormError(null);

    if (clientOrRecipient.trim().length < 2) {
      setFormError('Client or recipient name is required.');
      return;
    }
    if (deliverySite.trim().length < 2) {
      setFormError('Delivery site is required.');
      return;
    }
    if (returnDateMandatory && !expectedReturnDate.trim()) {
      setFormError(`Expected return date is mandatory for ${purpose} requests.`);
      return;
    }

    const dateError = returnDateError(expectedReturnDate.trim());
    if (dateError) {
      setFormError(dateError);
      return;
    }

    const cleanedLines = formLines.filter((l) => l.equipment_type_id.trim() !== '');
    if (cleanedLines.length === 0) {
      setFormError('Select at least one equipment type and quantity.');
      return;
    }

    const seen = new Set<string>();
    for (const line of cleanedLines) {
      if (seen.has(line.equipment_type_id)) {
        setFormError('Each equipment type can only appear once per request. Combine quantities on one line.');
        return;
      }
      seen.add(line.equipment_type_id);
      if (!Number.isInteger(line.requested_quantity) || line.requested_quantity < 1) {
        setFormError('Requested quantity must be a whole number of at least 1.');
        return;
      }
    }

    setFormSubmitting(true);
    try {
      const payload = {
        client_or_recipient: clientOrRecipient.trim(),
        delivery_site: deliverySite.trim(),
        account_or_contract_ref: accountOrContractRef.trim(),
        commercial_status: commercialStatus,
        purpose,
        expected_return_date: expectedReturnDate.trim() || null,
        additional_notes: additionalNotes.trim(),
        lines: cleanedLines,
        submit,
      };

      const res = editingRequestId
        ? await tcemsApi.updateEquipmentRequestDraft(token, editingRequestId, payload)
        : await tcemsApi.createEquipmentRequest(token, payload);

      setFormOpen(false);
      setSuccessMsg(
        submit
          ? `Equipment request ${res.request.request_ref} submitted for Stock Controller verification.`
          : `Draft request ${res.request.request_ref} saved.`
      );
      await refreshAll();
      setSelectedRequest(res.request);
    } catch (err) {
      setFormError(err instanceof Error ? err.message : 'Unable to save equipment request.');
    } finally {
      setFormSubmitting(false);
    }
  };

  const handleCopyMigration004 = async () => {
    try {
      await navigator.clipboard.writeText('supabase/migrations/004_equipment_requests_and_gate_pass.sql');
      setCopiedMigration(true);
      setTimeout(() => setCopiedMigration(false), 2000);
    } catch {
      setErrorMsg('Unable to copy the migration file path. View supabase/migrations/004_equipment_requests_and_gate_pass.sql.');
    }
  };

  const handleFinanceApprove = async () => {
    if (!selectedRequest) return;
    setActionBusy(true);
    setErrorMsg(null);
    try {
      const res = await tcemsApi.financeApproveRequest(token, selectedRequest.id, actionNotes.trim());
      setSelectedRequest(res.request);
      setActionNotes('');
      setSuccessMsg(`Finance approval recorded for ${res.request.request_ref}. Forwarded to Managing Director.`);
      await refreshAll();
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : 'Unable to approve request.');
    } finally {
      setActionBusy(false);
    }
  };

  const handleMdApprove = async () => {
    if (!selectedRequest) return;
    setActionBusy(true);
    setErrorMsg(null);
    try {
      const res = await tcemsApi.mdApproveRequest(token, selectedRequest.id, actionNotes.trim());
      setSelectedRequest(res.request);
      setActionNotes('');
      setSuccessMsg(
        `MD approved ${res.request.request_ref}. Digital Gate Pass ${res.gate_pass.gate_pass_number} generated.`
      );
      if (res.gate_pass) {
        setGatePassPreview(res.gate_pass);
      }
      await refreshAll();
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : 'Unable to complete MD approval.');
    } finally {
      setActionBusy(false);
    }
  };

  const handleReject = async () => {
    if (!selectedRequest) return;
    if (rejectReason.trim().length < 3) {
      setErrorMsg('Provide a rejection reason (minimum 3 characters).');
      return;
    }
    setActionBusy(true);
    setErrorMsg(null);
    try {
      const res = await tcemsApi.rejectRequest(token, selectedRequest.id, rejectReason.trim());
      setSelectedRequest(res.request);
      setRejectOpen(false);
      setRejectReason('');
      setSuccessMsg(`Request ${res.request.request_ref} rejected and any stock reservations released.`);
      await refreshAll();
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : 'Unable to reject request.');
    } finally {
      setActionBusy(false);
    }
  };

  const handleReopenToDraft = async () => {
    if (!selectedRequest) return;
    setActionBusy(true);
    setErrorMsg(null);
    try {
      const res = await tcemsApi.reopenEquipmentRequest(
        token,
        selectedRequest.id,
        reopenReason.trim() || 'Requester initiated modification; clearing prior approvals and releasing stock'
      );
      setSelectedRequest(res.request);
      setReopenOpen(false);
      setReopenReason('');
      setSuccessMsg(
        `Request ${res.request.request_ref} reopened to Draft. Approvals were cleared and reserved stock released.`
      );
      await refreshAll();
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : 'Unable to reopen request.');
    } finally {
      setActionBusy(false);
    }
  };

  const handleCancelRequest = async () => {
    if (!selectedRequest) return;
    setActionBusy(true);
    setErrorMsg(null);
    try {
      const res = await tcemsApi.cancelRequest(
        token,
        selectedRequest.id,
        cancelReason.trim() || 'Cancelled by requester'
      );
      setSelectedRequest(res.request);
      setCancelOpen(false);
      setCancelReason('');
      setSuccessMsg(`Request ${res.request.request_ref} cancelled and any stock reservations released.`);
      await refreshAll();
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : 'Unable to cancel request.');
    } finally {
      setActionBusy(false);
    }
  };

  if (migrationRequired) {
    return (
      <div className="rounded-xl border border-amber-200 bg-white p-8">
        <div className="flex items-start gap-4">
          <div className="flex h-10 w-10 shrink-0 items-center justify-center rounded-lg bg-amber-50 text-amber-700">
            <Database className="h-5 w-5" />
          </div>
          <div className="space-y-3">
            <p className="text-xs font-semibold tracking-wider text-amber-700 uppercase">
              Database Migration Required
            </p>
            <h1 className="font-display text-xl font-semibold text-slate-900">
              Apply Migration 004_equipment_requests_and_gate_pass.sql in Supabase
            </h1>
            <p className="max-w-2xl text-sm text-slate-600">
              Run <span className="font-mono text-xs text-slate-900">supabase/migrations/004_equipment_requests_and_gate_pass.sql</span> in your Supabase SQL Editor to enable Equipment Requests, Sequential Approvals, Digital Gate Passes, Security Exit Verification, and Workflow Notifications.
            </p>
            <div className="flex flex-wrap gap-3 pt-1">
              <button
                type="button"
                onClick={handleCopyMigration004}
                className="inline-flex items-center gap-2 rounded-lg bg-[#0F172A] px-4 py-2 text-xs font-medium text-white hover:bg-[#1E293B]"
              >
                {copiedMigration ? <Check className="h-3.5 w-3.5 text-emerald-400" /> : <ClipboardCopy className="h-3.5 w-3.5" />}
                {copiedMigration ? 'Copied file path' : 'Copy migration file path'}
              </button>
              <button
                type="button"
                onClick={loadData}
                className="inline-flex items-center gap-2 rounded-lg border border-slate-200 bg-white px-4 py-2 text-xs font-medium text-slate-700 hover:bg-slate-50"
              >
                <RefreshCw className="h-3.5 w-3.5" />
                Verify & Reload
              </button>
            </div>
          </div>
        </div>
      </div>
    );
  }

  const departmentActive = currentUser.department?.is_active !== false;
  const canCreateRequest = currentUser.status === 'active' && departmentActive;

  // Determine actions allowed on currently inspected request
  const isOwner = selectedRequest ? selectedRequest.requester_id === currentUser.id : false;
  const isNotOwnRequest = selectedRequest ? selectedRequest.requester_id !== currentUser.id : false;
  const isAdmin = currentUser.role === 'Administrator';
  const canEditDraft = selectedRequest?.status === 'Draft' && isOwner;
  const canReopen =
    selectedRequest &&
    !['Draft', 'Released', 'Rejected', 'Cancelled'].includes(selectedRequest.status) &&
    (isOwner || isAdmin);
  const canCancel =
    selectedRequest &&
    !['Released', 'Rejected', 'Cancelled'].includes(selectedRequest.status) &&
    (isOwner || isAdmin);
  const canStockVerify =
    selectedRequest?.status === 'Pending Stock Verification' &&
    currentUser.role === 'Stock Controller' &&
    isNotOwnRequest;
  const canFinanceApprove =
    selectedRequest?.status === 'Pending Finance Approval' &&
    currentUser.role === 'Finance Manager' &&
    isNotOwnRequest;
  const canMdApprove =
    selectedRequest?.status === 'Pending MD Approval' &&
    currentUser.role === 'Managing Director' &&
    isNotOwnRequest;
  const canSecurityExit =
    selectedRequest?.status === 'Awaiting Security Verification' &&
    currentUser.role === 'Security Officer' &&
    isNotOwnRequest &&
    selectedRequest.gate_pass?.status === 'Active';
  const canRejectAtCurrentStage =
    Boolean(canStockVerify || canFinanceApprove || canMdApprove || canSecurityExit);

  return (
    <motion.div
      initial={{ opacity: 0, y: 6 }}
      animate={{ opacity: 1, y: 0 }}
      transition={{ duration: 0.25, ease: [0.16, 1, 0.3, 1] }}
      className="space-y-6"
    >
      {/* Header */}
      <div className="tcems-page-heading flex flex-col gap-4 lg:flex-row lg:items-center lg:justify-between">
        <div>
          <h1 className="font-display text-2xl font-semibold tracking-tight text-slate-900">
            Equipment Requests & Approvals
          </h1>
          <p className="mt-1 text-sm text-slate-600">
            Request equipment, follow approvals and view digital gate passes.
          </p>
        </div>

        <div className="flex flex-wrap items-center gap-2.5">
          <button
            type="button"
            onClick={loadData}
            className="inline-flex items-center gap-2 rounded-lg border border-slate-200 bg-white px-3.5 py-2 text-xs font-medium text-slate-700 hover:bg-slate-50"
          >
            <RefreshCw className={`h-3.5 w-3.5 ${loading ? 'animate-spin' : ''}`} />
            Refresh
          </button>
          <button
            type="button"
            onClick={openCreateModal}
            disabled={!canCreateRequest}
            title={
              !departmentActive
                ? 'Inactive departments cannot submit new equipment requests.'
                : 'Create a new equipment request'
            }
            className="inline-flex items-center gap-2 rounded-lg bg-[#2563EB] px-4 py-2 text-xs font-medium text-white transition-colors hover:bg-[#1D4ED8] disabled:cursor-not-allowed disabled:opacity-50 whitespace-nowrap"
          >
            <Plus className="h-4 w-4" />
            New Equipment Request
          </button>
        </div>
      </div>

      {!departmentActive && (
        <div className="flex items-start gap-2 rounded-lg border border-amber-200 bg-amber-50 p-3.5 text-xs text-amber-900">
          <AlertTriangle className="mt-0.5 h-4 w-4 shrink-0 text-amber-600" />
          <span>
            Your assigned department ({currentUser.department?.name}) is currently marked Inactive, so new equipment request creation is paused. Existing historical records remain accessible.
          </span>
        </div>
      )}

      {errorMsg && (
        <div className="flex items-start justify-between gap-3 rounded-lg border border-red-200 bg-red-50 p-3.5 text-xs text-red-800">
          <div className="flex items-start gap-2">
            <AlertTriangle className="mt-0.5 h-4 w-4 shrink-0 text-red-600" />
            <span>{errorMsg}</span>
          </div>
          <button type="button" onClick={() => setErrorMsg(null)} className="text-red-700 hover:text-red-900">
            <X className="h-3.5 w-3.5" />
          </button>
        </div>
      )}

      {successMsg && (
        <div className="flex items-start justify-between gap-3 rounded-lg border border-emerald-200 bg-emerald-50 p-3.5 text-xs text-emerald-800">
          <div className="flex items-start gap-2">
            <CheckCircle2 className="mt-0.5 h-4 w-4 shrink-0 text-emerald-600" />
            <span>{successMsg}</span>
          </div>
          <button type="button" onClick={() => setSuccessMsg(null)} className="text-emerald-700 hover:text-emerald-900">
            <X className="h-3.5 w-3.5" />
          </button>
        </div>
      )}

      {/* KPI Strip */}
      <section aria-label="Request Workflow Summary" className="grid grid-cols-1 gap-4 sm:grid-cols-2 lg:grid-cols-4">
        <div className="rounded-xl border border-slate-200 bg-white p-5">
          <p className="text-xs font-medium text-slate-500">Visible Requests</p>
          <p className="font-display mt-2 text-2xl font-semibold text-slate-900 tabular-nums">
            {summary?.totalVisibleRequests ?? 0}
          </p>
          <p className="mt-1 text-xs text-slate-500 tabular-nums">
            {summary?.draftCount ?? 0} drafts · {summary?.rejectedCount ?? 0} rejected
          </p>
        </div>

        <div className="rounded-xl border border-slate-200 bg-white p-5">
          <p className="text-xs font-medium text-slate-500">
            {hasActionQueue ? 'Action Required (Your Role)' : 'Pending Verification & Approvals'}
          </p>
          <p className="font-display mt-2 text-2xl font-semibold text-blue-700 tabular-nums">
            {hasActionQueue
              ? summary?.myActionRequiredCount ?? 0
              : (summary?.pendingStockCount ?? 0) +
                (summary?.pendingFinanceCount ?? 0) +
                (summary?.pendingMdCount ?? 0)}
          </p>
          <p className="mt-1 text-xs text-slate-500 tabular-nums">
            Stock {summary?.pendingStockCount ?? 0} · Fin {summary?.pendingFinanceCount ?? 0} · MD{' '}
            {summary?.pendingMdCount ?? 0}
          </p>
        </div>

        <div className="rounded-xl border border-slate-200 bg-white p-5">
          <p className="text-xs font-medium text-slate-500">Awaiting Security Gate</p>
          <p className="font-display mt-2 text-2xl font-semibold text-cyan-800 tabular-nums">
            {summary?.awaitingSecurityCount ?? 0}
          </p>
          <p className="mt-1 text-xs text-slate-500">Gate Pass active for physical exit</p>
        </div>

        <div className="rounded-xl border border-slate-200 bg-white p-5">
          <p className="text-xs font-medium text-slate-500">Released Equipment</p>
          <p className="font-display mt-2 text-2xl font-semibold text-emerald-700 tabular-nums">
            {summary?.releasedCount ?? 0}
          </p>
          <p className="mt-1 text-xs text-slate-500">Verified & exited warehouse gate</p>
        </div>
      </section>

      {/* Filters & Scope Switcher */}
      <div className="flex flex-col gap-3 rounded-xl border border-slate-200 bg-white p-4 lg:flex-row lg:items-center lg:justify-between">
        <div className="flex flex-wrap items-center gap-1 rounded-lg bg-slate-100 p-1">
          {hasActionQueue && (
            <button
              type="button"
              onClick={() => setScope('queue')}
              className={`rounded-md px-3 py-1.5 text-xs font-medium transition-colors whitespace-nowrap ${
                scope === 'queue' ? 'bg-white text-slate-900 shadow-xs' : 'text-slate-600 hover:text-slate-900'
              }`}
            >
              Action Queue ({summary?.myActionRequiredCount ?? 0})
            </button>
          )}
          <button
            type="button"
            onClick={() => setScope('mine')}
            className={`rounded-md px-3 py-1.5 text-xs font-medium transition-colors whitespace-nowrap ${
              scope === 'mine' ? 'bg-white text-slate-900 shadow-xs' : 'text-slate-600 hover:text-slate-900'
            }`}
          >
            My Requests
          </button>
          {canSeeAllScope && (
            <button
              type="button"
              onClick={() => setScope('all')}
              className={`rounded-md px-3 py-1.5 text-xs font-medium transition-colors whitespace-nowrap ${
                scope === 'all' ? 'bg-white text-slate-900 shadow-xs' : 'text-slate-600 hover:text-slate-900'
              }`}
            >
              All Authorized Requests
            </button>
          )}
        </div>

        <div className="flex flex-col gap-2.5 sm:flex-row sm:items-center">
          <select
            value={statusFilter}
            onChange={(e) => setStatusFilter(e.target.value as 'ALL' | EquipmentRequestStatus)}
            aria-label="Filter by request status"
            className="h-9 rounded-lg border border-slate-200 bg-white px-3 text-xs text-slate-700 focus:border-blue-500 focus:outline-none"
          >
            <option value="ALL">All Statuses</option>
            {EQUIPMENT_REQUEST_STATUSES.map((st) => (
              <option key={st} value={st}>
                {st}
              </option>
            ))}
          </select>

          <div className="relative w-full sm:w-64">
            <Search className="pointer-events-none absolute top-1/2 left-3 h-3.5 w-3.5 -translate-y-1/2 text-slate-400" />
            <input
              type="text"
              value={search}
              onChange={(e) => setSearch(e.target.value)}
              placeholder="Search Req #, client, site, staff..."
              className="h-9 w-full rounded-lg border border-slate-200 pr-3 pl-8 text-xs text-slate-900 focus:border-blue-500 focus:outline-none"
            />
          </div>
        </div>
      </div>

      {/* Requests Table */}
      <div className="overflow-hidden rounded-xl border border-slate-200 bg-white">
        <div className="overflow-x-auto">
          <table className="w-full text-left text-xs">
            <thead>
              <tr className="border-b border-slate-200 bg-slate-50/70 text-slate-500">
                <th className="px-4 py-3 font-medium">Reference</th>
                <th className="px-4 py-3 font-medium">Requester & Dept</th>
                <th className="px-4 py-3 font-medium">Client & Delivery Site</th>
                <th className="px-4 py-3 font-medium">Purpose & Return</th>
                <th className="px-4 py-3 font-medium">Items</th>
                <th className="px-4 py-3 font-medium">Workflow Stage</th>
                <th className="px-4 py-3 text-right font-medium">Actions</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-slate-100">
              {loading ? (
                Array.from({ length: 4 }).map((_, i) => (
                  <tr key={i}>
                    <td colSpan={7} className="px-4 py-4">
                      <div className="h-5 w-full animate-pulse rounded bg-slate-100" />
                    </td>
                  </tr>
                ))
              ) : requests.length === 0 ? (
                <tr>
                  <td colSpan={7} className="px-4 py-12 text-center text-slate-500">
                    {scope === 'queue'
                      ? `No requests are currently waiting in your ${currentUser.role} action queue.`
                      : 'No equipment requests match the selected filter.'}
                  </td>
                </tr>
              ) : (
                requests.map((req) => {
                  const style = getRequestStatusStyle(req.status);
                  const totalUnits = (req.lines || []).reduce((sum, l) => sum + l.requested_quantity, 0);
                  const isOwn = req.requester_id === currentUser.id;
                  const rowNeedsMyStock =
                    req.status === 'Pending Stock Verification' &&
                    currentUser.role === 'Stock Controller' &&
                    !isOwn;

                  return (
                    <tr key={req.id} className="hover:bg-slate-50/70">
                      <td className="px-4 py-3">
                        <p className="font-mono font-semibold text-slate-900 tabular-nums">
                          {req.request_ref}
                        </p>
                        <p className="mt-0.5 font-mono text-[10px] text-slate-500 tabular-nums">
                          {formatDateTime(req.submitted_at || req.created_at)}
                        </p>
                      </td>
                      <td className="px-4 py-3">
                        <p className="font-medium text-slate-900">{req.requester_name}</p>
                        <p className="text-[11px] text-slate-500">
                          <span className="font-mono">{req.requester_employee_code}</span> ·{' '}
                          {req.department_code}
                        </p>
                      </td>
                      <td className="px-4 py-3">
                        <p className="font-medium text-slate-900">{req.client_or_recipient}</p>
                        <p className="text-[11px] text-slate-500">{req.delivery_site}</p>
                      </td>
                      <td className="px-4 py-3">
                        <p className="font-medium text-slate-800">
                          {req.purpose} · {req.commercial_status}
                        </p>
                        <p className="font-mono text-[11px] text-slate-500 tabular-nums">
                          {req.expected_return_date ? `Return: ${req.expected_return_date}` : 'No return date'}
                        </p>
                      </td>
                      <td className="px-4 py-3 font-mono text-slate-700 tabular-nums">
                        {(req.lines || []).length} type(s) · {totalUnits} unit(s)
                      </td>
                      <td className="px-4 py-3">
                        <span className={`inline-flex items-center gap-1.5 font-semibold ${style.textClass}`}>
                          <span className={`h-1.5 w-1.5 rounded-full ${style.dotClass}`} />
                          {style.label}
                        </span>
                        {req.gate_pass && (
                          <p className="mt-0.5 font-mono text-[10px] text-slate-500">
                            {req.gate_pass.gate_pass_number} ({req.gate_pass.status})
                          </p>
                        )}
                      </td>
                      <td className="px-4 py-3 text-right">
                        <div className="flex items-center justify-end gap-2">
                          {rowNeedsMyStock && (
                            <button
                              type="button"
                              onClick={() => setStockVerifyTarget(req)}
                              className="inline-flex items-center gap-1 rounded-md bg-[#2563EB] px-2.5 py-1.5 text-xs font-medium text-white hover:bg-[#1D4ED8] whitespace-nowrap"
                            >
                              <PackageCheck className="h-3.5 w-3.5" />
                              Allocate
                            </button>
                          )}
                          <button
                            type="button"
                            onClick={() => openDetailModal(req.id)}
                            className="inline-flex items-center gap-1 rounded-md border border-slate-200 bg-white px-2.5 py-1.5 text-xs font-medium text-slate-700 hover:bg-slate-50 whitespace-nowrap"
                          >
                            <Eye className="h-3.5 w-3.5" />
                            Inspect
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

      {/* Create / Edit Draft Request Modal */}
      {formOpen && (
        <div
          className="fixed inset-0 z-50 flex items-center justify-center bg-[#060B18]/75 p-4 backdrop-blur-xs"
          role="dialog"
          aria-modal="true"
          aria-labelledby="request-form-title"
        >
          <div className="flex max-h-[92vh] w-full max-w-3xl flex-col overflow-hidden rounded-xl border border-slate-200 bg-white shadow-2xl">
            <div className="flex items-center justify-between border-b border-slate-200 bg-[#080E1F] px-6 py-4 text-white">
              <div className="flex items-center gap-3">
                <ClipboardList className="h-5 w-5 text-blue-400" />
                <div>
                  <h2 id="request-form-title" className="font-display text-base font-semibold">
                    {editingRequestId ? 'Edit Draft Equipment Request' : 'New Equipment Request'}
                  </h2>
                  <p className="text-xs text-slate-300">
                    All active departments may request hardware across serialized and accessory categories
                  </p>
                </div>
              </div>
              <button
                type="button"
                onClick={() => setFormOpen(false)}
                className="rounded-lg p-1.5 text-slate-300 hover:bg-white/10 hover:text-white"
                aria-label="Close request modal"
              >
                <X className="h-5 w-5" />
              </button>
            </div>

            <div className="flex-1 space-y-5 overflow-y-auto p-6 text-sm">
              {formError && (
                <div className="flex items-start gap-2 rounded-lg border border-red-200 bg-red-50 p-3 text-xs text-red-800">
                  <AlertTriangle className="mt-0.5 h-4 w-4 shrink-0 text-red-600" />
                  <span>{formError}</span>
                </div>
              )}

              {/* Auto-Populated Employee & Department Identity Banner */}
              <div className="rounded-lg border border-slate-200 bg-slate-50 p-4 text-xs">
                <p className="font-semibold tracking-wide text-slate-500 uppercase">
                  Auto-Populated Requester Identity (Read-Only)
                </p>
                <div className="mt-2.5 grid grid-cols-1 gap-3 sm:grid-cols-3">
                  <div>
                    <span className="text-slate-500">Employee Name & ID</span>
                    <p className="font-semibold text-slate-900">
                      {currentUser.full_name} ·{' '}
                      <span className="font-mono">{currentUser.employee_code}</span>
                    </p>
                  </div>
                  <div>
                    <span className="text-slate-500">Department & Role</span>
                    <p className="font-semibold text-slate-900">
                      {currentUser.department?.name} ({currentUser.department?.code}) · {currentUser.role}
                    </p>
                  </div>
                  <div>
                    <span className="text-slate-500">Contact Details</span>
                    <p className="font-medium text-slate-800">
                      {currentUser.email}
                      {currentUser.phone ? ` · ${currentUser.phone}` : ''}
                    </p>
                  </div>
                </div>
              </div>

              {/* Client, Delivery Site & Commercial Metadata */}
              <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">
                <div>
                  <label className="mb-1 block text-xs font-medium text-slate-700">
                    Client or Recipient *
                  </label>
                  <input
                    type="text"
                    value={clientOrRecipient}
                    onChange={(e) => setClientOrRecipient(e.target.value)}
                    placeholder="e.g. Rift Valley Logistics Ltd"
                    className="h-10 w-full rounded-lg border border-slate-200 px-3 text-xs text-slate-900 focus:border-blue-500 focus:outline-none"
                  />
                </div>
                <div>
                  <label className="mb-1 block text-xs font-medium text-slate-700">
                    Delivery Site *
                  </label>
                  <input
                    type="text"
                    value={deliverySite}
                    onChange={(e) => setDeliverySite(e.target.value)}
                    placeholder="e.g. Nakuru Hub · Plot 18 Industrial Area"
                    className="h-10 w-full rounded-lg border border-slate-200 px-3 text-xs text-slate-900 focus:border-blue-500 focus:outline-none"
                  />
                </div>

                <div>
                  <label className="mb-1 block text-xs font-medium text-slate-700">
                    Account or Contract Reference
                  </label>
                  <input
                    type="text"
                    value={accountOrContractRef}
                    onChange={(e) => setAccountOrContractRef(e.target.value)}
                    placeholder="e.g. CTR-2026-0842 (optional for N/A)"
                    className="h-10 w-full rounded-lg border border-slate-200 px-3 font-mono text-xs text-slate-900 focus:border-blue-500 focus:outline-none"
                  />
                </div>

                <div>
                  <label className="mb-1 block text-xs font-medium text-slate-700">
                    Commercial Status *
                  </label>
                  <select
                    value={commercialStatus}
                    onChange={(e) => setCommercialStatus(e.target.value as RequestCommercialStatus)}
                    className="h-10 w-full rounded-lg border border-slate-200 bg-white px-3 text-xs text-slate-900 focus:border-blue-500 focus:outline-none"
                  >
                    {REQUEST_COMMERCIAL_STATUSES.map((st) => (
                      <option key={st} value={st}>
                        {st}
                      </option>
                    ))}
                  </select>
                </div>

                <div>
                  <label className="mb-1 block text-xs font-medium text-slate-700">
                    Purpose *
                  </label>
                  <select
                    value={purpose}
                    onChange={(e) => setPurpose(e.target.value as RequestPurpose)}
                    className="h-10 w-full rounded-lg border border-slate-200 bg-white px-3 text-xs text-slate-900 focus:border-blue-500 focus:outline-none"
                  >
                    {REQUEST_PURPOSES.map((p) => (
                      <option key={p} value={p}>
                        {p}
                      </option>
                    ))}
                  </select>
                </div>

                <div>
                  <label className="mb-1 block text-xs font-medium text-slate-700">
                    Expected Return Date{' '}
                    {returnDateMandatory ? (
                      <span className="font-semibold text-red-600">* Mandatory for {purpose}</span>
                    ) : (
                      <span className="text-slate-400">(Optional)</span>
                    )}
                  </label>
                  <input
                    type="date"
                    min={maseruToday()}
                    value={expectedReturnDate}
                    onChange={(e) => setExpectedReturnDate(e.target.value)}
                    className="h-10 w-full rounded-lg border border-slate-200 px-3 font-mono text-xs text-slate-900 focus:border-blue-500 focus:outline-none"
                  />
                  {returnDateError(expectedReturnDate) && (
                    <p role="alert" className="mt-1 text-xs font-medium text-red-700">{returnDateError(expectedReturnDate)}</p>
                  )}
                </div>
              </div>

              {/* Multi-line Equipment Picker */}
              <div className="space-y-3">
                <div className="flex items-center justify-between">
                  <div>
                    <h3 className="font-display text-xs font-semibold tracking-wide text-slate-700 uppercase">
                      Requested Equipment Line Items *
                    </h3>
                    <p className="text-[11px] text-slate-500">
                      Add one or more equipment types with required quantities. Live warehouse availability is shown for planning.
                    </p>
                  </div>
                  <button
                    type="button"
                    onClick={() =>
                      setFormLines((prev) => [...prev, { equipment_type_id: '', requested_quantity: 1 }])
                    }
                    className="inline-flex items-center gap-1 rounded-md border border-slate-200 bg-white px-2.5 py-1.5 text-xs font-medium text-slate-700 hover:bg-slate-50"
                  >
                    <Plus className="h-3.5 w-3.5" />
                    Add Equipment Type
                  </button>
                </div>

                {availabilityLoading ? (
                  <div className="h-20 animate-pulse rounded-lg bg-slate-100" />
                ) : (
                  <div className="space-y-2.5">
                    {formLines.map((line, idx) => {
                      const avail = line.equipment_type_id
                        ? availabilityByType.get(line.equipment_type_id)
                        : undefined;
                      return (
                        <div
                          key={idx}
                          className="flex flex-col gap-2 rounded-lg border border-slate-200 bg-slate-50/50 p-3 sm:flex-row sm:items-center"
                        >
                          <div className="flex-1">
                            <select
                              value={line.equipment_type_id}
                              onChange={(e) =>
                                setFormLines((prev) =>
                                  prev.map((item, i) =>
                                    i === idx ? { ...item, equipment_type_id: e.target.value } : item
                                  )
                                )
                              }
                              className="h-9 w-full rounded-md border border-slate-200 bg-white px-2.5 text-xs text-slate-900 focus:border-blue-500 focus:outline-none"
                            >
                              <option value="">Select equipment type...</option>
                              {availabilityItems.map((item) => (
                                <option key={item.equipment_type_id} value={item.equipment_type_id}>
                                  [{item.sku_code}] {item.equipment_name} — {item.manufacturer}{' '}
                                  {item.model} ({item.available_quantity} available ·{' '}
                                  {item.tracking_mode})
                                </option>
                              ))}
                            </select>
                            {avail && (
                              <p className="mt-1 text-[11px] text-slate-500">
                                Category: {avail.category_name} · Available now:{' '}
                                <span className="font-mono font-semibold text-slate-800 tabular-nums">
                                  {avail.available_quantity}
                                </span>
                                {avail.available_locations.length > 0
                                  ? ` · Locations: ${avail.available_locations.join(', ')}`
                                  : ''}
                              </p>
                            )}
                            {avail && line.requested_quantity > avail.available_quantity && (
                              <div role="status" className="mt-2 flex items-start gap-2 rounded-lg border border-amber-300 bg-amber-50 p-2 text-xs text-amber-900">
                                <AlertTriangle className="h-4 w-4 shrink-0" aria-hidden="true" />
                                <span><strong>Stock shortage:</strong> {line.requested_quantity} requested, {avail.available_quantity} available ({line.requested_quantity - avail.available_quantity} short). You may still submit; the Stock Controller must verify availability before allocation.</span>
                              </div>
                            )}
                          </div>

                          <div className="flex items-center gap-2 shrink-0">
                            <label className="text-xs text-slate-600">Qty:</label>
                            <input
                              type="number"
                              min={1}
                              value={line.requested_quantity}
                              onChange={(e) =>
                                setFormLines((prev) =>
                                  prev.map((item, i) =>
                                    i === idx
                                      ? {
                                          ...item,
                                          requested_quantity: Math.max(1, Math.floor(Number(e.target.value) || 1)),
                                        }
                                      : item
                                  )
                                )
                              }
                              className="h-9 w-20 rounded-md border border-slate-200 bg-white px-2.5 font-mono text-xs tabular-nums"
                            />
                            {formLines.length > 1 && (
                              <button
                                type="button"
                                onClick={() =>
                                  setFormLines((prev) => prev.filter((_, i) => i !== idx))
                                }
                                className="rounded-md p-2 text-slate-400 hover:bg-red-50 hover:text-red-600"
                                aria-label="Remove equipment line"
                              >
                                <Trash2 className="h-3.5 w-3.5" />
                              </button>
                            )}
                          </div>
                        </div>
                      );
                    })}
                  </div>
                )}
              </div>

              <div>
                <label className="mb-1 block text-xs font-medium text-slate-700">
                  Additional Notes
                </label>
                <textarea
                  rows={2}
                  value={additionalNotes}
                  onChange={(e) => setAdditionalNotes(e.target.value)}
                  placeholder="Deployment schedule, site contact details, or technical notes"
                  className="w-full rounded-lg border border-slate-200 p-2.5 text-xs text-slate-900 focus:border-blue-500 focus:outline-none"
                />
              </div>
            </div>

            <div className="flex flex-wrap items-center justify-end gap-2.5 border-t border-slate-200 bg-slate-50 px-6 py-4">
              <button
                type="button"
                onClick={() => setFormOpen(false)}
                className="rounded-lg border border-slate-200 bg-white px-4 py-2 text-xs font-medium text-slate-700 hover:bg-slate-50"
              >
                Cancel
              </button>
              <button
                type="button"
                disabled={formSubmitting}
                onClick={() => handleSaveRequest(false)}
                className="rounded-lg border border-slate-300 bg-white px-4 py-2 text-xs font-medium text-slate-800 hover:bg-slate-100 disabled:opacity-50"
              >
                Save as Draft
              </button>
              <button
                type="button"
                disabled={formSubmitting}
                onClick={() => handleSaveRequest(true)}
                className="inline-flex items-center gap-2 rounded-lg bg-[#2563EB] px-4 py-2 text-xs font-medium text-white hover:bg-[#1D4ED8] disabled:opacity-50"
              >
                <CheckCircle2 className="h-4 w-4" />
                {formSubmitting ? 'Submitting...' : 'Submit for Stock Verification'}
              </button>
            </div>
          </div>
        </div>
      )}

      {/* Request Detail, Timeline & Sequential Approval Modal */}
      {(selectedRequest || detailLoading) && (
        <div
          className="fixed inset-0 z-50 flex items-center justify-center bg-[#060B18]/75 p-4 backdrop-blur-xs"
          role="dialog"
          aria-modal="true"
          aria-labelledby="request-detail-title"
        >
          <div className="flex max-h-[92vh] w-full max-w-5xl flex-col overflow-hidden rounded-xl border border-slate-200 bg-white shadow-2xl">
            <div className="flex items-center justify-between border-b border-slate-200 bg-[#080E1F] px-6 py-4 text-white">
              <div className="flex items-center gap-3">
                <FileCheck2 className="h-5 w-5 text-blue-400" />
                <div>
                  <h2 id="request-detail-title" className="font-display text-base font-semibold">
                    {selectedRequest
                      ? `Equipment Request ${selectedRequest.request_ref}`
                      : 'Loading Request Details...'}
                  </h2>
                  {selectedRequest && (
                    <p className="text-xs text-slate-300">
                      {selectedRequest.requester_name} ({selectedRequest.department_name}) · Status:{' '}
                      {selectedRequest.status}
                    </p>
                  )}
                </div>
              </div>
              <button
                type="button"
                onClick={() => setSelectedRequest(null)}
                className="rounded-lg p-1.5 text-slate-300 hover:bg-white/10 hover:text-white"
                aria-label="Close request details"
              >
                <X className="h-5 w-5" />
              </button>
            </div>

            {detailLoading || !selectedRequest ? (
              <div className="space-y-4 p-6">
                <div className="h-24 animate-pulse rounded-lg bg-slate-100" />
                <div className="h-40 animate-pulse rounded-lg bg-slate-100" />
              </div>
            ) : (
              <div className="flex-1 space-y-6 overflow-y-auto p-6 text-xs">
                {/* Visual 5-Stage Sequential Timeline & Immutable Ledger */}
                <RequestTimeline request={selectedRequest} />

                {/* Request Metadata Summary */}
                <div className="grid grid-cols-1 gap-4 rounded-xl border border-slate-200 bg-slate-50/70 p-4 sm:grid-cols-3">
                  <div>
                    <p className="font-medium text-slate-500">Requester & Contact</p>
                    <p className="mt-1 font-semibold text-slate-900">{selectedRequest.requester_name}</p>
                    <p className="font-mono text-slate-600">
                      {selectedRequest.requester_employee_code} · {selectedRequest.requester_role}
                    </p>
                    <p className="mt-0.5 text-slate-600">
                      {selectedRequest.department_name} ({selectedRequest.department_code})
                    </p>
                    <p className="text-slate-500">
                      {selectedRequest.requester_email}
                      {selectedRequest.requester_phone ? ` · ${selectedRequest.requester_phone}` : ''}
                    </p>
                  </div>

                  <div>
                    <p className="font-medium text-slate-500">Client & Delivery Destination</p>
                    <p className="mt-1 font-semibold text-slate-900">
                      {selectedRequest.client_or_recipient}
                    </p>
                    <p className="text-slate-700">{selectedRequest.delivery_site}</p>
                    <p className="mt-1 font-mono text-slate-500">
                      Contract/Acct: {selectedRequest.account_or_contract_ref || 'N/A'}
                    </p>
                  </div>

                  <div>
                    <p className="font-medium text-slate-500">Commercial & Return Terms</p>
                    <p className="mt-1 font-semibold text-slate-900">
                      {selectedRequest.purpose} · {selectedRequest.commercial_status}
                    </p>
                    <p className="mt-0.5 font-mono text-slate-700">
                      Expected Return: {selectedRequest.expected_return_date || 'N/A'}
                    </p>
                    {selectedRequest.additional_notes && (
                      <p className="mt-1 text-slate-600">{selectedRequest.additional_notes}</p>
                    )}
                  </div>
                </div>

                {/* Requested Lines Table */}
                <div>
                  <h3 className="font-display text-sm font-semibold text-slate-900">
                    Requested Equipment Types
                  </h3>
                  <div className="mt-2 overflow-x-auto rounded-lg border border-slate-200">
                    <table className="w-full text-left text-xs">
                      <thead>
                        <tr className="border-b border-slate-200 bg-slate-50 text-slate-500">
                          <th className="px-3.5 py-2.5 font-medium">SKU</th>
                          <th className="px-3.5 py-2.5 font-medium">Equipment Type</th>
                          <th className="px-3.5 py-2.5 font-medium">Tracking Mode</th>
                          <th className="px-3.5 py-2.5 text-right font-medium">Requested Qty</th>
                          <th className="px-3.5 py-2.5 text-right font-medium">Allocated Qty</th>
                        </tr>
                      </thead>
                      <tbody className="divide-y divide-slate-100">
                        {(selectedRequest.lines || []).map((line) => (
                          <tr key={line.id}>
                            <td className="px-3.5 py-2.5 font-mono text-slate-700">{line.sku_code}</td>
                            <td className="px-3.5 py-2.5">
                              <span className="font-medium text-slate-900">{line.equipment_name}</span>
                              <span className="ml-2 text-slate-500">
                                ({line.manufacturer} {line.model})
                              </span>
                            </td>
                            <td className="px-3.5 py-2.5 capitalize text-slate-600">{line.tracking_mode}</td>
                            <td className="px-3.5 py-2.5 text-right font-mono font-semibold text-slate-900 tabular-nums">
                              {line.requested_quantity}
                            </td>
                            <td className="px-3.5 py-2.5 text-right font-mono font-semibold text-blue-700 tabular-nums">
                              {line.allocated_quantity}
                            </td>
                          </tr>
                        ))}
                      </tbody>
                    </table>
                  </div>
                </div>

                {/* Prior Revision History (preserved across reopened revisions) */}
                {selectedRequest.approval_revision > 1 &&
                  selectedRequest.historical_lines &&
                  selectedRequest.historical_lines.length > 0 && (
                    <div className="rounded-lg border border-slate-200 bg-slate-50/70 p-3.5">
                      <p className="font-semibold text-slate-800">
                        Prior Revision History (Preserved Audit Record)
                      </p>
                      <ul className="mt-1.5 space-y-1 text-slate-600">
                        {selectedRequest.historical_lines.map((hline) => (
                          <li key={hline.id} className="font-mono text-[11px]">
                            Rev #{hline.approval_revision ?? 1}: {hline.equipment_name} ({hline.sku_code}) — requested{' '}
                            {hline.requested_quantity}, allocated {hline.allocated_quantity}
                          </li>
                        ))}
                      </ul>
                    </div>
                  )}

                {/* Allocated Serials & Stock Records */}
                {selectedRequest.allocations && selectedRequest.allocations.length > 0 && (
                  <div>
                    <h3 className="font-display text-sm font-semibold text-slate-900">
                      Allocated Stock & Retrieved Serial Identifiers
                    </h3>
                    <div className="mt-2 overflow-x-auto rounded-lg border border-slate-200">
                      <table className="w-full text-left text-xs">
                        <thead>
                          <tr className="border-b border-slate-200 bg-slate-50 text-slate-500">
                            <th className="px-3.5 py-2.5 font-medium">Asset ID</th>
                            <th className="px-3.5 py-2.5 font-medium">Equipment</th>
                            <th className="px-3.5 py-2.5 font-medium">Kit / UT ID / Router Serials</th>
                            <th className="px-3.5 py-2.5 font-medium">Condition & Location</th>
                            <th className="px-3.5 py-2.5 font-medium">Custody</th>
                            <th className="px-3.5 py-2.5 text-right font-medium">Qty</th>
                          </tr>
                        </thead>
                        <tbody className="divide-y divide-slate-100">
                          {selectedRequest.allocations.map((alloc) => (
                            <tr key={alloc.id}>
                              <td className="px-3.5 py-2.5 font-mono font-semibold text-slate-900 tabular-nums">
                                {alloc.asset_id}
                              </td>
                              <td className="px-3.5 py-2.5 font-medium text-slate-800">
                                {alloc.equipment_name}
                                {selectedRequest.approval_revision > 1 && (
                                  <span className="ml-1.5 font-mono text-[10px] font-normal text-slate-500">
                                    (Revision #{alloc.approval_revision ?? 1})
                                  </span>
                                )}
                              </td>
                              <td className="px-3.5 py-2.5 font-mono text-[11px] text-slate-700">
                                {alloc.tracking_mode === 'serialized' ? (
                                  <div className="space-y-0.5">
                                    {alloc.kit_serial_number && <p>Kit: {alloc.kit_serial_number}</p>}
                                    {alloc.ut_id && <p>UT ID: {alloc.ut_id}</p>}
                                    {alloc.router_serial_number && <p>Router: {alloc.router_serial_number}</p>}
                                  </div>
                                ) : (
                                  <span className="font-sans text-slate-500">Quantity batch allocation</span>
                                )}
                              </td>
                              <td className="px-3.5 py-2.5 text-slate-700">
                                {alloc.verified_condition} · {alloc.warehouse_location}
                              </td>
                              <td className="px-3.5 py-2.5 font-medium text-slate-700">
                                {alloc.allocation_status}
                              </td>
                              <td className="px-3.5 py-2.5 text-right font-mono font-semibold text-slate-900 tabular-nums">
                                {alloc.allocated_quantity}
                              </td>
                            </tr>
                          ))}
                        </tbody>
                      </table>
                    </div>
                  </div>
                )}

                {/* Digital Gate Pass Banner (if issued) */}
                {selectedRequest.gate_pass && (
                  <div className="flex flex-col gap-3 rounded-xl border border-blue-200 bg-blue-50/70 p-4 sm:flex-row sm:items-center sm:justify-between">
                    <div>
                      <p className="font-display text-sm font-semibold text-slate-900">
                        Digital Gate Pass {selectedRequest.gate_pass.gate_pass_number} ·{' '}
                        <span className="text-blue-700">{selectedRequest.gate_pass.status}</span>
                      </p>
                      <p className="mt-0.5 text-slate-600">
                        Issued on MD approval ({formatDateTime(selectedRequest.gate_pass.issued_at)})
                      </p>
                    </div>
                    <button
                      type="button"
                      onClick={() =>
                        setGatePassPreview({
                          ...selectedRequest.gate_pass!,
                          allocations: (selectedRequest.allocations || []).filter(
                            (a) =>
                              (a.approval_revision ?? selectedRequest.gate_pass!.approval_revision) ===
                              selectedRequest.gate_pass!.approval_revision
                          ),
                        })
                      }
                      className="inline-flex items-center gap-1.5 rounded-lg bg-[#0F172A] px-3.5 py-2 text-xs font-medium text-white hover:bg-[#1E293B] whitespace-nowrap"
                    >
                      <Printer className="h-3.5 w-3.5" />
                      View / Print Gate Pass PDF
                    </button>
                  </div>
                )}

                {/* Alternate Approver Readiness Warning (prevents silent self-approval deadlock) */}
                {selectedRequest.approver_readiness &&
                  !selectedRequest.approver_readiness.alternate_approver_available &&
                  selectedRequest.approver_readiness.deadlock_warning && (
                    <div className="flex items-start gap-2.5 rounded-lg border border-amber-300 bg-amber-50 p-3.5 text-amber-950">
                      <AlertTriangle className="mt-0.5 h-4 w-4 shrink-0 text-amber-600" />
                      <div className="space-y-1">
                        <p className="font-semibold">
                          Authorized Alternate Approver Required ({selectedRequest.approver_readiness.required_role})
                        </p>
                        <p className="text-amber-900">
                          {selectedRequest.approver_readiness.deadlock_warning}
                        </p>
                      </div>
                    </div>
                  )}

                {/* Self-approval protection notice */}
                {isOwner &&
                  ACTION_ROLES.has(currentUser.role) &&
                  [
                    'Pending Stock Verification',
                    'Pending Finance Approval',
                    'Pending MD Approval',
                    'Awaiting Security Verification',
                  ].includes(selectedRequest.status) && (
                    <div className="rounded-lg border border-amber-200 bg-amber-50 p-3 text-amber-900">
                      Self-approval is disabled: because you submitted {selectedRequest.request_ref}, another authorized {currentUser.role} must verify or approve this stage.
                    </div>
                  )}

                {/* Sequential Approval Notes & Rejection/Reopen/Cancel Drawers */}
                {(canFinanceApprove || canMdApprove) && !rejectOpen && (
                  <div className="rounded-xl border border-slate-200 bg-slate-50 p-4 space-y-3">
                    <label className="block font-medium text-slate-800">
                      {canFinanceApprove
                        ? 'Finance Manager Approval Remarks (Optional)'
                        : 'Managing Director Final Approval Remarks (Optional)'}
                    </label>
                    <textarea
                      rows={2}
                      value={actionNotes}
                      onChange={(e) => setActionNotes(e.target.value)}
                      placeholder="Contract check, budget alignment, or dispatch instructions"
                      className="w-full rounded-lg border border-slate-200 bg-white p-2.5 text-xs text-slate-900 focus:border-blue-500 focus:outline-none"
                    />
                  </div>
                )}

                {rejectOpen && (
                  <div className="rounded-xl border border-red-200 bg-red-50/70 p-4 space-y-3">
                    <p className="font-semibold text-red-900">
                      Reject {selectedRequest.request_ref} & Release Reserved Stock
                    </p>
                    <textarea
                      rows={2}
                      value={rejectReason}
                      onChange={(e) => setRejectReason(e.target.value)}
                      placeholder="Enter mandatory rejection reason (minimum 3 characters)"
                      className="w-full rounded-lg border border-red-200 bg-white p-2.5 text-xs text-slate-900 focus:border-red-400 focus:outline-none"
                    />
                    <div className="flex justify-end gap-2">
                      <button
                        type="button"
                        onClick={() => setRejectOpen(false)}
                        className="rounded-lg border border-slate-200 bg-white px-3 py-1.5 text-xs font-medium text-slate-700"
                      >
                        Cancel
                      </button>
                      <button
                        type="button"
                        disabled={actionBusy || rejectReason.trim().length < 3}
                        onClick={handleReject}
                        className="rounded-lg bg-red-700 px-3.5 py-1.5 text-xs font-medium text-white hover:bg-red-800 disabled:opacity-50"
                      >
                        {actionBusy ? 'Rejecting...' : 'Confirm Rejection'}
                      </button>
                    </div>
                  </div>
                )}

                {reopenOpen && (
                  <div className="rounded-xl border border-amber-200 bg-amber-50/70 p-4 space-y-3">
                    <p className="font-semibold text-amber-950">
                      Reopen {selectedRequest.request_ref} to Draft for Modification?
                    </p>
                    <p className="text-amber-900">
                      Editing a submitted or approved request clears all previous approvals (Stock, Finance, MD), voids any active Digital Gate Pass, releases reserved inventory back to Available, and restarts the approval workflow from the beginning.
                    </p>
                    <input
                      type="text"
                      value={reopenReason}
                      onChange={(e) => setReopenReason(e.target.value)}
                      placeholder="Reason for modifying request details (e.g. site address or quantity change)"
                      className="h-9 w-full rounded-lg border border-amber-200 bg-white px-3 text-xs text-slate-900"
                    />
                    <div className="flex justify-end gap-2">
                      <button
                        type="button"
                        onClick={() => setReopenOpen(false)}
                        className="rounded-lg border border-slate-200 bg-white px-3 py-1.5 text-xs font-medium text-slate-700"
                      >
                        Keep Current Approvals
                      </button>
                      <button
                        type="button"
                        disabled={actionBusy}
                        onClick={handleReopenToDraft}
                        className="rounded-lg bg-amber-700 px-3.5 py-1.5 text-xs font-medium text-white hover:bg-amber-800 disabled:opacity-50"
                      >
                        {actionBusy ? 'Reopening...' : 'Clear Approvals & Reopen Draft'}
                      </button>
                    </div>
                  </div>
                )}

                {cancelOpen && (
                  <div className="rounded-xl border border-slate-300 bg-slate-50 p-4 space-y-3">
                    <p className="font-semibold text-slate-900">
                      Cancel Request {selectedRequest.request_ref}?
                    </p>
                    <input
                      type="text"
                      value={cancelReason}
                      onChange={(e) => setCancelReason(e.target.value)}
                      placeholder="Cancellation reason (optional)"
                      className="h-9 w-full rounded-lg border border-slate-200 bg-white px-3 text-xs text-slate-900"
                    />
                    <div className="flex justify-end gap-2">
                      <button
                        type="button"
                        onClick={() => setCancelOpen(false)}
                        className="rounded-lg border border-slate-200 bg-white px-3 py-1.5 text-xs font-medium text-slate-700"
                      >
                        Back
                      </button>
                      <button
                        type="button"
                        disabled={actionBusy}
                        onClick={handleCancelRequest}
                        className="rounded-lg bg-slate-800 px-3.5 py-1.5 text-xs font-medium text-white hover:bg-slate-900 disabled:opacity-50"
                      >
                        {actionBusy ? 'Cancelling...' : 'Confirm Cancellation'}
                      </button>
                    </div>
                  </div>
                )}
              </div>
            )}

            {/* Modal Footer Action Bar */}
            {selectedRequest && (
              <div className="flex flex-wrap items-center justify-between gap-3 border-t border-slate-200 bg-slate-50 px-6 py-4">
                <div className="flex flex-wrap items-center gap-2">
                  {canCancel && !cancelOpen && (
                    <button
                      type="button"
                      onClick={() => setCancelOpen(true)}
                      className="inline-flex items-center gap-1.5 rounded-lg border border-slate-300 bg-white px-3 py-2 text-xs font-medium text-slate-700 hover:bg-slate-100"
                    >
                      <Ban className="h-3.5 w-3.5" />
                      Cancel Request
                    </button>
                  )}
                  {canReopen && !reopenOpen && (
                    <button
                      type="button"
                      onClick={() => setReopenOpen(true)}
                      className="inline-flex items-center gap-1.5 rounded-lg border border-amber-300 bg-white px-3 py-2 text-xs font-medium text-amber-800 hover:bg-amber-50"
                    >
                      <RotateCcw className="h-3.5 w-3.5" />
                      Reopen to Edit
                    </button>
                  )}
                  {canRejectAtCurrentStage && !rejectOpen && (
                    <button
                      type="button"
                      onClick={() => setRejectOpen(true)}
                      className="inline-flex items-center gap-1.5 rounded-lg border border-red-200 bg-white px-3 py-2 text-xs font-medium text-red-700 hover:bg-red-50"
                    >
                      <XCircle className="h-3.5 w-3.5" />
                      Reject Request
                    </button>
                  )}
                </div>

                <div className="flex flex-wrap items-center gap-2.5">
                  {canEditDraft && (
                    <button
                      type="button"
                      onClick={() => openEditDraftModal(selectedRequest)}
                      className="inline-flex items-center gap-1.5 rounded-lg bg-[#2563EB] px-4 py-2 text-xs font-medium text-white hover:bg-[#1D4ED8]"
                    >
                      <Edit3 className="h-3.5 w-3.5" />
                      Edit & Submit Draft
                    </button>
                  )}

                  {canStockVerify && (
                    <button
                      type="button"
                      onClick={() => setStockVerifyTarget(selectedRequest)}
                      className="inline-flex items-center gap-1.5 rounded-lg bg-[#2563EB] px-4 py-2 text-xs font-medium text-white hover:bg-[#1D4ED8]"
                    >
                      <PackageCheck className="h-4 w-4" />
                      Verify & Allocate Stock
                    </button>
                  )}

                  {canFinanceApprove && (
                    <button
                      type="button"
                      disabled={actionBusy}
                      onClick={handleFinanceApprove}
                      className="inline-flex items-center gap-1.5 rounded-lg bg-[#2563EB] px-4 py-2 text-xs font-medium text-white hover:bg-[#1D4ED8] disabled:opacity-50"
                    >
                      <CheckCircle2 className="h-4 w-4" />
                      {actionBusy ? 'Approving...' : 'Confirm Finance Approval'}
                    </button>
                  )}

                  {canMdApprove && (
                    <button
                      type="button"
                      disabled={actionBusy}
                      onClick={handleMdApprove}
                      className="inline-flex items-center gap-1.5 rounded-lg bg-[#0F172A] px-4 py-2 text-xs font-medium text-white hover:bg-[#1E293B] disabled:opacity-50"
                    >
                      <ShieldCheck className="h-4 w-4 text-blue-400" />
                      {actionBusy ? 'Issuing Gate Pass...' : 'Approve & Generate Gate Pass'}
                    </button>
                  )}

                  {canSecurityExit && selectedRequest.gate_pass && (
                    <button
                      type="button"
                      onClick={() =>
                        setSecurityExitTarget({
                          ...selectedRequest.gate_pass!,
                          allocations: (selectedRequest.allocations || []).filter(
                            (a) =>
                              (a.approval_revision ?? selectedRequest.gate_pass!.approval_revision) ===
                              selectedRequest.gate_pass!.approval_revision
                          ),
                        })
                      }
                      className="inline-flex items-center gap-1.5 rounded-lg bg-emerald-700 px-4 py-2 text-xs font-medium text-white hover:bg-emerald-800"
                    >
                      <Truck className="h-4 w-4" />
                      Verify Gate Exit & Release
                    </button>
                  )}

                  <button
                    type="button"
                    onClick={() => setSelectedRequest(null)}
                    className="rounded-lg border border-slate-200 bg-white px-4 py-2 text-xs font-medium text-slate-700 hover:bg-slate-50"
                  >
                    Close
                  </button>
                </div>
              </div>
            )}
          </div>
        </div>
      )}

      {/* Stock Controller Verification & Allocation Modal */}
      {stockVerifyTarget && (
        <StockVerificationModal
          token={token}
          request={stockVerifyTarget}
          onClose={() => setStockVerifyTarget(null)}
          onCompleted={async () => {
            setSuccessMsg(
              `Stock verified and reserved for ${stockVerifyTarget.request_ref}. Forwarded to Finance Manager.`
            );
            await refreshAll();
            if (selectedRequest?.id === stockVerifyTarget.id) {
              await openDetailModal(stockVerifyTarget.id);
            }
          }}
        />
      )}

      {/* Digital Gate Pass Printable / PDF Modal */}
      {gatePassPreview && (
        <DigitalGatePassModal
          gatePass={gatePassPreview}
          onClose={() => setGatePassPreview(null)}
        />
      )}

      {/* Security Officer Exit Verification Modal */}
      {securityExitTarget && (
        <SecurityExitModal
          token={token}
          gatePass={securityExitTarget}
          onClose={() => setSecurityExitTarget(null)}
          onCompleted={async () => {
            setSuccessMsg(
              `Gate Pass ${securityExitTarget.gate_pass_number} cleared. Reserved stock transitioned to Released.`
            );
            await refreshAll();
            if (selectedRequest?.id === securityExitTarget.request_id) {
              await openDetailModal(securityExitTarget.request_id);
            }
          }}
        />
      )}
    </motion.div>
  );
};
