import React, { useEffect, useState } from 'react';
import {
  AlertTriangle,
  ArrowRight,
  CheckCircle2,
  Clock,
  Cpu,
  History,
  MapPin,
  Package,
  ShieldAlert,
  Wrench,
  X,
} from 'lucide-react';
import { tcemsApi } from '../lib/api';
import { formatDateTime } from '../lib/roles';
import type {
  EquipmentItem,
  EquipmentStatus,
  ExtendedEquipmentPassport,
  StockMovement,
} from '../types/tcems';

interface EquipmentPassportModalProps {
  token: string;
  itemId: string;
  onClose: () => void;
}

export function getEquipmentStatusMeta(status: EquipmentStatus): {
  classes: string;
  icon: React.ComponentType<{ className?: string }>;
} {
  switch (status) {
    case 'Available':
      return {
        classes: 'border-emerald-200 bg-emerald-50 text-emerald-700',
        icon: CheckCircle2,
      };
    case 'Reserved':
      return {
        classes: 'border-blue-200 bg-blue-50 text-blue-700',
        icon: Clock,
      };
    case 'Released':
      return {
        classes: 'border-indigo-200 bg-indigo-50 text-indigo-700',
        icon: ArrowRight,
      };
    case 'Installed':
      return {
        classes: 'border-cyan-200 bg-cyan-50 text-cyan-800',
        icon: Cpu,
      };
    case 'Pending Return':
      return {
        classes: 'border-amber-200 bg-amber-50 text-amber-800',
        icon: History,
      };
    case 'Under Maintenance':
      return {
        classes: 'border-orange-200 bg-orange-50 text-orange-800',
        icon: Wrench,
      };
    case 'Faulty':
      return {
        classes: 'border-red-200 bg-red-50 text-red-700',
        icon: ShieldAlert,
      };
  }
}

function formatMovementLabel(type: StockMovement['movement_type']): string {
  switch (type) {
    case 'STOCK_RECEIVED':
      return 'Stock Received';
    case 'STOCK_INCREASED':
      return 'Stock Increased';
    case 'STATUS_CHANGED':
      return 'Status Updated';
    case 'LOCATION_CHANGED':
      return 'Location Changed';
    case 'CONDITION_UPDATED':
      return 'Condition Updated';
    case 'DETAILS_UPDATED':
      return 'Record Updated';
    case 'QUANTITY_STATUS_ADJUSTED':
      return 'Quantity Split Adjusted';
    case 'PARTIAL_ALLOCATION':
      return 'Partial Allocation';
    case 'BULK_IMPORTED':
      return 'Bulk Imported';
    case 'REQUEST_RESERVED':
      return 'Reserved for Request';
    case 'REQUEST_RESERVATION_RELEASED':
      return 'Reservation Released';
    case 'REQUEST_RELEASED':
      return 'Gate Released';
    case 'EQUIPMENT_INSTALLED':
      return 'Installed & Commissioned';
    case 'RETURN_INITIATED':
      return 'Return Initiated';
    case 'RETURN_CANCELLED':
      return 'Return Cancelled';
    case 'RETURN_SHORTFALL_REVERTED':
      return 'Return Shortfall Reverted';
    case 'RETURN_DISCREPANCY_HELD':
      return 'Return Discrepancy Held';
    case 'RETURN_DISCREPANCY_RESOLVED':
      return 'Return Discrepancy Resolved';
    case 'RETURN_TO_AVAILABLE':
      return 'Returned to Available';
    case 'RETURN_TO_FAULTY':
      return 'Returned as Faulty';
    case 'RETURN_TO_MAINTENANCE':
      return 'Returned to Maintenance';
    case 'BATCH_PARTITIONED_OUT':
      return 'Batch Partitioned Out';
    case 'BATCH_PARTITIONED_IN':
      return 'Batch Partitioned In';
    case 'STOCK_WRITTEN_OFF':
      return 'Written Off / Lost';
  }
}

export const EquipmentPassportModal: React.FC<EquipmentPassportModalProps> = ({
  token,
  itemId,
  onClose,
}) => {
  const [loading, setLoading] = useState(true);
  const [errorMsg, setErrorMsg] = useState<string | null>(null);
  const [item, setItem] = useState<EquipmentItem | null>(null);
  const [movements, setMovements] = useState<StockMovement[]>([]);
  const [passport, setPassport] = useState<ExtendedEquipmentPassport | null>(null);

  useEffect(() => {
    let active = true;
    setLoading(true);
    setErrorMsg(null);

    tcemsApi
      .getEquipmentPassport(token, itemId)
      .then((res) => {
        if (!active) return;
        setPassport(res);
        setItem(res.item);
        setMovements(res.movements || []);
      })
      .catch((err) => {
        if (!active) return;
        setErrorMsg(err instanceof Error ? err.message : 'Unable to load equipment passport.');
      })
      .finally(() => {
        if (active) setLoading(false);
      });

    return () => {
      active = false;
    };
  }, [token, itemId]);

  const statusMeta = item ? getEquipmentStatusMeta(item.status) : null;
  const StatusIcon = statusMeta?.icon;

  return (
    <div
      className="fixed inset-0 z-50 flex items-center justify-center bg-[#060B18]/75 p-4 backdrop-blur-xs"
      role="dialog"
      aria-modal="true"
      aria-label="Digital Equipment Passport"
    >
      <div className="flex max-h-[90vh] w-full max-w-3xl flex-col overflow-hidden rounded-xl border border-slate-200 bg-white shadow-2xl">
        {/* Header */}
        <div className="flex items-center justify-between border-b border-slate-200 bg-[#080E1F] px-6 py-4 text-white">
          <div className="min-w-0">
            <p className="text-[11px] font-semibold tracking-wider text-blue-300 uppercase">
              Digital Equipment Passport
            </p>
            <div className="mt-0.5 flex flex-wrap items-center gap-2.5">
              <h2 className="font-display truncate text-base font-semibold text-white">
                {item ? item.equipment_name : 'Loading Asset Profile...'}
              </h2>
              {item && (
                <span className="rounded border border-blue-400/35 bg-blue-500/20 px-2 py-0.5 font-mono text-xs font-medium text-blue-100 tabular-nums">
                  {item.asset_id}
                </span>
              )}
            </div>
          </div>
          <button
            type="button"
            onClick={onClose}
            className="rounded-lg p-1.5 text-slate-300 transition-colors hover:bg-white/10 hover:text-white"
            aria-label="Close passport"
          >
            <X className="h-5 w-5" />
          </button>
        </div>

        {/* Body */}
        <div className="flex-1 overflow-y-auto p-6">
          {loading ? (
            <div className="space-y-4">
              <div className="h-24 animate-pulse rounded-xl bg-slate-100" />
              <div className="h-44 animate-pulse rounded-xl bg-slate-100" />
            </div>
          ) : errorMsg ? (
            <div role="alert" className="flex items-start gap-2.5 rounded-lg border border-red-200 bg-red-50 p-4 text-xs text-red-800">
              <AlertTriangle className="mt-0.5 h-4 w-4 shrink-0" />
              <span>{errorMsg}</span>
            </div>
          ) : item ? (
            <div className="space-y-6">
              {/* Top Passport Identity Summary */}
              <div className="grid grid-cols-1 gap-4 rounded-xl border border-slate-200 bg-slate-50/60 p-5 sm:grid-cols-3">
                <div>
                  <p className="text-[11px] font-medium text-slate-500 uppercase">Current Status</p>
                  <div className="mt-1.5">
                    {statusMeta && StatusIcon && (
                      <span
                        className={`inline-flex items-center gap-1.5 rounded-md border px-2.5 py-1 text-xs font-medium ${statusMeta.classes}`}
                      >
                        <StatusIcon className="h-3.5 w-3.5 shrink-0" />
                        {item.status}
                      </span>
                    )}
                  </div>
                </div>
                <div>
                  <p className="text-[11px] font-medium text-slate-500 uppercase">Tracking & Quantity</p>
                  <p className="mt-1.5 text-sm font-semibold text-slate-900 tabular-nums">
                    {item.tracking_mode === 'serialized'
                      ? 'Serialized Unit (Qty: 1)'
                      : `Available ${item.available_quantity ?? item.quantity} / ${item.quantity} units`}
                  </p>
                  {item.tracking_mode === 'quantity' && (
                    <p className="mt-1 font-mono text-[11px] text-slate-500 tabular-nums">
                      Res:{item.reserved_quantity ?? 0} · Rel:{item.released_quantity ?? 0} · Inst:{item.installed_quantity ?? 0} · Maint:{item.under_maintenance_quantity ?? 0} · Faulty:{item.faulty_quantity ?? 0}
                    </p>
                  )}
                </div>
                <div>
                  <p className="text-[11px] font-medium text-slate-500 uppercase">Current Location</p>
                  <p className="mt-1.5 flex items-center gap-1.5 text-sm font-medium text-slate-900">
                    <MapPin className="h-3.5 w-3.5 shrink-0 text-blue-700" />
                    <span>{item.current_location}</span>
                  </p>
                </div>
              </div>

              {/* Structured Technical & Custody Metadata */}
              <div className="rounded-xl border border-slate-200 bg-white">
                <div className="flex items-center justify-between border-b border-slate-100 px-5 py-3">
                  <h3 className="font-display text-sm font-semibold text-slate-900">
                    Asset Specification & Identifiers
                  </h3>
                  <Package className="h-4 w-4 text-slate-400" />
                </div>
                <dl className="grid grid-cols-1 gap-x-6 gap-y-4 p-5 text-xs sm:grid-cols-2 lg:grid-cols-3">
                  <div>
                    <dt className="text-slate-500">Asset ID</dt>
                    <dd className="mt-0.5 font-mono font-semibold text-slate-900 tabular-nums">
                      {item.asset_id}
                      {item.parent_asset_id && (
                        <span className="ml-2 rounded border border-slate-200 bg-slate-100 px-1.5 py-0.5 text-[10px] font-medium text-slate-700">
                          Child of {item.parent_asset_id}
                        </span>
                      )}
                    </dd>
                  </div>
                  <div>
                    <dt className="text-slate-500">Category</dt>
                    <dd className="mt-0.5 font-medium text-slate-900">
                      {item.category ? `${item.category.name} (${item.category.code})` : '—'}
                    </dd>
                  </div>
                  <div>
                    <dt className="text-slate-500">Catalog SKU</dt>
                    <dd className="mt-0.5 font-mono text-slate-800">
                      {item.equipment_type?.sku_code || '—'}
                    </dd>
                  </div>
                  <div>
                    <dt className="text-slate-500">Manufacturer</dt>
                    <dd className="mt-0.5 font-medium text-slate-900">{item.manufacturer}</dd>
                  </div>
                  <div>
                    <dt className="text-slate-500">Model</dt>
                    <dd className="mt-0.5 font-mono text-slate-900">{item.model}</dd>
                  </div>
                  <div>
                    <dt className="text-slate-500">Condition</dt>
                    <dd className="mt-0.5 font-medium text-slate-900">{item.condition}</dd>
                  </div>
                  <div>
                    <dt className="text-slate-500">Kit Serial Number</dt>
                    <dd className="mt-0.5 font-mono text-slate-900">
                      {item.kit_serial_number || '—'}
                    </dd>
                  </div>
                  <div>
                    <dt className="text-slate-500">UT ID</dt>
                    <dd className="mt-0.5 font-mono text-slate-900">{item.ut_id || '—'}</dd>
                  </div>
                  <div>
                    <dt className="text-slate-500">Router Serial Number</dt>
                    <dd className="mt-0.5 font-mono text-slate-900">
                      {item.router_serial_number || '—'}
                    </dd>
                  </div>
                  <div>
                    <dt className="text-slate-500">Date Received</dt>
                    <dd className="mt-0.5 font-mono text-slate-900 tabular-nums">
                      {item.date_received}
                    </dd>
                  </div>
                  <div>
                    <dt className="text-slate-500">Last Updated</dt>
                    <dd className="mt-0.5 font-mono text-slate-700 tabular-nums">
                      {formatDateTime(item.updated_at)}
                    </dd>
                  </div>
                </dl>
                {item.notes && (
                  <div className="border-t border-slate-100 bg-slate-50/50 px-5 py-3 text-xs">
                    <span className="font-medium text-slate-600">Additional Notes: </span>
                    <span className="text-slate-700">{item.notes}</span>
                  </div>
                )}
              </div>

              {/* Phase 3 Live Custody & Location Context */}
              {passport?.custody && (
                <div className="rounded-xl border border-slate-200 bg-white">
                  <div className="flex items-center justify-between border-b border-slate-100 px-5 py-3">
                    <h3 className="font-display text-sm font-semibold text-slate-900">
                      Live Custody & Deployment Location
                    </h3>
                    <MapPin className="h-4 w-4 text-blue-700" />
                  </div>
                  <dl className="grid grid-cols-1 gap-4 p-5 text-xs sm:grid-cols-2 lg:grid-cols-3">
                    <div>
                      <dt className="text-slate-500">Current Custodian</dt>
                      <dd className="mt-0.5 font-semibold text-slate-900">
                        {passport.custody.custodian_name || passport.custody.custodian_type}
                      </dd>
                    </div>
                    <div>
                      <dt className="text-slate-500">Warehouse Storage Location</dt>
                      <dd className="mt-0.5 font-medium text-slate-900">
                        {passport.custody.warehouse_storage_location}
                      </dd>
                    </div>
                    <div>
                      <dt className="text-slate-500">Current Deployment Location</dt>
                      <dd className="mt-0.5 font-medium text-slate-900">
                        {passport.custody.current_deployment_location ||
                          passport.custody.deployment_location ||
                          'In Warehouse Custody'}
                      </dd>
                    </div>
                    {passport.custody.intended_destination &&
                      passport.custody.intended_destination !==
                        (passport.custody.current_deployment_location || passport.custody.deployment_location) && (
                        <div>
                          <dt className="text-slate-500">Intended Destination (Reserved)</dt>
                          <dd className="mt-0.5 font-medium text-blue-700">
                            {passport.custody.intended_destination}
                          </dd>
                        </div>
                      )}
                    {passport.custody.active_request_ref && (
                      <div>
                        <dt className="text-slate-500">Active Request / Gate Pass</dt>
                        <dd className="mt-0.5 font-mono font-medium text-blue-700">
                          {passport.custody.active_request_ref}
                          {passport.custody.active_gate_pass_number
                            ? ` · ${passport.custody.active_gate_pass_number}`
                            : ''}
                        </dd>
                      </div>
                    )}
                  </dl>

                  {passport.custody.active_field_custodies &&
                    passport.custody.active_field_custodies.length > 0 && (
                      <div className="border-t border-slate-100 px-5 py-3.5">
                        <p className="text-[11px] font-semibold text-slate-600 uppercase">
                          Active Field & Reserved Custodies ({passport.custody.active_field_custodies.length})
                        </p>
                        <div className="mt-2 space-y-2">
                          {passport.custody.active_field_custodies.map((fc) => (
                            <div
                              key={fc.allocation_id}
                              className="flex flex-wrap items-center justify-between gap-2 rounded-lg border border-slate-200 bg-slate-50/60 px-3 py-2 text-xs"
                            >
                              <div>
                                <span className="font-mono font-semibold text-slate-900">{fc.request_ref}</span>
                                <span className="ml-2 text-slate-700">
                                  {fc.custodian_name} · {fc.deployment_location || `Intended: ${fc.delivery_site}`}
                                </span>
                              </div>
                              <span className="font-mono text-[11px] text-slate-600 tabular-nums">
                                {fc.allocation_status} · Rel:{fc.released_outstanding_qty} · Inst:{fc.installed_active_qty} · Pend:{fc.pending_return_qty}
                                {fc.discrepancy_pending_qty > 0 ? ` · Hold:${fc.discrepancy_pending_qty}` : ''}
                              </span>
                            </div>
                          ))}
                        </div>
                      </div>
                    )}
                </div>
              )}

              {/* Partitioned Quantity Batches (Maint/Faulty/Condition Split Records) */}
              {passport?.partitioned_batches && passport.partitioned_batches.length > 0 && (
                <div className="rounded-xl border border-slate-200 bg-white">
                  <div className="flex items-center justify-between border-b border-slate-100 px-5 py-3">
                    <h3 className="font-display text-sm font-semibold text-slate-900">
                      Partitioned Return Sub-Batches
                    </h3>
                    <span className="font-mono text-xs text-slate-500 tabular-nums">
                      {passport.partitioned_batches.length}
                    </span>
                  </div>
                  <div className="divide-y divide-slate-100">
                    {passport.partitioned_batches.map((pb) => (
                      <div key={pb.id} className="flex flex-wrap items-center justify-between gap-2 px-5 py-3 text-xs">
                        <div>
                          <span className="font-mono font-semibold text-slate-900">{pb.asset_id}</span>
                          <span className="ml-2 text-slate-700">
                            {pb.status} · {pb.condition} · {pb.current_location}
                          </span>
                        </div>
                        <span className="font-mono text-[11px] font-medium text-slate-800 tabular-nums">
                          Qty {pb.quantity}
                        </span>
                      </div>
                    ))}
                  </div>
                </div>
              )}

              {/* Phase 3 Linked Allocations & Gate Passes */}
              {passport?.allocations && passport.allocations.length > 0 && (
                <div className="rounded-xl border border-slate-200 bg-white">
                  <div className="flex items-center justify-between border-b border-slate-100 px-5 py-3">
                    <h3 className="font-display text-sm font-semibold text-slate-900">
                      Allocations & Linked Gate Passes
                    </h3>
                    <span className="font-mono text-xs text-slate-500 tabular-nums">
                      {passport.allocations.length}
                    </span>
                  </div>
                  <div className="divide-y divide-slate-100">
                    {passport.allocations.map((alloc) => (
                      <div key={alloc.allocation_id} className="px-5 py-3.5 text-xs">
                        <div className="flex flex-wrap items-center justify-between gap-2">
                          <span className="font-mono font-semibold text-slate-900">
                            {alloc.request_ref}
                            {alloc.gate_pass_number ? ` · ${alloc.gate_pass_number}` : ''}
                            {` (Rev #${alloc.approval_revision})`}
                          </span>
                          <span className="rounded border border-slate-200 bg-slate-50 px-2 py-0.5 font-mono text-[11px] font-medium text-slate-700">
                            {alloc.allocation_status} · Qty {alloc.allocated_quantity}
                          </span>
                        </div>
                        <p className="mt-1 text-slate-600">
                          Client: <strong className="text-slate-900">{alloc.client_or_recipient}</strong> ({alloc.delivery_site}) · Requester: {alloc.requester_name} ({alloc.department_code})
                        </p>
                        <p className="mt-1 font-mono text-[11px] text-slate-500 tabular-nums">
                          {alloc.purpose} · Rel:{alloc.released_outstanding_qty} · Inst:{alloc.installed_active_qty} · PendRet:{alloc.pending_return_qty} · Ret:{alloc.returned_total_qty}
                          {alloc.expected_return_date ? ` · Due: ${alloc.expected_return_date}` : ''}
                        </p>
                      </div>
                    ))}
                  </div>
                </div>
              )}

              {/* Phase 3 Installation Close-out History */}
              {passport?.installations && passport.installations.length > 0 && (
                <div className="rounded-xl border border-slate-200 bg-white">
                  <div className="flex items-center justify-between border-b border-slate-100 px-5 py-3">
                    <h3 className="font-display text-sm font-semibold text-slate-900">
                      Installation & Activation History
                    </h3>
                    <span className="font-mono text-xs text-slate-500 tabular-nums">
                      {passport.installations.length}
                    </span>
                  </div>
                  <div className="divide-y divide-slate-100">
                    {passport.installations.map((inst) => (
                      <div key={inst.installation_id} className="px-5 py-3.5 text-xs">
                        <div className="flex flex-wrap items-center justify-between gap-2">
                          <span className="font-mono font-semibold text-slate-900">
                            {inst.installation_ref} · {inst.request_ref}
                          </span>
                          <span className="rounded border border-cyan-200 bg-cyan-50 px-2 py-0.5 text-[11px] font-medium text-cyan-800">
                            {inst.outcome} (Qty {inst.installed_quantity})
                          </span>
                        </div>
                        <p className="mt-1 text-slate-700">
                          Site: <strong>{inst.actual_installation_location}</strong> ({inst.client_or_recipient})
                        </p>
                        <p className="mt-1 font-mono text-[11px] text-slate-500">
                          Installed: {inst.installation_date} · Activated: {inst.activation_date || 'Pending'} · Technician: {inst.installer_name}
                          {inst.initial_outcome && inst.initial_outcome !== inst.outcome
                            ? ` · Initial: ${inst.initial_outcome}`
                            : ''}
                        </p>
                      </div>
                    ))}
                  </div>
                </div>
              )}

              {/* Phase 3 Warehouse Discrepancies */}
              {passport?.discrepancies && passport.discrepancies.length > 0 && (
                <div className="rounded-xl border border-slate-200 bg-white">
                  <div className="flex items-center justify-between border-b border-slate-100 px-5 py-3">
                    <h3 className="font-display text-sm font-semibold text-slate-900">
                      Warehouse Return Discrepancies
                    </h3>
                    <span className="font-mono text-xs text-slate-500 tabular-nums">
                      {passport.discrepancies.length}
                    </span>
                  </div>
                  <div className="divide-y divide-slate-100">
                    {passport.discrepancies.map((disc) => (
                      <div key={disc.id} className="px-5 py-3.5 text-xs">
                        <div className="flex flex-wrap items-center justify-between gap-2">
                          <span className="font-mono font-semibold text-slate-900">
                            {disc.discrepancy_ref} · {disc.return_ref}
                          </span>
                          <span
                            className={`rounded border px-2 py-0.5 text-[11px] font-medium ${
                              disc.status === 'Open'
                                ? 'border-amber-200 bg-amber-50 text-amber-800'
                                : 'border-emerald-200 bg-emerald-50 text-emerald-700'
                            }`}
                          >
                            {disc.status} · Qty {disc.discrepancy_quantity}
                          </span>
                        </div>
                        <p className="mt-1 text-slate-600">{disc.discrepancy_reason}</p>
                        {disc.status === 'Resolved' && (
                          <p className="mt-1 font-mono text-[11px] text-emerald-700">
                            {disc.resolution_disposition} · {disc.resolution_notes}
                          </p>
                        )}
                      </div>
                    ))}
                  </div>
                </div>
              )}

              {/* Phase 3 Return History */}
              {passport?.returns && passport.returns.length > 0 && (
                <div className="rounded-xl border border-slate-200 bg-white">
                  <div className="flex items-center justify-between border-b border-slate-100 px-5 py-3">
                    <h3 className="font-display text-sm font-semibold text-slate-900">
                      Equipment Return History
                    </h3>
                    <span className="font-mono text-xs text-slate-500 tabular-nums">
                      {passport.returns.length}
                    </span>
                  </div>
                  <div className="divide-y divide-slate-100">
                    {passport.returns.map((ret) => (
                      <div key={ret.return_id} className="px-5 py-3.5 text-xs">
                        <div className="flex flex-wrap items-center justify-between gap-2">
                          <span className="font-mono font-semibold text-slate-900">
                            {ret.return_ref} · {ret.request_ref}
                          </span>
                          <span className="rounded border border-slate-200 bg-slate-50 px-2 py-0.5 text-[11px] font-medium text-slate-700">
                            {ret.status}
                          </span>
                        </div>
                        <p className="mt-1 text-slate-600">
                          Source: {ret.source_state} · Reason: {ret.return_reason} · Cond: {ret.actual_condition || ret.reported_condition}
                        </p>
                        {(ret.available_storage_location ||
                          ret.maintenance_storage_location ||
                          ret.faulty_storage_location) && (
                          <p className="mt-0.5 text-[11px] text-slate-500">
                            {[
                              ret.classified_available_qty > 0 && ret.available_storage_location
                                ? `Avail: ${ret.available_condition || ret.actual_condition} @ ${ret.available_storage_location}`
                                : '',
                              ret.classified_maintenance_qty > 0 && ret.maintenance_storage_location
                                ? `Maint: ${ret.maintenance_condition || ret.actual_condition} @ ${ret.maintenance_storage_location}`
                                : '',
                              ret.classified_faulty_qty > 0 && ret.faulty_storage_location
                                ? `Faulty: ${ret.faulty_condition || ret.actual_condition} @ ${ret.faulty_storage_location}`
                                : '',
                            ]
                              .filter(Boolean)
                              .join(' · ')}
                          </p>
                        )}
                        <p className="mt-1 font-mono text-[11px] text-slate-500 tabular-nums">
                          Init:{ret.initiated_quantity} · Sec:{ret.security_received_quantity ?? '—'} · Stk:{ret.stock_confirmed_quantity ?? '—'} (Avail:{ret.classified_available_qty} / Maint:{ret.classified_maintenance_qty} / Faulty:{ret.classified_faulty_qty})
                        </p>
                      </div>
                    ))}
                  </div>
                </div>
              )}

              {/* Immutable Movement History */}
              <div className="rounded-xl border border-slate-200 bg-white">
                <div className="flex items-center justify-between border-b border-slate-100 px-5 py-3">
                  <div>
                    <h3 className="font-display text-sm font-semibold text-slate-900">
                      Complete Stock Movement History
                    </h3>
                    <p className="text-[11px] text-slate-500">
                      Atomic PostgreSQL custody & state transition ledger
                    </p>
                  </div>
                  <span className="font-mono text-xs text-slate-500 tabular-nums">
                    {movements.length} {movements.length === 1 ? 'entry' : 'entries'}
                  </span>
                </div>

                {movements.length === 0 ? (
                  <div className="px-5 py-8 text-center text-xs text-slate-500">
                    No movements recorded for this asset yet.
                  </div>
                ) : (
                  <div className="divide-y divide-slate-100">
                    {movements.map((mv) => (
                      <div key={mv.id} className="px-5 py-4 text-xs">
                        <div className="flex flex-col gap-1 sm:flex-row sm:items-center sm:justify-between">
                          <div className="flex flex-wrap items-center gap-2">
                            <span className="rounded border border-slate-200 bg-slate-50 px-2 py-0.5 font-mono text-[11px] font-semibold text-slate-800">
                              {formatMovementLabel(mv.movement_type)}
                            </span>
                            {mv.quantity_delta !== 0 && (
                              <span className="font-mono font-semibold text-emerald-700 tabular-nums">
                                +{mv.quantity_delta} (Total: {mv.quantity_after})
                              </span>
                            )}
                          </div>
                          <span className="font-mono text-[11px] text-slate-500 tabular-nums">
                            {formatDateTime(mv.created_at)}
                          </span>
                        </div>

                        <div className="mt-2 flex flex-wrap gap-x-5 gap-y-1 text-slate-600">
                          <span>
                            Status:{' '}
                            {mv.previous_status && mv.previous_status !== mv.new_status
                              ? `${mv.previous_status} -> ${mv.new_status}`
                              : mv.new_status}
                          </span>
                          <span>
                            Location:{' '}
                            {mv.previous_location && mv.previous_location !== mv.new_location
                              ? `${mv.previous_location} -> ${mv.new_location}`
                              : mv.new_location}
                          </span>
                          <span>
                            Condition:{' '}
                            {mv.previous_condition && mv.previous_condition !== mv.new_condition
                              ? `${mv.previous_condition} -> ${mv.new_condition}`
                              : mv.new_condition}
                          </span>
                        </div>

                        <div className="mt-1.5 flex flex-wrap items-center justify-between gap-2 text-[11px] text-slate-500">
                          <span>{mv.reason || 'Recorded stock transaction'}</span>
                          <span>
                            By {mv.performed_by_email} ({mv.performed_by_role})
                          </span>
                        </div>
                      </div>
                    ))}
                  </div>
                )}
              </div>
            </div>
          ) : null}
        </div>

        {/* Footer */}
        <div className="flex items-center justify-end border-t border-slate-200 bg-slate-50 px-6 py-3">
          <button
            type="button"
            onClick={onClose}
            className="rounded-lg border border-slate-200 bg-white px-4 py-2 text-xs font-medium text-slate-700 hover:bg-slate-50"
          >
            Close Passport
          </button>
        </div>
      </div>
    </div>
  );
};
