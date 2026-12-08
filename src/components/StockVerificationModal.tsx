import React, { useEffect, useMemo, useState } from 'react';
import { AlertTriangle, CheckCircle2, PackageCheck, ShieldAlert, X } from 'lucide-react';
import { tcemsApi } from '../lib/api';
import type { EquipmentItem, EquipmentRequest, EquipmentRequestLine } from '../types/tcems';

interface StockVerificationModalProps {
  token: string;
  request: EquipmentRequest;
  onClose: () => void;
  onCompleted: () => Promise<void>;
}

export const StockVerificationModal: React.FC<StockVerificationModalProps> = ({
  token,
  request,
  onClose,
  onCompleted,
}) => {
  const lines = useMemo(() => request.lines || [], [request.lines]);

  const [loadingStock, setLoadingStock] = useState(true);
  const [availableItems, setAvailableItems] = useState<EquipmentItem[]>([]);
  const [selectedSerialized, setSelectedSerialized] = useState<Record<string, string[]>>({});
  const [quantityAllocations, setQuantityAllocations] = useState<Record<string, Record<string, number>>>({});
  const [recordsConfirmed, setRecordsConfirmed] = useState(false);
  const [notes, setNotes] = useState('');
  const [rejectMode, setRejectMode] = useState(false);
  const [rejectReason, setRejectReason] = useState('');
  const [submitting, setSubmitting] = useState(false);
  const [errorMsg, setErrorMsg] = useState<string | null>(null);

  useEffect(() => {
    let mounted = true;
    setLoadingStock(true);
    tcemsApi
      .getAvailableStockForRequest(token, request.id)
      .then((res) => {
        if (!mounted) return;
        setAvailableItems(res.items || []);
      })
      .catch((err) => {
        if (!mounted) return;
        setErrorMsg(err instanceof Error ? err.message : 'Unable to load available inventory stock.');
      })
      .finally(() => {
        if (mounted) setLoadingStock(false);
      });

    return () => {
      mounted = false;
    };
  }, [token, request.id]);

  const getLineAllocatedSum = (line: EquipmentRequestLine): number => {
    if (line.tracking_mode === 'serialized') {
      return (selectedSerialized[line.id] || []).length;
    }
    const map = quantityAllocations[line.id] || {};
    return Object.values(map).reduce((sum, v) => sum + (Number(v) > 0 ? Number(v) : 0), 0);
  };

  const allLinesSatisfied =
    lines.length > 0 && lines.every((line) => getLineAllocatedSum(line) === line.requested_quantity);

  const toggleSerializedItem = (line: EquipmentRequestLine, itemId: string) => {
    setSelectedSerialized((prev) => {
      const current = prev[line.id] || [];
      if (current.includes(itemId)) {
        return { ...prev, [line.id]: current.filter((id) => id !== itemId) };
      }
      if (current.length >= line.requested_quantity) {
        return prev;
      }
      return { ...prev, [line.id]: [...current, itemId] };
    });
  };

  const setBatchQuantity = (lineId: string, itemId: string, qty: number, maxAvailable: number) => {
    const safeQty = Math.max(0, Math.min(Math.floor(qty || 0), maxAvailable));
    setQuantityAllocations((prev) => ({
      ...prev,
      [lineId]: {
        ...(prev[lineId] || {}),
        [itemId]: safeQty,
      },
    }));
  };

  const handleConfirmVerify = async (e: React.FormEvent) => {
    e.preventDefault();
    setErrorMsg(null);

    if (!allLinesSatisfied) {
      setErrorMsg('Every requested line must have exact allocated quantities matching the requested amount.');
      return;
    }
    if (!recordsConfirmed) {
      setErrorMsg('Confirm equipment condition, serial numbers, and stock record verification before reserving stock.');
      return;
    }

    const allocationsPayload: Array<{
      request_line_id: string;
      equipment_item_id: string;
      allocated_quantity: number;
      stock_record_verified: boolean;
    }> = [];

    for (const line of lines) {
      if (line.tracking_mode === 'serialized') {
        for (const itemId of selectedSerialized[line.id] || []) {
          allocationsPayload.push({
            request_line_id: line.id,
            equipment_item_id: itemId,
            allocated_quantity: 1,
            stock_record_verified: true,
          });
        }
      } else {
        const map = quantityAllocations[line.id] || {};
        for (const [itemId, qty] of Object.entries(map)) {
          if (qty > 0) {
            allocationsPayload.push({
              request_line_id: line.id,
              equipment_item_id: itemId,
              allocated_quantity: qty,
              stock_record_verified: true,
            });
          }
        }
      }
    }

    setSubmitting(true);
    try {
      await tcemsApi.stockVerifyRequest(token, request.id, {
        allocations: allocationsPayload,
        notes,
      });
      await onCompleted();
      onClose();
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : 'Unable to verify and reserve stock.');
    } finally {
      setSubmitting(false);
    }
  };

  const handleReject = async () => {
    setErrorMsg(null);
    if (rejectReason.trim().length < 3) {
      setErrorMsg('Provide a rejection reason (minimum 3 characters).');
      return;
    }
    setSubmitting(true);
    try {
      await tcemsApi.rejectRequest(token, request.id, rejectReason.trim());
      await onCompleted();
      onClose();
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : 'Unable to reject request.');
    } finally {
      setSubmitting(false);
    }
  };

  return (
    <div
      className="fixed inset-0 z-50 flex items-center justify-center bg-[#060B18]/75 p-4 backdrop-blur-xs"
      role="dialog"
      aria-modal="true"
      aria-labelledby="stock-verify-title"
    >
      <div className="flex max-h-[92vh] w-full max-w-4xl flex-col overflow-hidden rounded-xl border border-slate-200 bg-white shadow-2xl">
        <div className="flex items-center justify-between border-b border-slate-200 bg-[#080E1F] px-6 py-4 text-white">
          <div className="flex items-center gap-3">
            <PackageCheck className="h-5 w-5 text-blue-400" />
            <div>
              <h2 id="stock-verify-title" className="font-display text-base font-semibold">
                Stock Controller Verification & Allocation · {request.request_ref}
              </h2>
              <p className="text-xs text-slate-300">
                Requester: {request.requester_name} ({request.department_code}) · Client: {request.client_or_recipient}
              </p>
            </div>
          </div>
          <button
            type="button"
            onClick={onClose}
            className="rounded-lg p-1.5 text-slate-300 hover:bg-white/10 hover:text-white"
            aria-label="Close stock verification modal"
          >
            <X className="h-5 w-5" />
          </button>
        </div>

        <form onSubmit={handleConfirmVerify} className="flex-1 space-y-5 overflow-y-auto p-6 text-sm">
          {errorMsg && (
            <div className="flex items-start gap-2 rounded-lg border border-red-200 bg-red-50 p-3 text-xs text-red-800">
              <AlertTriangle className="mt-0.5 h-4 w-4 shrink-0 text-red-600" />
              <span>{errorMsg}</span>
            </div>
          )}

          {loadingStock ? (
            <div className="space-y-3">
              {Array.from({ length: 3 }).map((_, idx) => (
                <div key={idx} className="h-24 animate-pulse rounded-lg bg-slate-100" />
              ))}
            </div>
          ) : (
            <div className="space-y-4">
              {lines.map((line) => {
                const matchingItems = availableItems.filter(
                  (item) => item.equipment_type_id === line.equipment_type_id && item.available_quantity > 0
                );
                const allocatedSum = getLineAllocatedSum(line);
                const lineDone = allocatedSum === line.requested_quantity;

                return (
                  <div key={line.id} className="rounded-lg border border-slate-200 bg-white">
                    <div className="flex flex-wrap items-center justify-between gap-2 border-b border-slate-100 bg-slate-50/70 px-4 py-3">
                      <div>
                        <p className="text-sm font-semibold text-slate-900">
                          {line.equipment_name}{' '}
                          <span className="font-mono text-xs font-normal text-slate-500">
                            ({line.sku_code})
                          </span>
                        </p>
                        <p className="text-xs text-slate-500">
                          {line.manufacturer} · {line.model} · Mode:{' '}
                          <span className="capitalize">{line.tracking_mode}</span>
                        </p>
                      </div>
                      <span
                        className={`font-mono text-xs font-semibold tabular-nums ${
                          lineDone ? 'text-emerald-700' : 'text-amber-700'
                        }`}
                      >
                        Allocated {allocatedSum} / {line.requested_quantity}
                      </span>
                    </div>

                    <div className="divide-y divide-slate-100 p-2">
                      {matchingItems.length === 0 ? (
                        <p className="p-3 text-xs text-red-700">
                          No available stock units found in warehouse for {line.sku_code}. Reject the request or receive stock first.
                        </p>
                      ) : line.tracking_mode === 'serialized' ? (
                        matchingItems.map((item) => {
                          const isSelected = (selectedSerialized[line.id] || []).includes(item.id);
                          const disabled =
                            !isSelected && (selectedSerialized[line.id] || []).length >= line.requested_quantity;
                          return (
                            <label
                              key={item.id}
                              className={`flex cursor-pointer flex-col gap-2 rounded-md p-2.5 text-xs transition-colors sm:flex-row sm:items-center sm:justify-between ${
                                isSelected ? 'bg-blue-50/80' : 'hover:bg-slate-50'
                              } ${disabled ? 'opacity-50' : ''}`}
                            >
                              <div className="flex items-start gap-2.5">
                                <input
                                  type="checkbox"
                                  checked={isSelected}
                                  disabled={disabled}
                                  onChange={() => toggleSerializedItem(line, item.id)}
                                  className="mt-0.5 h-4 w-4 rounded border-slate-300 text-blue-600"
                                />
                                <div>
                                  <p className="font-mono font-semibold text-slate-900">
                                    {item.asset_id} · <span className="font-sans font-medium">{item.condition}</span>
                                  </p>
                                  <div className="mt-0.5 flex flex-wrap gap-3 font-mono text-[11px] text-slate-600">
                                    {item.kit_serial_number && <span>Kit: {item.kit_serial_number}</span>}
                                    {item.ut_id && <span>UT ID: {item.ut_id}</span>}
                                    {item.router_serial_number && <span>Router: {item.router_serial_number}</span>}
                                  </div>
                                </div>
                              </div>
                              <span className="text-[11px] text-slate-500">{item.current_location}</span>
                            </label>
                          );
                        })
                      ) : (
                        matchingItems.map((item) => {
                          const allocatedQty = quantityAllocations[line.id]?.[item.id] ?? 0;
                          return (
                            <div
                              key={item.id}
                              className="flex flex-col gap-2 p-2.5 text-xs sm:flex-row sm:items-center sm:justify-between"
                            >
                              <div>
                                <p className="font-mono font-semibold text-slate-900">
                                  {item.asset_id} · <span className="font-sans font-medium">{item.condition}</span>
                                </p>
                                <p className="text-slate-500">
                                  Location: {item.current_location} · Available:{' '}
                                  <strong className="font-mono text-slate-900 tabular-nums">
                                    {item.available_quantity}
                                  </strong>{' '}
                                  of {item.quantity}
                                </p>
                              </div>
                              <div className="flex items-center gap-2">
                                <label className="text-slate-600">Allocate Qty:</label>
                                <input
                                  type="number"
                                  min={0}
                                  max={item.available_quantity}
                                  value={allocatedQty}
                                  onChange={(e) =>
                                    setBatchQuantity(
                                      line.id,
                                      item.id,
                                      Number(e.target.value),
                                      item.available_quantity
                                    )
                                  }
                                  className="h-8 w-24 rounded-md border border-slate-200 px-2 font-mono text-xs tabular-nums"
                                />
                              </div>
                            </div>
                          );
                        })
                      )}
                    </div>
                  </div>
                );
              })}
            </div>
          )}

          {!rejectMode ? (
            <>
              <div>
                <label className="mb-1 block text-xs font-medium text-slate-700">
                  Stock Verification Notes
                </label>
                <textarea
                  rows={2}
                  value={notes}
                  onChange={(e) => setNotes(e.target.value)}
                  placeholder="Condition check notes, serial verification confirmation, staging bay details"
                  className="w-full rounded-lg border border-slate-200 p-2.5 text-xs text-slate-900 focus:border-blue-500 focus:outline-none"
                />
              </div>

              <label className="flex cursor-pointer items-start gap-2.5 rounded-lg border border-slate-200 bg-slate-50 p-3.5 text-xs">
                <input
                  type="checkbox"
                  checked={recordsConfirmed}
                  onChange={(e) => setRecordsConfirmed(e.target.checked)}
                  className="mt-0.5 h-4 w-4 rounded border-slate-300 text-blue-600"
                />
                <span className="text-slate-800">
                  I confirm that equipment availability, physical condition, retrieved serial numbers (Kit / UT ID / Router), and stock records are accurate and unassigned elsewhere. Submitting will atomically reserve these units.
                </span>
              </label>

              <div className="flex flex-wrap items-center justify-between gap-3 border-t border-slate-100 pt-4">
                <button
                  type="button"
                  onClick={() => setRejectMode(true)}
                  className="inline-flex items-center gap-1.5 rounded-lg border border-red-200 bg-white px-3.5 py-2 text-xs font-medium text-red-700 hover:bg-red-50"
                >
                  <ShieldAlert className="h-3.5 w-3.5" />
                  Reject Request
                </button>

                <div className="flex items-center gap-2.5">
                  <button
                    type="button"
                    onClick={onClose}
                    className="rounded-lg border border-slate-200 bg-white px-4 py-2 text-xs font-medium text-slate-700 hover:bg-slate-50"
                  >
                    Cancel
                  </button>
                  <button
                    type="submit"
                    disabled={submitting || !allLinesSatisfied || !recordsConfirmed}
                    className="inline-flex items-center gap-2 rounded-lg bg-[#2563EB] px-4 py-2 text-xs font-medium text-white hover:bg-[#1D4ED8] disabled:opacity-50"
                  >
                    <CheckCircle2 className="h-4 w-4" />
                    {submitting ? 'Reserving Stock...' : 'Confirm & Reserve Stock'}
                  </button>
                </div>
              </div>
            </>
          ) : (
            <div className="space-y-3 rounded-lg border border-red-200 bg-red-50/70 p-4">
              <p className="text-xs font-semibold text-red-900">Reject Request {request.request_ref}</p>
              <textarea
                rows={3}
                value={rejectReason}
                onChange={(e) => setRejectReason(e.target.value)}
                placeholder="Mandatory rejection reason (e.g. insufficient serviceable stock, serial mismatch)"
                className="w-full rounded-lg border border-red-200 bg-white p-2.5 text-xs text-slate-900 focus:border-red-400 focus:outline-none"
              />
              <div className="flex items-center justify-end gap-2">
                <button
                  type="button"
                  onClick={() => setRejectMode(false)}
                  className="rounded-lg border border-slate-200 bg-white px-3.5 py-1.5 text-xs font-medium text-slate-700"
                >
                  Back to Allocation
                </button>
                <button
                  type="button"
                  onClick={handleReject}
                  disabled={submitting || rejectReason.trim().length < 3}
                  className="rounded-lg bg-red-700 px-3.5 py-1.5 text-xs font-medium text-white hover:bg-red-800 disabled:opacity-50"
                >
                  {submitting ? 'Rejecting...' : 'Confirm Rejection'}
                </button>
              </div>
            </div>
          )}
        </form>
      </div>
    </div>
  );
};
