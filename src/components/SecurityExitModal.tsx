import React, { useState } from 'react';
import { AlertTriangle, CheckCircle2, ShieldCheck, Truck, X } from 'lucide-react';
import { tcemsApi } from '../lib/api';
import { formatDateTime } from '../lib/roles';
import type { DigitalGatePass } from '../types/tcems';

interface SecurityExitModalProps {
  token: string;
  gatePass: DigitalGatePass;
  onClose: () => void;
  onCompleted: () => Promise<void>;
}

export const SecurityExitModal: React.FC<SecurityExitModalProps> = ({
  token,
  gatePass,
  onClose,
  onCompleted,
}) => {
  const allocations = gatePass.allocations || [];

  const [collectorName, setCollectorName] = useState('');
  const [collectorIdNumber, setCollectorIdNumber] = useState('');
  const [vehicleRegistration, setVehicleRegistration] = useState('');
  const [notes, setNotes] = useState('');
  const [collectorConfirmed, setCollectorConfirmed] = useState(false);
  const [securityConfirmed, setSecurityConfirmed] = useState(false);

  const [checks, setChecks] = useState<
    Record<string, { verified_quantity: number; physical_verified: boolean; serial_verified: boolean }>
  >(() => {
    const initial: Record<string, { verified_quantity: number; physical_verified: boolean; serial_verified: boolean }> = {};
    for (const a of allocations) {
      initial[a.id] = {
        verified_quantity: a.allocated_quantity,
        physical_verified: false,
        serial_verified: a.tracking_mode === 'quantity',
      };
    }
    return initial;
  });

  const [submitting, setSubmitting] = useState(false);
  const [errorMsg, setErrorMsg] = useState<string | null>(null);

  const allItemsChecked =
    allocations.length > 0 &&
    allocations.every((a) => {
      const c = checks[a.id];
      return (
        c &&
        c.physical_verified &&
        (a.tracking_mode !== 'serialized' || c.serial_verified) &&
        Number(c.verified_quantity) === a.allocated_quantity
      );
    });

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    setErrorMsg(null);

    if (!allItemsChecked) {
      setErrorMsg('Confirm physical equipment count and serial verification for every allocated item.');
      return;
    }
    if (!collectorConfirmed || !securityConfirmed) {
      setErrorMsg('Both Collector Confirmation and Security Officer Confirmation are required.');
      return;
    }

    setSubmitting(true);
    try {
      await tcemsApi.verifyGatePassExit(token, gatePass.id, {
        collector_name: collectorName,
        collector_id_number: collectorIdNumber,
        vehicle_registration: vehicleRegistration,
        verified_allocations: allocations.map((a) => ({
          allocation_id: a.id,
          verified_quantity: Number(checks[a.id]?.verified_quantity ?? 0),
          physical_verified: Boolean(checks[a.id]?.physical_verified),
          serial_verified: Boolean(checks[a.id]?.serial_verified),
        })),
        collector_confirmed: collectorConfirmed,
        security_confirmed: securityConfirmed,
        notes,
      });
      await onCompleted();
      onClose();
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : 'Unable to confirm gate exit release.');
    } finally {
      setSubmitting(false);
    }
  };

  return (
    <div
      className="fixed inset-0 z-50 flex items-center justify-center bg-[#060B18]/75 p-4 backdrop-blur-xs"
      role="dialog"
      aria-modal="true"
      aria-labelledby="security-exit-title"
    >
      <div className="flex max-h-[92vh] w-full max-w-3xl flex-col overflow-hidden rounded-xl border border-slate-200 bg-white shadow-2xl">
        <div className="flex items-center justify-between border-b border-slate-200 bg-[#080E1F] px-6 py-4 text-white">
          <div className="flex items-center gap-3">
            <Truck className="h-5 w-5 text-blue-400" />
            <div>
              <h2 id="security-exit-title" className="font-display text-base font-semibold">
                Security Exit Verification · {gatePass.gate_pass_number}
              </h2>
              <p className="text-xs text-slate-300">
                {gatePass.request_ref} · {gatePass.client_or_recipient} → {gatePass.delivery_site}
              </p>
            </div>
          </div>
          <button
            type="button"
            onClick={onClose}
            className="rounded-lg p-1.5 text-slate-300 hover:bg-white/10 hover:text-white"
            aria-label="Close security exit verification"
          >
            <X className="h-5 w-5" />
          </button>
        </div>

        <form onSubmit={handleSubmit} className="flex-1 space-y-5 overflow-y-auto p-6 text-sm">
          {errorMsg && (
            <div className="flex items-start gap-2 rounded-lg border border-red-200 bg-red-50 p-3 text-xs text-red-800">
              <AlertTriangle className="mt-0.5 h-4 w-4 shrink-0 text-red-600" />
              <span>{errorMsg}</span>
            </div>
          )}

          {/* Approval Pre-Check Summary */}
          <div className="grid grid-cols-1 gap-3 rounded-lg border border-emerald-200 bg-emerald-50/70 p-3.5 text-xs text-emerald-950 sm:grid-cols-3">
            <div>
              <p className="text-emerald-800">Stock Verified</p>
              <p className="font-semibold">{gatePass.stock_verified_by_name}</p>
              <p className="font-mono text-[11px]">{formatDateTime(gatePass.stock_verified_at)}</p>
            </div>
            <div>
              <p className="text-emerald-800">Finance Approved</p>
              <p className="font-semibold">{gatePass.finance_approved_by_name}</p>
              <p className="font-mono text-[11px]">{formatDateTime(gatePass.finance_approved_at)}</p>
            </div>
            <div>
              <p className="text-emerald-800">MD Approved</p>
              <p className="font-semibold">{gatePass.md_approved_by_name}</p>
              <p className="font-mono text-[11px]">{formatDateTime(gatePass.md_approved_at)}</p>
            </div>
          </div>

          {/* Collector & Vehicle Details */}
          <div className="grid grid-cols-1 gap-4 sm:grid-cols-3">
            <div>
              <label className="mb-1 block text-xs font-medium text-slate-700">
                Collector Full Name *
              </label>
              <input
                type="text"
                required
                value={collectorName}
                onChange={(e) => setCollectorName(e.target.value)}
                placeholder="e.g. Samuel Ochieng"
                className="h-10 w-full rounded-lg border border-slate-200 px-3 text-xs text-slate-900 focus:border-blue-500 focus:outline-none"
              />
            </div>
            <div>
              <label className="mb-1 block text-xs font-medium text-slate-700">
                Employee or ID Number *
              </label>
              <input
                type="text"
                required
                value={collectorIdNumber}
                onChange={(e) => setCollectorIdNumber(e.target.value)}
                placeholder="e.g. EMP-FLD-441"
                className="h-10 w-full rounded-lg border border-slate-200 px-3 font-mono text-xs text-slate-900 focus:border-blue-500 focus:outline-none"
              />
            </div>
            <div>
              <label className="mb-1 block text-xs font-medium text-slate-700">
                Vehicle Registration *
              </label>
              <input
                type="text"
                required
                value={vehicleRegistration}
                onChange={(e) => setVehicleRegistration(e.target.value)}
                placeholder="e.g. KDK 842Z"
                className="h-10 w-full rounded-lg border border-slate-200 px-3 font-mono text-xs text-slate-900 uppercase focus:border-blue-500 focus:outline-none"
              />
            </div>
          </div>

          {/* Physical Equipment Count & Serial Checklist */}
          <div>
            <h3 className="font-display text-xs font-semibold tracking-wide text-slate-600 uppercase">
              Physical Count & Serial Inspection ({allocations.length} allocation line{allocations.length === 1 ? '' : 's'})
            </h3>
            <div className="mt-2.5 divide-y divide-slate-200 rounded-lg border border-slate-200">
              {allocations.map((alloc) => {
                const state = checks[alloc.id];
                return (
                  <div key={alloc.id} className="space-y-2.5 p-3.5 text-xs">
                    <div className="flex flex-wrap items-center justify-between gap-2">
                      <div>
                        <span className="font-mono font-semibold text-slate-900">{alloc.asset_id}</span>
                        <span className="mx-2 text-slate-300">·</span>
                        <span className="font-medium text-slate-800">{alloc.equipment_name}</span>
                      </div>
                      <span className="font-mono text-slate-600 tabular-nums">
                        Expected Qty: <strong>{alloc.allocated_quantity}</strong>
                      </span>
                    </div>

                    {alloc.tracking_mode === 'serialized' && (
                      <div className="flex flex-wrap gap-3 rounded-md bg-slate-50 px-3 py-2 font-mono text-[11px] text-slate-700">
                        {alloc.kit_serial_number && <span>Kit: {alloc.kit_serial_number}</span>}
                        {alloc.ut_id && <span>UT ID: {alloc.ut_id}</span>}
                        {alloc.router_serial_number && <span>Router: {alloc.router_serial_number}</span>}
                      </div>
                    )}

                    <div className="flex flex-wrap items-center gap-4 pt-1">
                      <label className="inline-flex items-center gap-1.5 text-slate-700">
                        <span>Counted Qty:</span>
                        <input
                          type="number"
                          min={1}
                          value={state?.verified_quantity ?? 1}
                          onChange={(e) =>
                            setChecks((prev) => ({
                              ...prev,
                              [alloc.id]: {
                                ...prev[alloc.id],
                                verified_quantity: Number(e.target.value),
                              },
                            }))
                          }
                          className="h-8 w-20 rounded border border-slate-200 px-2 font-mono text-xs tabular-nums"
                        />
                      </label>

                      <label className="inline-flex cursor-pointer items-center gap-2 text-slate-800">
                        <input
                          type="checkbox"
                          checked={Boolean(state?.physical_verified)}
                          onChange={(e) =>
                            setChecks((prev) => ({
                              ...prev,
                              [alloc.id]: {
                                ...prev[alloc.id],
                                physical_verified: e.target.checked,
                              },
                            }))
                          }
                          className="h-4 w-4 rounded border-slate-300 text-blue-600"
                        />
                        <span>Physical equipment count verified</span>
                      </label>

                      {alloc.tracking_mode === 'serialized' && (
                        <label className="inline-flex cursor-pointer items-center gap-2 text-slate-800">
                          <input
                            type="checkbox"
                            checked={Boolean(state?.serial_verified)}
                            onChange={(e) =>
                              setChecks((prev) => ({
                                ...prev,
                                [alloc.id]: {
                                  ...prev[alloc.id],
                                  serial_verified: e.target.checked,
                                },
                              }))
                            }
                            className="h-4 w-4 rounded border-slate-300 text-blue-600"
                          />
                          <span>Serial numbers matched</span>
                        </label>
                      )}
                    </div>
                  </div>
                );
              })}
            </div>
          </div>

          <div>
            <label className="mb-1 block text-xs font-medium text-slate-700">
              Gate Inspection Notes (Optional)
            </label>
            <textarea
              rows={2}
              value={notes}
              onChange={(e) => setNotes(e.target.value)}
              placeholder="Seal condition, loading bay notes, or handover remarks"
              className="w-full rounded-lg border border-slate-200 p-2.5 text-xs text-slate-900 focus:border-blue-500 focus:outline-none"
            />
          </div>

          {/* Dual Physical Sign-Off Confirmations */}
          <div className="space-y-2.5 rounded-lg border border-slate-200 bg-slate-50 p-4 text-xs">
            <label className="flex cursor-pointer items-start gap-2.5">
              <input
                type="checkbox"
                checked={collectorConfirmed}
                onChange={(e) => setCollectorConfirmed(e.target.checked)}
                className="mt-0.5 h-4 w-4 rounded border-slate-300 text-blue-600"
              />
              <span className="text-slate-800">
                <strong>Collector Confirmation:</strong> I confirm that the equipment listed above has been counted, inspected, and received in good order.
              </span>
            </label>
            <label className="flex cursor-pointer items-start gap-2.5">
              <input
                type="checkbox"
                checked={securityConfirmed}
                onChange={(e) => setSecurityConfirmed(e.target.checked)}
                className="mt-0.5 h-4 w-4 rounded border-slate-300 text-blue-600"
              />
              <span className="text-slate-800">
                <strong>Security Officer Confirmation:</strong> All approvals are verified, physical items & serials match Gate Pass {gatePass.gate_pass_number}, and exit timestamp will be stamped automatically upon release.
              </span>
            </label>
          </div>

          <div className="flex items-center justify-end gap-3 border-t border-slate-100 pt-4">
            <button
              type="button"
              onClick={onClose}
              className="rounded-lg border border-slate-200 bg-white px-4 py-2 text-xs font-medium text-slate-700 hover:bg-slate-50"
            >
              Cancel
            </button>
            <button
              type="submit"
              disabled={submitting || !allItemsChecked || !collectorConfirmed || !securityConfirmed}
              className="inline-flex items-center gap-2 rounded-lg bg-emerald-700 px-4 py-2 text-xs font-medium text-white hover:bg-emerald-800 disabled:opacity-50"
            >
              <ShieldCheck className="h-4 w-4" />
              {submitting ? 'Releasing Equipment...' : 'Confirm Exit & Release Stock'}
            </button>
          </div>
        </form>
      </div>
    </div>
  );
};
