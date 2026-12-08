import React, { useCallback, useEffect, useMemo, useState } from 'react';
import { motion } from 'motion/react';
import { jsPDF } from 'jspdf';
import {
  AlertTriangle,
  CheckCircle2,
  Cpu,
  Download,
  Eye,
  Plus,
  Printer,
  RotateCcw,
  Search,
  Wrench,
  X,
} from 'lucide-react';
import { tcemsApi } from '../lib/api';
import { formatDateTime, getSystemBranding } from '../lib/roles';
import { applyCorporatePdfFooters, renderCorporatePdfHeader, renderWrappedMetaRows } from '../lib/pdfLayout';
import {
  INSTALLATION_OUTCOMES,
  type EligibleReleasedAllocation,
  type Employee,
  type EquipmentInstallation,
  type InstallationOutcome,
} from '../types/tcems';

interface InstallationsViewProps {
  token: string;
  currentUser: Employee;
  onWorkflowUpdated?: () => void;
  onOpenPassport?: (itemId: string) => void;
}

function getOutcomeClasses(outcome: InstallationOutcome): string {
  switch (outcome) {
    case 'Completed & Activated':
      return 'border-emerald-200 bg-emerald-50 text-emerald-700';
    case 'Installed - Pending Activation':
      return 'border-blue-200 bg-blue-50 text-blue-800';
    case 'Partially Commissioned':
      return 'border-amber-200 bg-amber-50 text-amber-800';
  }
}

interface InstallDraftLine {
  selected: boolean;
  installed_quantity: number;
  item_notes: string;
}

export const InstallationsView: React.FC<InstallationsViewProps> = ({
  token,
  currentUser,
  onWorkflowUpdated,
  onOpenPassport,
}) => {
  const [installations, setInstallations] = useState<EquipmentInstallation[]>([]);
  const [eligibleAllocations, setEligibleAllocations] = useState<EligibleReleasedAllocation[]>([]);
  const [loading, setLoading] = useState(true);
  const [migrationRequired, setMigrationRequired] = useState(false);
  const [errorMsg, setErrorMsg] = useState<string | null>(null);
  const [successMsg, setSuccessMsg] = useState<string | null>(null);

  const isTechnician = currentUser.role === 'Technician';
  const canOpenPassport =
    currentUser.role === 'Administrator' ||
    currentUser.role === 'Stock Controller' ||
    currentUser.role === 'Finance Manager' ||
    currentUser.role === 'Managing Director' ||
    currentUser.role === 'Technician' ||
    currentUser.role === 'Security Officer';

  const [scope, setScope] = useState<'all' | 'mine'>('all');
  const [outcomeFilter, setOutcomeFilter] = useState<InstallationOutcome | 'ALL'>('ALL');
  const [searchTerm, setSearchTerm] = useState('');

  // Close-out Modal state
  const [showCreateModal, setShowCreateModal] = useState(false);
  const [selectedRequestId, setSelectedRequestId] = useState('');
  const [installationDate, setInstallationDate] = useState(() => new Date().toISOString().slice(0, 10));
  const [activationDate, setActivationDate] = useState('');
  const [actualLocation, setActualLocation] = useState('');
  const [outcome, setOutcome] = useState<InstallationOutcome>('Completed & Activated');
  const [technicalRemarks, setTechnicalRemarks] = useState('');
  const [installerConfirmed, setInstallerConfirmed] = useState(false);
  const [draftLines, setDraftLines] = useState<Record<string, InstallDraftLine>>({});
  const [submitting, setSubmitting] = useState(false);

  const [detailInstall, setDetailInstall] = useState<EquipmentInstallation | null>(null);
  const [downloadingPdf, setDownloadingPdf] = useState(false);

  const [activationTarget, setActivationTarget] = useState<EquipmentInstallation | null>(null);
  const [confirmActDate, setConfirmActDate] = useState(() => new Date().toISOString().slice(0, 10));
  const [confirmActRemarks, setConfirmActRemarks] = useState('');
  const [submittingActivation, setSubmittingActivation] = useState(false);

  const loadData = useCallback(async () => {
    setLoading(true);
    setErrorMsg(null);
    try {
      const [instRes, eligRes] = await Promise.all([
        tcemsApi.getInstallations(token, {
          scope,
          outcome: outcomeFilter,
          search: searchTerm.trim(),
        }),
        tcemsApi.getEligibleReturnAllocations(token),
      ]);
      setInstallations(instRes.installations || []);
      setEligibleAllocations(eligRes.allocations || []);
      setMigrationRequired(Boolean(instRes.migrationRequired || eligRes.migrationRequired));
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : 'Unable to load installation close-out records.');
    } finally {
      setLoading(false);
    }
  }, [token, scope, outcomeFilter, searchTerm]);

  useEffect(() => {
    loadData();
  }, [loadData]);

  // Requests with Released items ready for Technician installation close-out
  const installableRequests = useMemo(() => {
    const grouped = new Map<
      string,
      {
        request_id: string;
        request_ref: string;
        gate_pass_number: string;
        client_or_recipient: string;
        delivery_site: string;
        allocations: EligibleReleasedAllocation[];
      }
    >();

    for (const alloc of eligibleAllocations) {
      if (alloc.released_outstanding_qty <= 0) continue;
      if (!grouped.has(alloc.request_id)) {
        grouped.set(alloc.request_id, {
          request_id: alloc.request_id,
          request_ref: alloc.request_ref,
          gate_pass_number: alloc.gate_pass_number,
          client_or_recipient: alloc.client_or_recipient,
          delivery_site: alloc.delivery_site,
          allocations: [],
        });
      }
      grouped.get(alloc.request_id)!.allocations.push(alloc);
    }

    return Array.from(grouped.values());
  }, [eligibleAllocations]);

  const selectedRequestGroup = useMemo(
    () => installableRequests.find((r) => r.request_id === selectedRequestId) || null,
    [installableRequests, selectedRequestId]
  );

  const openCreateModal = () => {
    setErrorMsg(null);
    setSuccessMsg(null);
    const first = installableRequests[0] || null;
    setSelectedRequestId(first?.request_id || '');
    setInstallationDate(new Date().toISOString().slice(0, 10));
    setActivationDate(new Date().toISOString().slice(0, 10));
    setActualLocation(first?.delivery_site || '');
    setOutcome('Completed & Activated');
    setTechnicalRemarks('');
    setInstallerConfirmed(false);

    if (first) {
      const initial: Record<string, InstallDraftLine> = {};
      for (const a of first.allocations) {
        initial[a.allocation_id] = {
          selected: true,
          installed_quantity: a.released_outstanding_qty,
          item_notes: '',
        };
      }
      setDraftLines(initial);
    } else {
      setDraftLines({});
    }
    setShowCreateModal(true);
  };

  const handleRequestSelectChange = (reqId: string) => {
    setSelectedRequestId(reqId);
    const group = installableRequests.find((r) => r.request_id === reqId);
    if (!group) {
      setDraftLines({});
      setActualLocation('');
      return;
    }
    setActualLocation(group.delivery_site);
    const nextDraft: Record<string, InstallDraftLine> = {};
    for (const a of group.allocations) {
      nextDraft[a.allocation_id] = {
        selected: true,
        installed_quantity: a.released_outstanding_qty,
        item_notes: '',
      };
    }
    setDraftLines(nextDraft);
  };

  const handleCreateSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!selectedRequestGroup) return;
    setErrorMsg(null);
    const todayIso = new Date().toISOString().slice(0, 10);

    if (installationDate > todayIso) {
      setErrorMsg('Installation date cannot be in the future.');
      return;
    }
    if (activationDate && activationDate > todayIso) {
      setErrorMsg('Activation date cannot be in the future.');
      return;
    }
    if (activationDate && activationDate < installationDate) {
      setErrorMsg('Activation date cannot be earlier than installation date.');
      return;
    }
    if (outcome === 'Completed & Activated' && !activationDate.trim()) {
      setErrorMsg('Activation date is required when outcome is Completed & Activated.');
      return;
    }
    if (outcome === 'Installed - Pending Activation' && activationDate.trim()) {
      setErrorMsg('Activation date must be blank when outcome is Installed - Pending Activation.');
      return;
    }

    const items = selectedRequestGroup.allocations
      .filter((a) => draftLines[a.allocation_id]?.selected)
      .map((a) => ({
        allocation_id: a.allocation_id,
        installed_quantity: draftLines[a.allocation_id].installed_quantity,
        item_notes: draftLines[a.allocation_id].item_notes.trim(),
      }));

    if (items.length === 0) {
      setErrorMsg('Select at least one released equipment item for installation close-out.');
      return;
    }

    setSubmitting(true);
    try {
      const res = await tcemsApi.recordEquipmentInstallation(token, {
        request_id: selectedRequestGroup.request_id,
        installation_date: installationDate,
        activation_date: activationDate.trim() ? activationDate.trim() : null,
        actual_installation_location: actualLocation.trim(),
        outcome,
        technical_remarks: technicalRemarks.trim(),
        installer_confirmed: installerConfirmed,
        items,
      });
      setShowCreateModal(false);
      setSuccessMsg(
        `Installation close-out ${res.installation.installation_ref} recorded (${res.installation.outcome}).`
      );
      await loadData();
      onWorkflowUpdated?.();
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : 'Unable to record installation close-out.');
    } finally {
      setSubmitting(false);
    }
  };

  const handleConfirmActivationSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!activationTarget) return;
    setErrorMsg(null);
    const todayIso = new Date().toISOString().slice(0, 10);
    if (confirmActDate > todayIso) {
      setErrorMsg('Activation date cannot be in the future.');
      return;
    }
    if (confirmActDate < activationTarget.installation_date) {
      setErrorMsg(`Activation date cannot be earlier than installation date (${activationTarget.installation_date}).`);
      return;
    }

    setSubmittingActivation(true);
    try {
      const res = await tcemsApi.confirmInstallationActivation(token, activationTarget.id, {
        activation_date: confirmActDate,
        activation_remarks: confirmActRemarks.trim(),
      });
      setActivationTarget(null);
      setConfirmActRemarks('');
      if (detailInstall?.id === res.installation.id) {
        setDetailInstall(res.installation);
      }
      setSuccessMsg(`Activation confirmed for ${res.installation.installation_ref} (${res.installation.activation_date}).`);
      await loadData();
      onWorkflowUpdated?.();
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : 'Unable to confirm equipment activation.');
    } finally {
      setSubmittingActivation(false);
    }
  };

  const openDetailModal = async (inst: EquipmentInstallation) => {
    setDetailInstall(inst);
    try {
      const res = await tcemsApi.getInstallationDetail(token, inst.id);
      setDetailInstall(res.installation);
    } catch {
      // Keep list record
    }
  };

  const handleDownloadInstallationPdf = async (inst: EquipmentInstallation) => {
    setDownloadingPdf(true);
    try {
      const branding = getSystemBranding();
      const doc = new jsPDF({ unit: 'pt', format: 'a4' });
      const pageWidth = doc.internal.pageSize.getWidth();
      const pageHeight = doc.internal.pageSize.getHeight();
      const shortName = (branding.company_short_name || 'T-Connect').toUpperCase();

      let y = await renderCorporatePdfHeader(
        doc,
        `${shortName} INSTALLATION & ACTIVATION RECORD`,
        `Ref: ${inst.installation_ref}  |  Request: ${inst.request_ref}  |  Outcome: ${inst.outcome}`
      );

      doc.setTextColor(15, 23, 42);
      doc.setFont('helvetica', 'bold');
      doc.setFontSize(11);
      doc.text('Deployment & Commissioning Details', 40, y);
      y += 16;

      const metaRows: Array<[string, string]> = [
        ['Request / Gate Pass', `${inst.request_ref} · ${inst.gate_pass_number}`],
        ['Client / Recipient', inst.client_or_recipient],
        ['Installation Location', inst.actual_installation_location],
        ['Installation Date', inst.installation_date],
        ['Activation Date', inst.activation_date || 'Pending Activation'],
        ['Commissioning Outcome', inst.outcome],
        ['Technician', `${inst.installer_name} (${inst.installer_employee_code}) · ${inst.installer_designation}`],
        ['Recorded Timestamp', formatDateTime(inst.installed_at)],
      ];

      y = renderWrappedMetaRows(doc, metaRows, y, { labelX: 40, valueX: 165 });
      y += 14;
      if (y > pageHeight - 130) {
        doc.addPage();
        y = 48;
      }

      doc.setFont('helvetica', 'bold');
      doc.setFontSize(11);
      doc.setTextColor(15, 23, 42);
      doc.text('Installed Equipment & Serial Identifiers', 40, y);
      y += 12;

      const drawInstallHeader = (topY: number) => {
        doc.setFillColor(241, 245, 249);
        doc.rect(40, topY, pageWidth - 80, 20, 'F');
        doc.setFont('helvetica', 'bold');
        doc.setFontSize(8.5);
        doc.setTextColor(51, 65, 85);
        doc.text('Asset ID', 46, topY + 13);
        doc.text('Equipment', 120, topY + 13);
        doc.text('Qty', 278, topY + 13);
        doc.text('Kit / UT / Router Serials', 322, topY + 13);
        return topY + 30;
      };

      y = drawInstallHeader(y);

      doc.setFont('helvetica', 'normal');
      doc.setFontSize(8.5);
      for (const item of inst.items || []) {
        const serials = [
          item.kit_serial_number ? `KIT:${item.kit_serial_number}` : '',
          item.ut_id ? `UT:${item.ut_id}` : '',
          item.router_serial_number ? `RTR:${item.router_serial_number}` : '',
        ]
          .filter(Boolean)
          .join(' | ');
        const eqLines = doc.splitTextToSize(item.equipment_name, 150) as string[];
        const serialLines = doc.splitTextToSize(serials || 'Quantity batch', pageWidth - 364) as string[];
        const rowH = Math.max(18, Math.max(eqLines.length, serialLines.length) * 11 + 6);

        if (y + rowH > pageHeight - 70) {
          doc.addPage();
          y = drawInstallHeader(44);
          doc.setFont('helvetica', 'normal');
          doc.setFontSize(8.5);
        }

        doc.setTextColor(15, 23, 42);
        doc.text(item.asset_id, 46, y);
        doc.text(eqLines, 120, y);
        doc.text(String(item.installed_quantity), 278, y);
        doc.text(serialLines, 322, y);
        y += rowH;
      }

      if (inst.technical_remarks) {
        y += 14;
        const remarkLines = doc.splitTextToSize(inst.technical_remarks, pageWidth - 84) as string[];
        if (y + remarkLines.length * 12 + 20 > pageHeight - 64) {
          doc.addPage();
          y = 48;
        }
        doc.setFont('helvetica', 'bold');
        doc.setTextColor(71, 85, 105);
        doc.text('Technical Remarks:', 40, y);
        doc.setFont('helvetica', 'normal');
        doc.setTextColor(15, 23, 42);
        doc.text(remarkLines, 40, y + 14);
      }

      applyCorporatePdfFooters(doc, inst.installation_ref);
      doc.save(`${inst.installation_ref}.pdf`);
    } finally {
      setDownloadingPdf(false);
    }
  };

  const stats = useMemo(() => {
    const activated = installations.filter((i) => i.outcome === 'Completed & Activated').length;
    const pendingAct = installations.filter((i) => i.outcome === 'Installed - Pending Activation').length;
    const partial = installations.filter((i) => i.outcome === 'Partially Commissioned').length;
    return { total: installations.length, activated, pendingAct, partial };
  }, [installations]);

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
            Field Commissioning & Activation
          </p>
          <h1 className="font-display mt-1 text-xl font-semibold text-slate-900">
            Installation & Activation Close-out
          </h1>
          <p className="mt-1 text-xs text-slate-600">
            Technician close-out for released equipment, capturing live deployment locations, activation dates, and serial commissioning records.
          </p>
        </div>

        <div className="flex flex-wrap items-center gap-2.5 shrink-0">
          {isTechnician && installableRequests.length > 0 && (
            <button
              type="button"
              onClick={openCreateModal}
              className="inline-flex items-center gap-2 rounded-lg bg-[#2563EB] px-4 py-2.5 text-xs font-medium text-white transition-colors hover:bg-[#1D4ED8] whitespace-nowrap"
            >
              <Plus className="h-4 w-4" />
              Record Installation Close-out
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
              Apply <span className="font-mono">supabase/migrations/005_equipment_returns_and_closeout.sql</span> to activate Technician installation close-out records.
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
          <p className="text-xs text-slate-500">Total Installations</p>
          <p className="font-display mt-1 text-2xl font-semibold text-slate-900 tabular-nums">
            {stats.total}
          </p>
        </div>
        <div className="rounded-xl border border-slate-200 bg-white p-4">
          <p className="text-xs text-slate-500">Completed & Activated</p>
          <p className="font-display mt-1 text-2xl font-semibold text-emerald-700 tabular-nums">
            {stats.activated}
          </p>
        </div>
        <div className="rounded-xl border border-slate-200 bg-white p-4">
          <p className="text-xs text-slate-500">Pending Activation</p>
          <p className="font-display mt-1 text-2xl font-semibold text-blue-700 tabular-nums">
            {stats.pendingAct}
          </p>
        </div>
        <div className="rounded-xl border border-slate-200 bg-white p-4">
          <p className="text-xs text-slate-500">Partially Commissioned</p>
          <p className="font-display mt-1 text-2xl font-semibold text-amber-700 tabular-nums">
            {stats.partial}
          </p>
        </div>
      </div>

      {/* Filters */}
      <div className="flex flex-col gap-3 rounded-xl border border-slate-200 bg-white p-4 sm:flex-row sm:items-center sm:justify-between">
        <div className="flex flex-wrap items-center gap-1.5">
          <button
            type="button"
            onClick={() => setScope('all')}
            className={`rounded-lg px-3 py-1.5 text-xs font-medium transition-colors ${
              scope === 'all'
                ? 'bg-[#0F172A] text-white'
                : 'bg-slate-100 text-slate-700 hover:bg-slate-200'
            }`}
          >
            All Installations
          </button>
          {isTechnician && (
            <button
              type="button"
              onClick={() => setScope('mine')}
              className={`rounded-lg px-3 py-1.5 text-xs font-medium transition-colors ${
                scope === 'mine'
                  ? 'bg-[#0F172A] text-white'
                  : 'bg-slate-100 text-slate-700 hover:bg-slate-200'
              }`}
            >
              My Installations
            </button>
          )}
        </div>

        <div className="flex flex-wrap items-center gap-2.5">
          <select
            value={outcomeFilter}
            onChange={(e) => setOutcomeFilter(e.target.value as InstallationOutcome | 'ALL')}
            aria-label="Filter by outcome"
            className="rounded-lg border border-slate-200 bg-white px-3 py-1.5 text-xs text-slate-700 focus:border-blue-600 focus:outline-none"
          >
            <option value="ALL">All Outcomes</option>
            {INSTALLATION_OUTCOMES.map((o) => (
              <option key={o} value={o}>
                {o}
              </option>
            ))}
          </select>

          <div className="relative">
            <Search className="pointer-events-none absolute top-1/2 left-2.5 h-3.5 w-3.5 -translate-y-1/2 text-slate-400" />
            <input
              type="search"
              value={searchTerm}
              onChange={(e) => setSearchTerm(e.target.value)}
              placeholder="Search ref, client, site..."
              className="w-56 rounded-lg border border-slate-200 py-1.5 pr-3 pl-8 text-xs text-slate-800 placeholder:text-slate-400 focus:border-blue-600 focus:outline-none"
            />
          </div>
        </div>
      </div>

      {/* Ledger Table */}
      <div className="overflow-hidden rounded-xl border border-slate-200 bg-white">
        <div className="overflow-x-auto">
          <table className="w-full text-left text-xs">
            <thead>
              <tr className="border-b border-slate-200 bg-slate-50 text-slate-500">
                <th className="px-4 py-3 font-medium">Install Ref</th>
                <th className="px-4 py-3 font-medium">Request & Gate Pass</th>
                <th className="px-4 py-3 font-medium">Client & Actual Location</th>
                <th className="px-4 py-3 font-medium">Technician</th>
                <th className="px-4 py-3 font-medium">Dates</th>
                <th className="px-4 py-3 font-medium">Outcome</th>
                <th className="px-4 py-3 text-right font-medium">Actions</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-slate-100">
              {loading ? (
                <tr>
                  <td colSpan={7} className="px-4 py-10 text-center text-slate-500">
                    Loading installation close-outs...
                  </td>
                </tr>
              ) : installations.length === 0 ? (
                <tr>
                  <td colSpan={7} className="px-4 py-10 text-center text-slate-500">
                    No installation close-out records found.
                  </td>
                </tr>
              ) : (
                installations.map((inst) => (
                  <tr key={inst.id} className="hover:bg-slate-50/70">
                    <td className="px-4 py-3">
                      <p className="font-mono font-semibold text-slate-900">{inst.installation_ref}</p>
                      <p className="font-mono text-[11px] text-slate-500 tabular-nums">
                        {(inst.items || []).reduce((acc, i) => acc + i.installed_quantity, 0)} unit(s)
                      </p>
                    </td>
                    <td className="px-4 py-3">
                      <p className="font-mono font-medium text-slate-800">{inst.request_ref}</p>
                      <p className="font-mono text-[11px] text-slate-500">{inst.gate_pass_number}</p>
                    </td>
                    <td className="px-4 py-3">
                      <p className="font-medium text-slate-900">{inst.client_or_recipient}</p>
                      <p className="text-[11px] text-slate-500">{inst.actual_installation_location}</p>
                    </td>
                    <td className="px-4 py-3">
                      <p className="font-medium text-slate-900">{inst.installer_name}</p>
                      <p className="font-mono text-[11px] text-slate-500">{inst.installer_employee_code}</p>
                    </td>
                    <td className="px-4 py-3 font-mono text-[11px] text-slate-600 tabular-nums">
                      <p>Inst: {inst.installation_date}</p>
                      <p>Act: {inst.activation_date || 'Pending'}</p>
                    </td>
                    <td className="px-4 py-3">
                      <span
                        className={`inline-flex items-center rounded-md border px-2 py-0.5 text-[11px] font-medium whitespace-nowrap ${getOutcomeClasses(
                          inst.outcome
                        )}`}
                      >
                        {inst.outcome}
                      </span>
                    </td>
                    <td className="px-4 py-3 text-right">
                      <div className="inline-flex items-center justify-end gap-2">
                        {isTechnician && inst.outcome === 'Installed - Pending Activation' && (
                          <button
                            type="button"
                            onClick={() => {
                              setActivationTarget(inst);
                              setConfirmActDate(new Date().toISOString().slice(0, 10));
                              setConfirmActRemarks('');
                            }}
                            className="inline-flex items-center gap-1 rounded-md bg-[#2563EB] px-2.5 py-1 text-[11px] font-medium text-white hover:bg-[#1D4ED8] whitespace-nowrap"
                          >
                            <CheckCircle2 className="h-3.5 w-3.5" />
                            Confirm Activation
                          </button>
                        )}
                        <button
                          type="button"
                          onClick={() => openDetailModal(inst)}
                          className="inline-flex items-center gap-1 rounded-md border border-slate-200 bg-white px-2.5 py-1 text-[11px] font-medium text-slate-700 hover:bg-slate-50"
                        >
                          <Eye className="h-3.5 w-3.5" />
                          View Record
                        </button>
                      </div>
                    </td>
                  </tr>
                ))
              )}
            </tbody>
          </table>
        </div>
      </div>

      {/* Record Installation Modal (Technician Only) */}
      {showCreateModal && isTechnician && (
        <div
          className="fixed inset-0 z-50 flex items-center justify-center bg-[#060B18]/75 p-4 backdrop-blur-xs"
          role="dialog"
          aria-modal="true"
          aria-label="Record Installation Close-out"
        >
          <div className="flex max-h-[92vh] w-full max-w-4xl flex-col overflow-hidden rounded-xl border border-slate-200 bg-white shadow-2xl">
            <div className="flex items-center justify-between border-b border-slate-200 bg-[#080E1F] px-6 py-4 text-white">
              <div className="flex items-center gap-2.5">
                <Wrench className="h-5 w-5 text-blue-400" />
                <div>
                  <h2 className="font-display text-base font-semibold">
                    Record Installation & Activation Close-out
                  </h2>
                  <p className="text-xs text-slate-300">
                    Transitions released units to Installed and updates live asset deployment custody.
                  </p>
                </div>
              </div>
              <button
                type="button"
                onClick={() => setShowCreateModal(false)}
                className="rounded-lg p-1.5 text-slate-300 hover:bg-white/10 hover:text-white"
              >
                <X className="h-5 w-5" />
              </button>
            </div>

            <form onSubmit={handleCreateSubmit} className="flex-1 space-y-5 overflow-y-auto p-6 text-xs">
              <div>
                <label className="block font-medium text-slate-700">
                  Select Released Request & Gate Pass *
                </label>
                <select
                  value={selectedRequestId}
                  onChange={(e) => handleRequestSelectChange(e.target.value)}
                  required
                  className="mt-1.5 w-full rounded-lg border border-slate-200 bg-white px-3 py-2 text-xs text-slate-900 focus:border-blue-600 focus:outline-none"
                >
                  {installableRequests.map((g) => (
                    <option key={g.request_id} value={g.request_id}>
                      {g.request_ref} · {g.gate_pass_number} · {g.client_or_recipient} ({g.delivery_site})
                    </option>
                  ))}
                </select>
              </div>

              {selectedRequestGroup && (
                <>
                  <div className="grid grid-cols-1 gap-4 sm:grid-cols-2 lg:grid-cols-4">
                    <div>
                      <label className="block font-medium text-slate-700">Installation Date *</label>
                      <input
                        type="date"
                        required
                        max={new Date().toISOString().slice(0, 10)}
                        value={installationDate}
                        onChange={(e) => setInstallationDate(e.target.value)}
                        className="mt-1 w-full rounded-lg border border-slate-200 px-3 py-2 font-mono text-xs"
                      />
                    </div>
                    <div>
                      <label className="block font-medium text-slate-700">
                        Activation Date {outcome === 'Completed & Activated' ? '*' : ''}
                      </label>
                      <input
                        type="date"
                        required={outcome === 'Completed & Activated'}
                        disabled={outcome === 'Installed - Pending Activation'}
                        value={outcome === 'Installed - Pending Activation' ? '' : activationDate}
                        min={installationDate}
                        max={new Date().toISOString().slice(0, 10)}
                        onChange={(e) => setActivationDate(e.target.value)}
                        className="mt-1 w-full rounded-lg border border-slate-200 px-3 py-2 font-mono text-xs disabled:bg-slate-100"
                      />
                    </div>
                    <div className="sm:col-span-2">
                      <label className="block font-medium text-slate-700">Commissioning Outcome *</label>
                      <select
                        value={outcome}
                        onChange={(e) => {
                          const next = e.target.value as InstallationOutcome;
                          setOutcome(next);
                          if (next === 'Installed - Pending Activation') {
                            setActivationDate('');
                          } else if (next === 'Completed & Activated' && !activationDate) {
                            setActivationDate(installationDate || new Date().toISOString().slice(0, 10));
                          }
                        }}
                        className="mt-1 w-full rounded-lg border border-slate-200 bg-white px-3 py-2 text-xs"
                      >
                        {INSTALLATION_OUTCOMES.map((o) => (
                          <option key={o} value={o}>
                            {o}
                          </option>
                        ))}
                      </select>
                    </div>
                  </div>

                  <div>
                    <label className="block font-medium text-slate-700">
                      Actual Installation Location (Live Site Custody) *
                    </label>
                    <input
                      type="text"
                      required
                      minLength={2}
                      value={actualLocation}
                      onChange={(e) => setActualLocation(e.target.value)}
                      placeholder="Exact terminal/rack/branch deployment site"
                      className="mt-1 w-full rounded-lg border border-slate-200 px-3 py-2 text-xs"
                    />
                  </div>

                  <div>
                    <p className="font-semibold text-slate-900">
                      Released Equipment Eligible for Installation
                    </p>
                    <div className="mt-2 space-y-2.5">
                      {selectedRequestGroup.allocations.map((a) => {
                        const d = draftLines[a.allocation_id];
                        const serials = [
                          a.kit_serial_number ? `Kit: ${a.kit_serial_number}` : '',
                          a.ut_id ? `UT: ${a.ut_id}` : '',
                          a.router_serial_number ? `Router: ${a.router_serial_number}` : '',
                        ]
                          .filter(Boolean)
                          .join(' · ');

                        return (
                          <div
                            key={a.allocation_id}
                            className={`rounded-lg border p-3.5 ${
                              d?.selected ? 'border-blue-300 bg-blue-50/30' : 'border-slate-200 bg-white'
                            }`}
                          >
                            <div className="flex flex-col gap-3 sm:flex-row sm:items-center sm:justify-between">
                              <label className="flex items-start gap-2.5 cursor-pointer">
                                <input
                                  type="checkbox"
                                  checked={Boolean(d?.selected)}
                                  onChange={(e) =>
                                    setDraftLines((prev) => ({
                                      ...prev,
                                      [a.allocation_id]: {
                                        ...prev[a.allocation_id],
                                        selected: e.target.checked,
                                      },
                                    }))
                                  }
                                  className="mt-0.5 h-4 w-4 rounded border-slate-300 text-blue-600"
                                />
                                <div>
                                  <p className="font-mono font-semibold text-slate-900">
                                    {a.asset_id} · {a.equipment_name}
                                  </p>
                                  <p className="font-mono text-[11px] text-slate-500">
                                    {serials || 'Quantity accessory'} · Released awaiting install: {a.released_outstanding_qty}
                                  </p>
                                </div>
                              </label>

                              {d?.selected && (
                                <div className="flex items-center gap-2.5">
                                  <div>
                                    <label className="block text-[11px] text-slate-600">Install Qty</label>
                                    <input
                                      type="number"
                                      min={1}
                                      max={a.released_outstanding_qty}
                                      disabled={a.tracking_mode === 'serialized'}
                                      value={d.installed_quantity}
                                      onChange={(e) =>
                                        setDraftLines((prev) => ({
                                          ...prev,
                                          [a.allocation_id]: {
                                            ...prev[a.allocation_id],
                                            installed_quantity: Math.max(
                                              1,
                                              Math.min(
                                                a.released_outstanding_qty,
                                                Number(e.target.value) || 1
                                              )
                                            ),
                                          },
                                        }))
                                      }
                                      className="mt-0.5 w-20 rounded border border-slate-200 px-2 py-1 font-mono text-xs disabled:bg-slate-100"
                                    />
                                  </div>
                                  <div>
                                    <label className="block text-[11px] text-slate-600">Item Notes</label>
                                    <input
                                      type="text"
                                      value={d.item_notes}
                                      onChange={(e) =>
                                        setDraftLines((prev) => ({
                                          ...prev,
                                          [a.allocation_id]: {
                                            ...prev[a.allocation_id],
                                            item_notes: e.target.value,
                                          },
                                        }))
                                      }
                                      placeholder="Signal/port notes..."
                                      className="mt-0.5 w-48 rounded border border-slate-200 px-2 py-1 text-xs"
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

                  <div>
                    <label className="block font-medium text-slate-700">Technical Commissioning Remarks</label>
                    <textarea
                      rows={2}
                      value={technicalRemarks}
                      onChange={(e) => setTechnicalRemarks(e.target.value)}
                      placeholder="Dish alignment, telemetry checks, handoff notes..."
                      className="mt-1 w-full rounded-lg border border-slate-200 px-3 py-2 text-xs"
                    />
                  </div>

                  <label className="flex items-start gap-2.5 rounded-lg border border-slate-200 bg-slate-50 p-3 cursor-pointer">
                    <input
                      type="checkbox"
                      checked={installerConfirmed}
                      onChange={(e) => setInstallerConfirmed(e.target.checked)}
                      className="mt-0.5 h-4 w-4 rounded border-slate-300 text-blue-600"
                    />
                    <span className="text-xs text-slate-700">
                      Digital Technician Confirmation: I confirm the selected equipment has been physically installed and verified at the specified deployment site.
                    </span>
                  </label>
                </>
              )}

              <div className="flex items-center justify-end gap-2.5 border-t border-slate-200 pt-4">
                <button
                  type="button"
                  onClick={() => setShowCreateModal(false)}
                  className="rounded-lg border border-slate-200 bg-white px-4 py-2 text-xs font-medium text-slate-700 hover:bg-slate-50"
                >
                  Cancel
                </button>
                <button
                  type="submit"
                  disabled={submitting || !installerConfirmed || !selectedRequestGroup}
                  className="inline-flex items-center gap-1.5 rounded-lg bg-[#2563EB] px-4 py-2 text-xs font-medium text-white hover:bg-[#1D4ED8] disabled:opacity-60"
                >
                  <Cpu className="h-4 w-4" />
                  {submitting ? 'Saving Close-out...' : 'Submit Installation Close-out'}
                </button>
              </div>
            </form>
          </div>
        </div>
      )}

      {/* Installation Detail & Printable PDF Modal */}
      {detailInstall && (
        <div
          className="fixed inset-0 z-50 flex items-center justify-center bg-[#060B18]/75 p-4 backdrop-blur-xs print:static print:bg-white print:p-0"
          role="dialog"
          aria-modal="true"
          aria-label="Installation Completion Record"
        >
          <div className="flex max-h-[92vh] w-full max-w-3xl flex-col overflow-hidden rounded-xl border border-slate-200 bg-white shadow-2xl print:max-h-none print:border-0 print:shadow-none">
            <div className="flex flex-wrap items-center justify-between gap-3 border-b border-slate-200 bg-[#080E1F] px-6 py-4 text-white print:hidden">
              <div>
                <h2 className="font-display text-base font-semibold">
                  Installation Completion Record · {detailInstall.installation_ref}
                </h2>
                <p className="text-xs text-slate-300">
                  {detailInstall.request_ref} · {detailInstall.gate_pass_number} · {detailInstall.outcome}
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
                  onClick={() => handleDownloadInstallationPdf(detailInstall)}
                  className="inline-flex items-center gap-1.5 rounded-lg bg-[#2563EB] px-3 py-1.5 text-xs font-medium text-white hover:bg-[#1D4ED8] disabled:opacity-60"
                >
                  <Download className="h-3.5 w-3.5" />
                  {downloadingPdf ? 'Generating PDF...' : 'Download Completion PDF'}
                </button>
                <button
                  type="button"
                  onClick={() => setDetailInstall(null)}
                  className="rounded-lg p-1.5 text-slate-300 hover:bg-white/10 hover:text-white"
                >
                  <X className="h-5 w-5" />
                </button>
              </div>
            </div>

            <div className="flex-1 space-y-5 overflow-y-auto p-6 text-xs print:overflow-visible">
              <div className="grid grid-cols-1 gap-4 sm:grid-cols-3">
                <div className="rounded-lg border border-slate-200 bg-slate-50/70 p-3.5">
                  <p className="text-slate-500">Client & Location</p>
                  <p className="mt-1 font-semibold text-slate-900">{detailInstall.client_or_recipient}</p>
                  <p className="mt-0.5 text-slate-700">{detailInstall.actual_installation_location}</p>
                </div>
                <div className="rounded-lg border border-slate-200 bg-slate-50/70 p-3.5">
                  <p className="text-slate-500">Timeline & Outcome</p>
                  <p className="mt-1 font-mono text-slate-900">
                    Installed: {detailInstall.installation_date}
                  </p>
                  <p className="font-mono text-slate-700">
                    Activated: {detailInstall.activation_date || 'Pending Activation'}
                  </p>
                </div>
                <div className="rounded-lg border border-slate-200 bg-slate-50/70 p-3.5">
                  <p className="text-slate-500">Technician Sign-Off</p>
                  <p className="mt-1 font-semibold text-slate-900">{detailInstall.installer_name}</p>
                  <p className="font-mono text-[11px] text-slate-600">
                    {detailInstall.installer_employee_code} · {formatDateTime(detailInstall.installed_at)}
                  </p>
                </div>
              </div>

              {detailInstall.technical_remarks && (
                <div className="rounded-lg border border-slate-200 bg-slate-50 p-3.5 text-slate-700">
                  <strong className="text-slate-900">Technical Remarks:</strong> {detailInstall.technical_remarks}
                </div>
              )}

              <div className="overflow-x-auto rounded-lg border border-slate-200">
                <table className="w-full text-left text-xs">
                  <thead>
                    <tr className="border-b border-slate-200 bg-slate-50 text-slate-500">
                      <th className="px-3.5 py-2 font-medium">Asset ID</th>
                      <th className="px-3.5 py-2 font-medium">Equipment</th>
                      <th className="px-3.5 py-2 font-medium">Serial Identifiers</th>
                      <th className="px-3.5 py-2 text-right font-medium">Installed Qty</th>
                    </tr>
                  </thead>
                  <tbody className="divide-y divide-slate-100">
                    {(detailInstall.items || []).map((item) => (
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
                          {item.item_notes && <p className="text-[11px] text-slate-500">{item.item_notes}</p>}
                        </td>
                        <td className="px-3.5 py-2.5 font-mono text-[11px] text-slate-600">
                          {[
                            item.kit_serial_number ? `Kit: ${item.kit_serial_number}` : '',
                            item.ut_id ? `UT: ${item.ut_id}` : '',
                            item.router_serial_number ? `Router: ${item.router_serial_number}` : '',
                          ]
                            .filter(Boolean)
                            .join(' · ') || 'Quantity batch'}
                        </td>
                        <td className="px-3.5 py-2.5 text-right font-mono font-semibold text-slate-900 tabular-nums">
                          {item.installed_quantity}
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
              {detailInstall.events && detailInstall.events.length > 0 && (
                <div className="rounded-lg border border-slate-200 bg-white">
                  <div className="border-b border-slate-100 px-4 py-2.5">
                    <h3 className="font-display text-xs font-semibold text-slate-900">
                      Commissioning & Activation Timeline
                      {detailInstall.initial_outcome ? ` · Baseline: ${detailInstall.initial_outcome}` : ''}
                    </h3>
                  </div>
                  <div className="divide-y divide-slate-100">
                    {detailInstall.events.map((ev) => (
                      <div key={ev.id} className="flex flex-wrap items-center justify-between gap-2 px-4 py-2.5 text-xs">
                        <div>
                          <span className="font-mono font-semibold text-slate-900">{ev.event_type}</span>
                          <span className="ml-2 text-slate-700">{ev.outcome}</span>
                          {ev.activation_date && (
                            <span className="ml-2 font-mono text-[11px] text-emerald-700">
                              Act: {ev.activation_date}
                            </span>
                          )}
                          {ev.notes && <p className="mt-0.5 text-[11px] text-slate-500">{ev.notes}</p>}
                        </div>
                        <span className="font-mono text-[11px] text-slate-500">
                          {ev.actor_name} ({ev.actor_employee_code}) · {formatDateTime(ev.created_at)}
                        </span>
                      </div>
                    ))}
                  </div>
                </div>
              )}
            </div>
          </div>
        </div>
      )}

      {/* Confirm Activation Modal (Technician Only) */}
      {activationTarget && isTechnician && (
        <div
          className="fixed inset-0 z-50 flex items-center justify-center bg-[#060B18]/75 p-4 backdrop-blur-xs"
          role="dialog"
          aria-modal="true"
          aria-label="Confirm Equipment Activation"
        >
          <div className="w-full max-w-md overflow-hidden rounded-xl border border-slate-200 bg-white shadow-2xl">
            <div className="flex items-center justify-between border-b border-slate-200 bg-[#080E1F] px-5 py-3.5 text-white">
              <div>
                <h2 className="font-display text-sm font-semibold">
                  Confirm Activation · {activationTarget.installation_ref}
                </h2>
                <p className="text-[11px] text-slate-300">
                  {activationTarget.client_or_recipient} · Installed {activationTarget.installation_date}
                </p>
              </div>
              <button
                type="button"
                onClick={() => setActivationTarget(null)}
                className="rounded p-1 text-slate-300 hover:bg-white/10 hover:text-white"
              >
                <X className="h-4 w-4" />
              </button>
            </div>
            <form onSubmit={handleConfirmActivationSubmit} className="space-y-4 p-5 text-xs">
              <div>
                <label className="block font-medium text-slate-700">Activation Date *</label>
                <input
                  type="date"
                  required
                  min={activationTarget.installation_date}
                  max={new Date().toISOString().slice(0, 10)}
                  value={confirmActDate}
                  onChange={(e) => setConfirmActDate(e.target.value)}
                  className="mt-1 w-full rounded-lg border border-slate-200 px-3 py-2 font-mono text-xs"
                />
              </div>
              <div>
                <label className="block font-medium text-slate-700">Activation Notes</label>
                <textarea
                  rows={3}
                  value={confirmActRemarks}
                  onChange={(e) => setConfirmActRemarks(e.target.value)}
                  placeholder="Link provisioning confirmation, throughput verification..."
                  className="mt-1 w-full rounded-lg border border-slate-200 px-3 py-2 text-xs"
                />
              </div>
              <div className="flex justify-end gap-2">
                <button
                  type="button"
                  onClick={() => setActivationTarget(null)}
                  className="rounded-lg border border-slate-200 bg-white px-3.5 py-2 font-medium text-slate-700 hover:bg-slate-50"
                >
                  Cancel
                </button>
                <button
                  type="submit"
                  disabled={submittingActivation}
                  className="rounded-lg bg-[#2563EB] px-3.5 py-2 font-medium text-white hover:bg-[#1D4ED8] disabled:opacity-60"
                >
                  {submittingActivation ? 'Confirming...' : 'Confirm Activation'}
                </button>
              </div>
            </form>
          </div>
        </div>
      )}
    </motion.div>
  );
};
