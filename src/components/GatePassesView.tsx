import React, { useCallback, useEffect, useState } from 'react';
import { motion } from 'motion/react';
import {
  AlertTriangle,
  Check,
  ClipboardCopy,
  Database,
  FileCheck2,
  Printer,
  QrCode,
  RefreshCw,
  Search,
  ShieldCheck,
  Truck,
} from 'lucide-react';
import { tcemsApi } from '../lib/api';
import { formatDateTime } from '../lib/roles';
import { DigitalGatePassModal } from './DigitalGatePassModal';
import { SecurityExitModal } from './SecurityExitModal';
import type { DigitalGatePass, Employee, GatePassStatus } from '../types/tcems';

interface GatePassesViewProps {
  token: string;
  currentUser: Employee;
}

export const GatePassesView: React.FC<GatePassesViewProps> = ({ token, currentUser }) => {
  const isSecurityOfficer = currentUser.role === 'Security Officer';

  const [loading, setLoading] = useState(true);
  const [migrationRequired, setMigrationRequired] = useState(false);
  const [gatePasses, setGatePasses] = useState<DigitalGatePass[]>([]);
  const [statusFilter, setStatusFilter] = useState<'ALL' | GatePassStatus>(
    isSecurityOfficer ? 'Active' : 'ALL'
  );
  const [search, setSearch] = useState('');
  const [qrLookupInput, setQrLookupInput] = useState('');
  const [lookupLoading, setLookupLoading] = useState(false);

  const [errorMsg, setErrorMsg] = useState<string | null>(null);
  const [successMsg, setSuccessMsg] = useState<string | null>(null);
  const [copiedMigration, setCopiedMigration] = useState(false);

  const [previewPass, setPreviewPass] = useState<DigitalGatePass | null>(null);
  const [exitTargetPass, setExitTargetPass] = useState<DigitalGatePass | null>(null);

  const loadGatePasses = useCallback(async () => {
    setLoading(true);
    setErrorMsg(null);
    try {
      const res = await tcemsApi.getGatePasses(token, {
        status: statusFilter,
        search: search.trim() || undefined,
      });
      setMigrationRequired(Boolean(res.migrationRequired));
      setGatePasses(res.gatePasses || []);
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : 'Unable to load digital gate passes.');
    } finally {
      setLoading(false);
    }
  }, [token, statusFilter, search]);

  useEffect(() => {
    loadGatePasses();
  }, [loadGatePasses]);

  const handleCopyMigration004 = async () => {
    try {
      const sql = await tcemsApi.getMigrationSql('004_equipment_requests_and_gate_pass.sql');
      await navigator.clipboard.writeText(sql);
      setCopiedMigration(true);
      setTimeout(() => setCopiedMigration(false), 2000);
    } catch {
      setErrorMsg('Unable to copy migration SQL automatically. View supabase/migrations/004_equipment_requests_and_gate_pass.sql.');
    }
  };

  const handleQrLookup = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!qrLookupInput.trim()) return;
    setErrorMsg(null);
    setSuccessMsg(null);
    setLookupLoading(true);
    try {
      const res = await tcemsApi.lookupGatePassByQrToken(token, qrLookupInput.trim());
      setPreviewPass(res.gatePass);
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : 'Gate pass lookup failed.');
    } finally {
      setLookupLoading(false);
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
              Run <span className="font-mono text-xs text-slate-900">supabase/migrations/004_equipment_requests_and_gate_pass.sql</span> in your Supabase SQL Editor to enable Digital Gate Passes and Security Exit Verification.
            </p>
            <div className="flex flex-wrap gap-3 pt-1">
              <button
                type="button"
                onClick={handleCopyMigration004}
                className="inline-flex items-center gap-2 rounded-lg bg-[#0F172A] px-4 py-2 text-xs font-medium text-white hover:bg-[#1E293B]"
              >
                {copiedMigration ? <Check className="h-3.5 w-3.5 text-emerald-400" /> : <ClipboardCopy className="h-3.5 w-3.5" />}
                {copiedMigration ? 'Copied Migration 004' : 'Copy 004_equipment_requests_and_gate_pass.sql'}
              </button>
              <button
                type="button"
                onClick={loadGatePasses}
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

  const activeCount = gatePasses.filter((g) => g.status === 'Active').length;
  const usedCount = gatePasses.filter((g) => g.status === 'Used').length;

  return (
    <motion.div
      initial={{ opacity: 0, y: 6 }}
      animate={{ opacity: 1, y: 0 }}
      transition={{ duration: 0.25, ease: [0.16, 1, 0.3, 1] }}
      className="space-y-6"
    >
      <div className="flex flex-col gap-4 lg:flex-row lg:items-center lg:justify-between">
        <div>
          <h1 className="font-display text-2xl font-semibold tracking-tight text-slate-900">
            {isSecurityOfficer ? 'Security Gate Exit Verification Queue' : 'Digital Gate Passes & Exit Records'}
          </h1>
          <p className="mt-1 text-sm text-slate-600">
            {isSecurityOfficer
              ? 'Verify collector identity, vehicle registration, physical equipment counts, and serial numbers before releasing reserved stock.'
              : 'Inspect issued Digital Gate Passes, download printable PDF copies, and track Security gate exit confirmations.'}
          </p>
        </div>

        <button
          type="button"
          onClick={loadGatePasses}
          className="inline-flex items-center gap-2 self-start rounded-lg border border-slate-200 bg-white px-3.5 py-2 text-xs font-medium text-slate-700 hover:bg-slate-50"
        >
          <RefreshCw className={`h-3.5 w-3.5 ${loading ? 'animate-spin' : ''}`} />
          Refresh Gate Queue
        </button>
      </div>

      {errorMsg && (
        <div className="flex items-start gap-2 rounded-lg border border-red-200 bg-red-50 p-3.5 text-xs text-red-800">
          <AlertTriangle className="mt-0.5 h-4 w-4 shrink-0 text-red-600" />
          <span>{errorMsg}</span>
        </div>
      )}

      {successMsg && (
        <div className="flex items-start gap-2 rounded-lg border border-emerald-200 bg-emerald-50 p-3.5 text-xs text-emerald-800">
          <Check className="mt-0.5 h-4 w-4 shrink-0 text-emerald-600" />
          <span>{successMsg}</span>
        </div>
      )}

      {/* Authenticated QR Token / Gate Pass Number Verification Bar */}
      <form
        onSubmit={handleQrLookup}
        className="flex flex-col gap-3 rounded-xl border border-slate-200 bg-white p-4 sm:flex-row sm:items-center"
      >
        <div className="flex items-center gap-2.5 text-xs font-medium text-slate-700 shrink-0">
          <QrCode className="h-4 w-4 text-blue-700" />
          <span>Authenticated QR / Gate Pass Lookup</span>
        </div>
        <input
          type="text"
          value={qrLookupInput}
          onChange={(e) => setQrLookupInput(e.target.value)}
          placeholder="Paste scanned QR token (TCEMS-GP:...) or Gate Pass # (TC-GP-000001)"
          className="h-10 flex-1 rounded-lg border border-slate-200 px-3 font-mono text-xs text-slate-900 focus:border-blue-500 focus:outline-none"
        />
        <button
          type="submit"
          disabled={lookupLoading || !qrLookupInput.trim()}
          className="inline-flex h-10 items-center justify-center gap-2 rounded-lg bg-[#0F172A] px-4 text-xs font-medium text-white hover:bg-[#1E293B] disabled:opacity-50 whitespace-nowrap"
        >
          <ShieldCheck className="h-3.5 w-3.5" />
          {lookupLoading ? 'Verifying...' : 'Verify Gate Pass'}
        </button>
      </form>

      {/* Filters */}
      <div className="flex flex-col gap-3 rounded-xl border border-slate-200 bg-white p-4 sm:flex-row sm:items-center sm:justify-between">
        <div className="flex flex-wrap items-center gap-1 rounded-lg bg-slate-100 p-1">
          {(['ALL', 'Active', 'Used', 'Voided'] as const).map((status) => (
            <button
              key={status}
              type="button"
              onClick={() => setStatusFilter(status)}
              className={`rounded-md px-3 py-1.5 text-xs font-medium transition-colors whitespace-nowrap ${
                statusFilter === status
                  ? 'bg-white text-slate-900 shadow-xs'
                  : 'text-slate-600 hover:text-slate-900'
              }`}
            >
              {status === 'ALL' ? 'All Gate Passes' : status === 'Active' ? `Awaiting Exit (${activeCount})` : status === 'Used' ? `Released (${usedCount})` : 'Voided'}
            </button>
          ))}
        </div>

        <div className="relative w-full sm:max-w-xs">
          <Search className="pointer-events-none absolute top-1/2 left-3 h-3.5 w-3.5 -translate-y-1/2 text-slate-400" />
          <input
            type="text"
            value={search}
            onChange={(e) => setSearch(e.target.value)}
            placeholder="Search GP #, Req #, client, site..."
            className="h-9 w-full rounded-lg border border-slate-200 pr-3 pl-8 text-xs text-slate-900 focus:border-blue-500 focus:outline-none"
          />
        </div>
      </div>

      {/* Gate Passes Table */}
      <div className="overflow-hidden rounded-xl border border-slate-200 bg-white">
        <div className="overflow-x-auto">
          <table className="w-full text-left text-xs">
            <thead>
              <tr className="border-b border-slate-200 bg-slate-50/70 text-slate-500">
                <th className="px-4 py-3 font-medium">Gate Pass / Request</th>
                <th className="px-4 py-3 font-medium">Requester & Dept</th>
                <th className="px-4 py-3 font-medium">Client & Destination</th>
                <th className="px-4 py-3 font-medium">Status</th>
                <th className="px-4 py-3 font-medium">Exit Verification</th>
                <th className="px-4 py-3 text-right font-medium">Actions</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-slate-100">
              {loading ? (
                Array.from({ length: 4 }).map((_, i) => (
                  <tr key={i}>
                    <td colSpan={6} className="px-4 py-4">
                      <div className="h-5 w-full animate-pulse rounded bg-slate-100" />
                    </td>
                  </tr>
                ))
              ) : gatePasses.length === 0 ? (
                <tr>
                  <td colSpan={6} className="px-4 py-10 text-center text-slate-500">
                    No Digital Gate Passes match the selected filter. Gate passes are automatically generated after Managing Director approval.
                  </td>
                </tr>
              ) : (
                gatePasses.map((gp) => (
                  <tr key={gp.id} className="hover:bg-slate-50/70">
                    <td className="px-4 py-3">
                      <p className="font-mono font-semibold text-slate-900 tabular-nums">{gp.gate_pass_number}</p>
                      <p className="font-mono text-[11px] text-slate-500 tabular-nums">{gp.request_ref}</p>
                    </td>
                    <td className="px-4 py-3">
                      <p className="font-medium text-slate-900">{gp.requester_name}</p>
                      <p className="text-[11px] text-slate-500">
                        {gp.department_name} ({gp.department_code})
                      </p>
                    </td>
                    <td className="px-4 py-3">
                      <p className="font-medium text-slate-900">{gp.client_or_recipient}</p>
                      <p className="text-[11px] text-slate-500">{gp.delivery_site}</p>
                    </td>
                    <td className="px-4 py-3">
                      <span
                        className={`font-semibold ${
                          gp.status === 'Active'
                            ? 'text-blue-700'
                            : gp.status === 'Used'
                              ? 'text-emerald-700'
                              : 'text-red-700'
                        }`}
                      >
                        {gp.status === 'Active'
                          ? 'Active · Awaiting Gate Exit'
                          : gp.status === 'Used'
                            ? 'Used · Released'
                            : 'Voided'}
                      </span>
                      <p className="mt-0.5 font-mono text-[10px] text-slate-500 tabular-nums">
                        Issued {formatDateTime(gp.issued_at)}
                      </p>
                    </td>
                    <td className="px-4 py-3">
                      {gp.verification ? (
                        <div className="space-y-0.5">
                          <p className="font-medium text-slate-900">
                            {gp.verification.collector_name} ·{' '}
                            <span className="font-mono">{gp.verification.vehicle_registration}</span>
                          </p>
                          <p className="font-mono text-[11px] text-slate-500 tabular-nums">
                            {formatDateTime(gp.verification.exited_at)}
                          </p>
                        </div>
                      ) : gp.status === 'Active' ? (
                        <span className="text-slate-500">
                          {(gp.allocations || []).reduce((sum, a) => sum + a.allocated_quantity, 0)} unit(s) ready at bay
                        </span>
                      ) : (
                        <span className="text-slate-400">—</span>
                      )}
                    </td>
                    <td className="px-4 py-3 text-right">
                      <div className="flex items-center justify-end gap-2">
                        <button
                          type="button"
                          onClick={() => setPreviewPass(gp)}
                          className="inline-flex items-center gap-1 rounded-md border border-slate-200 bg-white px-2.5 py-1.5 text-xs font-medium text-slate-700 hover:bg-slate-50 whitespace-nowrap"
                        >
                          <Printer className="h-3.5 w-3.5" />
                          Pass / PDF
                        </button>
                        {isSecurityOfficer && gp.status === 'Active' && gp.requester_id !== currentUser.id && (
                          <button
                            type="button"
                            onClick={() => setExitTargetPass(gp)}
                            className="inline-flex items-center gap-1 rounded-md bg-emerald-700 px-2.5 py-1.5 text-xs font-medium text-white hover:bg-emerald-800 whitespace-nowrap"
                          >
                            <Truck className="h-3.5 w-3.5" />
                            Verify Exit
                          </button>
                        )}
                      </div>
                    </td>
                  </tr>
                ))
              )}
            </tbody>
          </table>
        </div>
      </div>

      {previewPass && (
        <DigitalGatePassModal gatePass={previewPass} onClose={() => setPreviewPass(null)} />
      )}

      {exitTargetPass && (
        <SecurityExitModal
          token={token}
          gatePass={exitTargetPass}
          onClose={() => setExitTargetPass(null)}
          onCompleted={async () => {
            setSuccessMsg(
              `Gate Pass ${exitTargetPass.gate_pass_number} cleared. Reserved stock transitioned to Released.`
            );
            await loadGatePasses();
          }}
        />
      )}
    </motion.div>
  );
};
