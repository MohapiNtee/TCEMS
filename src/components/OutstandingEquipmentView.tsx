import React, { useCallback, useEffect, useMemo, useState } from 'react';
import { motion } from 'motion/react';
import {
  AlertTriangle,
  ArrowRight,
  BellRing,
  CheckCircle2,
  Cpu,
  History,
  RotateCcw,
  Search,
  ShieldCheck,
  Wrench,
} from 'lucide-react';
import { tcemsApi } from '../lib/api';
import { formatDateTime } from '../lib/roles';
import type {
  ActiveRoute,
  Employee,
  EquipmentReturn,
  OutstandingEquipmentOverview,
} from '../types/tcems';

interface OutstandingEquipmentViewProps {
  token: string;
  currentUser: Employee;
  onOpenPassport?: (itemId: string) => void;
  onNavigate?: (route: ActiveRoute) => void;
  onWorkflowUpdated?: () => void;
}

type OperationalTab =
  | 'all'
  | 'released-awaiting-install'
  | 'expected-return'
  | 'overdue-returns'
  | 'awaiting-security'
  | 'awaiting-stock'
  | 'installed-equipment'
  | 'faulty-maintenance';

export const OutstandingEquipmentView: React.FC<OutstandingEquipmentViewProps> = ({
  token,
  currentUser,
  onOpenPassport,
  onNavigate,
  onWorkflowUpdated,
}) => {
  const [overview, setOverview] = useState<OutstandingEquipmentOverview | null>(null);
  const [awaitingSecurityReturns, setAwaitingSecurityReturns] = useState<EquipmentReturn[]>([]);
  const [awaitingStockReturns, setAwaitingStockReturns] = useState<EquipmentReturn[]>([]);
  const [loading, setLoading] = useState(true);
  const [syncingOverdue, setSyncingOverdue] = useState(false);
  const [errorMsg, setErrorMsg] = useState<string | null>(null);
  const [syncNotice, setSyncNotice] = useState<string | null>(null);

  const [activeTab, setActiveTab] = useState<OperationalTab>('all');
  const [searchTerm, setSearchTerm] = useState('');

  const canOpenPassport =
    currentUser.role === 'Administrator' ||
    currentUser.role === 'Stock Controller' ||
    currentUser.role === 'Finance Manager' ||
    currentUser.role === 'Managing Director' ||
    currentUser.role === 'Technician' ||
    currentUser.role === 'Security Officer';

  const loadData = useCallback(async () => {
    setLoading(true);
    setErrorMsg(null);
    try {
      const [ov, secRet, stkRet] = await Promise.all([
        tcemsApi.getOutstandingEquipment(token, false),
        tcemsApi.getEquipmentReturns(token, { status: 'Awaiting Security Entry', scope: 'all' }),
        tcemsApi.getEquipmentReturns(token, { status: 'Awaiting Stock Confirmation', scope: 'all' }),
      ]);
      setOverview(ov);
      setAwaitingSecurityReturns(secRet.returns || []);
      setAwaitingStockReturns(stkRet.returns || []);
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : 'Unable to load outstanding equipment tracking.');
    } finally {
      setLoading(false);
    }
  }, [token]);

  useEffect(() => {
    loadData();
  }, [loadData]);

  const handleSyncOverdue = async () => {
    setSyncingOverdue(true);
    setSyncNotice(null);
    setErrorMsg(null);
    try {
      const res = await tcemsApi.syncOverdueReturns(token);
      setSyncNotice(
        res.newlyAlertedCount > 0
          ? `Issued ${res.newlyAlertedCount} new overdue return alert(s) to requesters, Stock Controllers, Finance, and Managing Director.`
          : 'All overdue return alerts are already synchronized (no duplicate notifications created).'
      );
      await loadData();
      onWorkflowUpdated?.();
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : 'Unable to sync overdue return notifications.');
    } finally {
      setSyncingOverdue(false);
    }
  };

  const allocations = overview?.allocations || [];
  const faultyMaintenance = overview?.faultyAndMaintenanceItems || [];

  const counts = useMemo(() => {
    const releasedAwaitingInstall = allocations.filter((a) => a.released_outstanding_qty > 0).length;
    const expectedReturn = allocations.filter((a) => a.is_return_expected).length;
    const overdue = allocations.filter((a) => a.is_overdue).length;
    const installed = allocations.filter((a) => a.installed_active_qty > 0).length;
    return {
      all: allocations.length,
      releasedAwaitingInstall,
      expectedReturn,
      overdue,
      awaitingSecurity: overview?.returnsAwaitingSecurityCount ?? awaitingSecurityReturns.length,
      awaitingStock: overview?.returnsAwaitingStockCount ?? awaitingStockReturns.length,
      installed,
      faultyMaint: faultyMaintenance.length,
    };
  }, [allocations, faultyMaintenance, overview, awaitingSecurityReturns.length, awaitingStockReturns.length]);

  const normalizedSearch = searchTerm.trim().toLowerCase();

  const filteredAllocations = useMemo(() => {
    return allocations.filter((a) => {
      if (activeTab === 'released-awaiting-install' && a.released_outstanding_qty <= 0) return false;
      if (activeTab === 'expected-return' && !a.is_return_expected) return false;
      if (activeTab === 'overdue-returns' && !a.is_overdue) return false;
      if (activeTab === 'installed-equipment' && a.installed_active_qty <= 0) return false;

      if (!normalizedSearch) return true;
      return (
        a.asset_id.toLowerCase().includes(normalizedSearch) ||
        a.equipment_name.toLowerCase().includes(normalizedSearch) ||
        a.request_ref.toLowerCase().includes(normalizedSearch) ||
        a.gate_pass_number.toLowerCase().includes(normalizedSearch) ||
        a.client_or_recipient.toLowerCase().includes(normalizedSearch) ||
        a.requester_name.toLowerCase().includes(normalizedSearch) ||
        (a.deployment_location || '').toLowerCase().includes(normalizedSearch) ||
        (a.kit_serial_number || '').toLowerCase().includes(normalizedSearch) ||
        (a.ut_id || '').toLowerCase().includes(normalizedSearch)
      );
    });
  }, [allocations, activeTab, normalizedSearch]);

  const filteredFaultyMaintenance = useMemo(() => {
    if (!normalizedSearch) return faultyMaintenance;
    return faultyMaintenance.filter(
      (item) =>
        item.asset_id.toLowerCase().includes(normalizedSearch) ||
        item.equipment_name.toLowerCase().includes(normalizedSearch) ||
        item.current_location.toLowerCase().includes(normalizedSearch) ||
        (item.kit_serial_number || '').toLowerCase().includes(normalizedSearch) ||
        (item.ut_id || '').toLowerCase().includes(normalizedSearch)
    );
  }, [faultyMaintenance, normalizedSearch]);

  const filteredPendingReturns = useMemo(() => {
    const source =
      activeTab === 'awaiting-security' ? awaitingSecurityReturns : awaitingStockReturns;
    if (!normalizedSearch) return source;
    return source.filter(
      (r) =>
        r.return_ref.toLowerCase().includes(normalizedSearch) ||
        r.request_ref.toLowerCase().includes(normalizedSearch) ||
        r.gate_pass_number.toLowerCase().includes(normalizedSearch) ||
        r.client_or_recipient.toLowerCase().includes(normalizedSearch) ||
        r.returner_name.toLowerCase().includes(normalizedSearch)
    );
  }, [activeTab, awaitingSecurityReturns, awaitingStockReturns, normalizedSearch]);

  const tabs: Array<{ id: OperationalTab; label: string; count: number; highlight?: 'red' | 'amber' }> = [
    { id: 'all', label: 'All Active Field Assets', count: counts.all },
    { id: 'released-awaiting-install', label: 'Released Awaiting Install', count: counts.releasedAwaitingInstall },
    { id: 'expected-return', label: 'Expected to Return', count: counts.expectedReturn },
    { id: 'overdue-returns', label: 'Overdue Returns', count: counts.overdue, highlight: counts.overdue > 0 ? 'red' : undefined },
    { id: 'awaiting-security', label: 'Awaiting Security Entry', count: counts.awaitingSecurity, highlight: counts.awaitingSecurity > 0 ? 'amber' : undefined },
    { id: 'awaiting-stock', label: 'Awaiting Stock Confirm', count: counts.awaitingStock, highlight: counts.awaitingStock > 0 ? 'amber' : undefined },
    { id: 'installed-equipment', label: 'Installed Equipment', count: counts.installed },
    { id: 'faulty-maintenance', label: 'Faulty / Maintenance', count: counts.faultyMaint, highlight: counts.faultyMaint > 0 ? 'amber' : undefined },
  ];

  const isReturnsQueueTab = activeTab === 'awaiting-security' || activeTab === 'awaiting-stock';
  const isFaultyTab = activeTab === 'faulty-maintenance';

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
            Operational Custody Visibility
          </p>
          <h1 className="font-display mt-1 text-xl font-semibold text-slate-900">
            Outstanding, Overdue & Field Equipment Tracking
          </h1>
          <p className="mt-1 text-xs text-slate-600">
            Live tracking across released stock awaiting install, expected & overdue returns, intake verification queues, commissioned sites, and faulty/maintenance assets.
          </p>
        </div>

        <div className="flex flex-wrap items-center gap-2.5 shrink-0">
          <button
            type="button"
            onClick={handleSyncOverdue}
            disabled={syncingOverdue || overview?.migrationRequired}
            className="inline-flex items-center gap-1.5 rounded-lg bg-[#0F172A] px-3.5 py-2.5 text-xs font-medium text-white hover:bg-[#1E293B] disabled:opacity-60 whitespace-nowrap"
          >
            <BellRing className="h-3.5 w-3.5" />
            {syncingOverdue ? 'Syncing Alerts...' : 'Sync Overdue Alerts'}
          </button>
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

      {overview?.migrationRequired && (
        <div className="flex items-start gap-3 rounded-xl border border-amber-200 bg-amber-50 p-4 text-xs text-amber-900">
          <AlertTriangle className="mt-0.5 h-4 w-4 shrink-0 text-amber-700" />
          <div>
            <p className="font-semibold">Database Migration Required</p>
            <p className="mt-0.5 text-amber-800">
              Apply <span className="font-mono">supabase/migrations/005_equipment_returns_and_closeout.sql</span> to enable real-time outstanding and overdue asset tracking.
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

      {syncNotice && (
        <div className="flex items-start gap-2.5 rounded-lg border border-emerald-200 bg-emerald-50 p-3.5 text-xs text-emerald-800">
          <CheckCircle2 className="mt-0.5 h-4 w-4 shrink-0" />
          <span>{syncNotice}</span>
        </div>
      )}

      {/* Summary Strip */}
      <div className="grid grid-cols-2 gap-4 lg:grid-cols-4">
        <div className="rounded-xl border border-slate-200 bg-white p-4">
          <p className="text-xs text-slate-500">Released Awaiting Install</p>
          <p className="font-display mt-1 text-2xl font-semibold text-indigo-700 tabular-nums">
            {counts.releasedAwaitingInstall}
          </p>
        </div>
        <div className="rounded-xl border border-slate-200 bg-white p-4">
          <p className="text-xs text-slate-500">Overdue Returns</p>
          <p className={`font-display mt-1 text-2xl font-semibold tabular-nums ${counts.overdue > 0 ? 'text-red-700' : 'text-slate-900'}`}>
            {counts.overdue}
          </p>
        </div>
        <div className="rounded-xl border border-slate-200 bg-white p-4">
          <p className="text-xs text-slate-500">Return Verification Queue</p>
          <p className="font-display mt-1 text-2xl font-semibold text-amber-700 tabular-nums">
            {counts.awaitingSecurity + counts.awaitingStock}
          </p>
          <p className="mt-0.5 text-[11px] text-slate-500 tabular-nums">
            {counts.awaitingSecurity} Security · {counts.awaitingStock} Stock
          </p>
        </div>
        <div className="rounded-xl border border-slate-200 bg-white p-4">
          <p className="text-xs text-slate-500">Faulty & Under Maintenance</p>
          <p className="font-display mt-1 text-2xl font-semibold text-orange-700 tabular-nums">
            {counts.faultyMaint}
          </p>
        </div>
      </div>

      {/* 7 Operational Filters + Search */}
      <div className="space-y-3 rounded-xl border border-slate-200 bg-white p-4">
        <div className="flex flex-wrap gap-1.5">
          {tabs.map((tab) => {
            const active = activeTab === tab.id;
            return (
              <button
                key={tab.id}
                type="button"
                onClick={() => setActiveTab(tab.id)}
                className={`inline-flex items-center gap-1.5 rounded-lg px-3 py-1.5 text-xs font-medium transition-colors ${
                  active
                    ? 'bg-[#0F172A] text-white'
                    : 'bg-slate-100 text-slate-700 hover:bg-slate-200'
                }`}
              >
                <span>{tab.label}</span>
                <span
                  className={`rounded px-1.5 py-0.5 font-mono text-[10px] tabular-nums ${
                    active
                      ? 'bg-white/20 text-white'
                      : tab.highlight === 'red'
                        ? 'bg-red-100 text-red-800'
                        : tab.highlight === 'amber'
                          ? 'bg-amber-100 text-amber-800'
                          : 'bg-white text-slate-600'
                  }`}
                >
                  {tab.count}
                </span>
              </button>
            );
          })}
        </div>

        <div className="flex flex-wrap items-center justify-between gap-3 border-t border-slate-100 pt-3">
          <div className="relative">
            <Search className="pointer-events-none absolute top-1/2 left-2.5 h-3.5 w-3.5 -translate-y-1/2 text-slate-400" />
            <input
              type="search"
              value={searchTerm}
              onChange={(e) => setSearchTerm(e.target.value)}
              placeholder="Filter by Asset ID, serial, client, request..."
              className="w-72 max-w-full rounded-lg border border-slate-200 py-1.5 pr-3 pl-8 text-xs text-slate-800 placeholder:text-slate-400 focus:border-blue-600 focus:outline-none"
            />
          </div>

          {onNavigate && (
            <div className="flex items-center gap-3 text-xs">
              <button
                type="button"
                onClick={() => onNavigate('returns')}
                className="inline-flex items-center gap-1 font-medium text-blue-700 hover:text-blue-800"
              >
                Open Returns Workflow
                <ArrowRight className="h-3.5 w-3.5" />
              </button>
              {currentUser.role === 'Technician' && (
                <button
                  type="button"
                  onClick={() => onNavigate('installations')}
                  className="inline-flex items-center gap-1 font-medium text-blue-700 hover:text-blue-800"
                >
                  Open Installations
                  <ArrowRight className="h-3.5 w-3.5" />
                </button>
              )}
            </div>
          )}
        </div>
      </div>

      {/* View Content */}
      {isReturnsQueueTab ? (
        <div className="overflow-hidden rounded-xl border border-slate-200 bg-white">
          <div className="overflow-x-auto">
            <table className="w-full text-left text-xs">
              <thead>
                <tr className="border-b border-slate-200 bg-slate-50 text-slate-500">
                  <th className="px-4 py-3 font-medium">Return Ref</th>
                  <th className="px-4 py-3 font-medium">Request & Gate Pass</th>
                  <th className="px-4 py-3 font-medium">Client & Site</th>
                  <th className="px-4 py-3 font-medium">Returner</th>
                  <th className="px-4 py-3 font-medium">Initiated</th>
                  <th className="px-4 py-3 text-right font-medium">Action</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-100">
                {loading ? (
                  <tr>
                    <td colSpan={6} className="px-4 py-10 text-center text-slate-500">
                      Loading return queue...
                    </td>
                  </tr>
                ) : filteredPendingReturns.length === 0 ? (
                  <tr>
                    <td colSpan={6} className="px-4 py-10 text-center text-slate-500">
                      No returns currently in this queue.
                    </td>
                  </tr>
                ) : (
                  filteredPendingReturns.map((ret) => (
                    <tr key={ret.id} className="hover:bg-slate-50/70">
                      <td className="px-4 py-3 font-mono font-semibold text-slate-900">{ret.return_ref}</td>
                      <td className="px-4 py-3">
                        <p className="font-mono text-slate-800">{ret.request_ref}</p>
                        <p className="font-mono text-[11px] text-slate-500">{ret.gate_pass_number}</p>
                      </td>
                      <td className="px-4 py-3">
                        <p className="font-medium text-slate-900">{ret.client_or_recipient}</p>
                        <p className="text-[11px] text-slate-500">{ret.deployment_site}</p>
                      </td>
                      <td className="px-4 py-3 text-slate-700">{ret.returner_name}</td>
                      <td className="px-4 py-3 font-mono text-[11px] text-slate-500 tabular-nums">
                        {formatDateTime(ret.initiated_at)}
                      </td>
                      <td className="px-4 py-3 text-right">
                        {onNavigate && (
                          <button
                            type="button"
                            onClick={() => onNavigate('returns')}
                            className="inline-flex items-center gap-1 rounded-md border border-slate-200 bg-white px-2.5 py-1 text-[11px] font-medium text-blue-700 hover:bg-slate-50"
                          >
                            <ShieldCheck className="h-3.5 w-3.5" />
                            Process in Returns
                          </button>
                        )}
                      </td>
                    </tr>
                  ))
                )}
              </tbody>
            </table>
          </div>
        </div>
      ) : isFaultyTab ? (
        <div className="overflow-hidden rounded-xl border border-slate-200 bg-white">
          <div className="overflow-x-auto">
            <table className="w-full text-left text-xs">
              <thead>
                <tr className="border-b border-slate-200 bg-slate-50 text-slate-500">
                  <th className="px-4 py-3 font-medium">Asset ID</th>
                  <th className="px-4 py-3 font-medium">Equipment & Serials</th>
                  <th className="px-4 py-3 font-medium">Status & Condition</th>
                  <th className="px-4 py-3 font-medium">Storage Location</th>
                  <th className="px-4 py-3 font-medium">Maint / Faulty Qty</th>
                  <th className="px-4 py-3 text-right font-medium">Passport</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-100">
                {loading ? (
                  <tr>
                    <td colSpan={6} className="px-4 py-10 text-center text-slate-500">
                      Loading faulty and maintenance equipment...
                    </td>
                  </tr>
                ) : filteredFaultyMaintenance.length === 0 ? (
                  <tr>
                    <td colSpan={6} className="px-4 py-10 text-center text-slate-500">
                      No faulty or maintenance equipment recorded.
                    </td>
                  </tr>
                ) : (
                  filteredFaultyMaintenance.map((item) => (
                    <tr key={item.id} className="hover:bg-slate-50/70">
                      <td className="px-4 py-3 font-mono font-semibold text-slate-900">{item.asset_id}</td>
                      <td className="px-4 py-3">
                        <p className="font-medium text-slate-900">{item.equipment_name}</p>
                        <p className="font-mono text-[11px] text-slate-500">
                          {item.manufacturer} {item.model}
                          {item.kit_serial_number ? ` · Kit: ${item.kit_serial_number}` : ''}
                        </p>
                      </td>
                      <td className="px-4 py-3">
                        <span
                          className={`inline-flex items-center gap-1 rounded-md border px-2 py-0.5 text-[11px] font-medium ${
                            item.status === 'Faulty' || item.faulty_quantity > 0
                              ? 'border-red-200 bg-red-50 text-red-700'
                              : 'border-orange-200 bg-orange-50 text-orange-800'
                          }`}
                        >
                          <Wrench className="h-3 w-3" />
                          {item.status} · {item.condition}
                        </span>
                      </td>
                      <td className="px-4 py-3 text-slate-700">{item.current_location}</td>
                      <td className="px-4 py-3 font-mono tabular-nums text-slate-800">
                        Maint: {item.under_maintenance_quantity} · Faulty: {item.faulty_quantity}
                      </td>
                      <td className="px-4 py-3 text-right">
                        {canOpenPassport && onOpenPassport && (
                          <button
                            type="button"
                            onClick={() => onOpenPassport(item.id)}
                            className="inline-flex items-center gap-1 rounded-md border border-slate-200 bg-white px-2.5 py-1 text-[11px] font-medium text-slate-700 hover:bg-slate-50"
                          >
                            <History className="h-3.5 w-3.5" />
                            Passport
                          </button>
                        )}
                      </td>
                    </tr>
                  ))
                )}
              </tbody>
            </table>
          </div>
        </div>
      ) : (
        <div className="overflow-hidden rounded-xl border border-slate-200 bg-white">
          <div className="overflow-x-auto">
            <table className="w-full text-left text-xs">
              <thead>
                <tr className="border-b border-slate-200 bg-slate-50 text-slate-500">
                  <th className="px-4 py-3 font-medium">Asset & Serials</th>
                  <th className="px-4 py-3 font-medium">Request & Gate Pass</th>
                  <th className="px-4 py-3 font-medium">Custodian / Site</th>
                  <th className="px-4 py-3 font-medium">Return Due</th>
                  <th className="px-4 py-3 font-medium">Lifecycle Quantities</th>
                  <th className="px-4 py-3 text-right font-medium">Passport</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-100">
                {loading ? (
                  <tr>
                    <td colSpan={6} className="px-4 py-10 text-center text-slate-500">
                      Loading outstanding field equipment...
                    </td>
                  </tr>
                ) : filteredAllocations.length === 0 ? (
                  <tr>
                    <td colSpan={6} className="px-4 py-10 text-center text-slate-500">
                      No equipment records match this operational view.
                    </td>
                  </tr>
                ) : (
                  filteredAllocations.map((a) => (
                    <tr key={a.allocation_id} className="hover:bg-slate-50/70">
                      <td className="px-4 py-3">
                        <p className="font-mono font-semibold text-slate-900">{a.asset_id}</p>
                        <p className="font-medium text-slate-800">{a.equipment_name}</p>
                        {(a.kit_serial_number || a.ut_id || a.router_serial_number) && (
                          <p className="font-mono text-[11px] text-slate-500">
                            {[
                              a.kit_serial_number ? `Kit:${a.kit_serial_number}` : '',
                              a.ut_id ? `UT:${a.ut_id}` : '',
                              a.router_serial_number ? `Rtr:${a.router_serial_number}` : '',
                            ]
                              .filter(Boolean)
                              .join(' · ')}
                          </p>
                        )}
                      </td>
                      <td className="px-4 py-3">
                        <p className="font-mono font-medium text-slate-900">{a.request_ref}</p>
                        <p className="font-mono text-[11px] text-slate-500">{a.gate_pass_number}</p>
                        <p className="text-[11px] text-slate-500">
                          {a.purpose} · {a.commercial_status}
                        </p>
                      </td>
                      <td className="px-4 py-3">
                        <p className="font-medium text-slate-900">{a.client_or_recipient}</p>
                        <p className="text-[11px] text-slate-600">
                          {a.deployment_location || 'Returned to Warehouse'}
                        </p>
                        <p className="text-[11px] text-slate-500">
                          Custodian: {a.requester_name} ({a.department_code})
                        </p>
                      </td>
                      <td className="px-4 py-3">
                        {a.is_overdue ? (
                          <span className="inline-flex items-center gap-1 rounded-md border border-red-200 bg-red-50 px-2 py-0.5 font-mono text-[11px] font-semibold text-red-700">
                            <AlertTriangle className="h-3 w-3" />
                            OVERDUE ({a.expected_return_date})
                          </span>
                        ) : a.is_return_expected ? (
                          <span className="inline-flex items-center rounded-md border border-amber-200 bg-amber-50 px-2 py-0.5 font-mono text-[11px] font-medium text-amber-800">
                            Due {a.expected_return_date}
                          </span>
                        ) : a.is_permanent_deployment ? (
                          <span className="inline-flex items-center gap-1 rounded-md border border-cyan-200 bg-cyan-50 px-2 py-0.5 text-[11px] font-medium text-cyan-800">
                            <Cpu className="h-3 w-3" />
                            Permanent Install
                          </span>
                        ) : (
                          <span className="font-mono text-[11px] text-slate-500">
                            {a.expected_return_date || 'N/A'}
                          </span>
                        )}
                      </td>
                      <td className="px-4 py-3 font-mono text-[11px] text-slate-700 tabular-nums">
                        <p>Rel: {a.released_outstanding_qty} · Inst: {a.installed_active_qty}</p>
                        <p className="text-slate-500">
                          PendRet: {a.pending_return_released_qty + a.pending_return_installed_qty} · Ret: {a.returned_total_qty}
                        </p>
                      </td>
                      <td className="px-4 py-3 text-right">
                        {canOpenPassport && onOpenPassport && (
                          <button
                            type="button"
                            onClick={() => onOpenPassport(a.equipment_item_id)}
                            className="inline-flex items-center gap-1 rounded-md border border-slate-200 bg-white px-2.5 py-1 text-[11px] font-medium text-slate-700 hover:bg-slate-50"
                          >
                            <History className="h-3.5 w-3.5" />
                            Passport
                          </button>
                        )}
                      </td>
                    </tr>
                  ))
                )}
              </tbody>
            </table>
          </div>
        </div>
      )}
    </motion.div>
  );
};
