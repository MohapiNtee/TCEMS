import React from 'react';
import {
  Ban,
  CheckCircle2,
  Clock,
  FileText,
  PackageCheck,
  ShieldAlert,
  ShieldCheck,
  UserCheck,
  XCircle,
} from 'lucide-react';
import { formatDateTime } from '../lib/roles';
import type { EquipmentRequest, EquipmentRequestStatus } from '../types/tcems';

export function getRequestStatusStyle(status: EquipmentRequestStatus): {
  textClass: string;
  dotClass: string;
  label: string;
} {
  switch (status) {
    case 'Draft':
      return { textClass: 'text-slate-600', dotClass: 'bg-slate-400', label: 'Draft' };
    case 'Pending Stock Verification':
      return { textClass: 'text-amber-700', dotClass: 'bg-amber-500', label: 'Pending Stock Verification' };
    case 'Pending Finance Approval':
      return { textClass: 'text-blue-700', dotClass: 'bg-blue-500', label: 'Pending Finance Approval' };
    case 'Pending MD Approval':
      return { textClass: 'text-indigo-700', dotClass: 'bg-indigo-500', label: 'Pending MD Approval' };
    case 'Awaiting Security Verification':
      return { textClass: 'text-cyan-800', dotClass: 'bg-cyan-600', label: 'Awaiting Security Verification' };
    case 'Released':
      return { textClass: 'text-emerald-700', dotClass: 'bg-emerald-600', label: 'Released' };
    case 'Rejected':
      return { textClass: 'text-red-700', dotClass: 'bg-red-600', label: 'Rejected' };
    case 'Cancelled':
      return { textClass: 'text-slate-500', dotClass: 'bg-slate-400', label: 'Cancelled' };
  }
}

interface RequestTimelineProps {
  request: EquipmentRequest;
}

export const RequestTimeline: React.FC<RequestTimelineProps> = ({ request }) => {
  const isTerminalNegative = request.status === 'Rejected' || request.status === 'Cancelled';

  const stages = [
    {
      key: 'requester',
      title: 'Requester Submission',
      roleLabel: 'Requester',
      completed: Boolean(request.submitted_at) && request.status !== 'Draft',
      active: request.status === 'Draft',
      actorName: request.requester_name,
      actorDesignation: `${request.requester_role} · ${request.department_code}`,
      timestamp: request.submitted_at,
      icon: FileText,
    },
    {
      key: 'stock',
      title: 'Stock Verification',
      roleLabel: 'Stock Controller',
      completed: Boolean(request.stock_verified_at),
      active: request.status === 'Pending Stock Verification',
      actorName: request.stock_verified_by_name,
      actorDesignation: request.stock_verified_by_designation,
      timestamp: request.stock_verified_at,
      icon: PackageCheck,
    },
    {
      key: 'finance',
      title: 'Finance Approval',
      roleLabel: 'Finance Manager',
      completed: Boolean(request.finance_approved_at),
      active: request.status === 'Pending Finance Approval',
      actorName: request.finance_approved_by_name,
      actorDesignation: request.finance_approved_by_designation,
      timestamp: request.finance_approved_at,
      icon: UserCheck,
    },
    {
      key: 'md',
      title: 'MD Final Approval',
      roleLabel: 'Managing Director',
      completed: Boolean(request.md_approved_at),
      active: request.status === 'Pending MD Approval',
      actorName: request.md_approved_by_name,
      actorDesignation: request.md_approved_by_designation,
      timestamp: request.md_approved_at,
      icon: ShieldCheck,
    },
    {
      key: 'security',
      title: 'Security Gate Release',
      roleLabel: 'Security Officer',
      completed: request.status === 'Released' && Boolean(request.released_at),
      active: request.status === 'Awaiting Security Verification',
      actorName: request.security_verified_by_name,
      actorDesignation: request.security_verified_by_designation,
      timestamp: request.released_at,
      icon: ShieldCheck,
    },
  ];

  return (
    <div className="space-y-5">
      {/* 5-Stage Sequential Workflow Stepper */}
      <div className="tcems-approval-grid grid grid-cols-1 gap-3">
        {stages.map((stage, idx) => {
          const Icon = stage.icon;
          let borderClass = 'border-slate-200 bg-slate-50/70';
          let iconWrapClass = 'bg-slate-200/70 text-slate-500';
          let statusLabel = 'Pending';

          if (stage.completed) {
            borderClass = 'border-emerald-200 bg-emerald-50/60';
            iconWrapClass = 'bg-emerald-600 text-white';
            statusLabel = 'Confirmed';
          } else if (stage.active) {
            borderClass = 'border-[#F4B98E] bg-[#FFF4E9]';
            iconWrapClass = 'bg-[#B94A10] text-white';
            statusLabel = request.status === 'Draft' ? 'Draft' : 'Awaiting Action';
          } else if (isTerminalNegative) {
            borderClass = 'border-slate-200 bg-slate-50 opacity-75';
            statusLabel = 'Halted';
          }

          return (
            <div key={stage.key} className={`rounded-lg border p-3 ${borderClass}`}>
              <div className="flex items-center justify-between gap-2">
                <span className="font-mono text-[11px] font-medium text-slate-500 tabular-nums">
                  0{idx + 1}
                </span>
                <span className={`inline-flex h-6 w-6 items-center justify-center rounded-md ${iconWrapClass}`}>
                  {stage.completed ? (
                    <CheckCircle2 className="h-3.5 w-3.5" />
                  ) : stage.active ? (
                    <Clock className="h-3.5 w-3.5" />
                  ) : (
                    <Icon className="h-3.5 w-3.5" />
                  )}
                </span>
              </div>
              <p className="mt-2 text-xs font-semibold text-slate-900">{stage.title}</p>
              <p className="text-[11px] text-slate-500">{stage.roleLabel}</p>
              <div className="mt-2 border-t border-slate-200/70 pt-2 text-[11px]">
                {stage.actorName && (stage.completed || stage.key === 'requester') ? (
                  <>
                    <p className="truncate font-medium text-slate-800">{stage.actorName}</p>
                    <p className="truncate text-slate-500">{stage.actorDesignation}</p>
                    <p className="mt-0.5 font-mono text-[10px] text-slate-500 tabular-nums">
                      {stage.timestamp ? formatDateTime(stage.timestamp) : 'Not submitted'}
                    </p>
                  </>
                ) : (
                  <p className="text-slate-500">{statusLabel}</p>
                )}
              </div>
            </div>
          );
        })}
      </div>

      {/* Terminal Rejection / Cancellation Banner */}
      {request.status === 'Rejected' && (
        <div className="flex items-start gap-3 rounded-lg border border-red-200 bg-red-50 p-3.5 text-xs text-red-900">
          <XCircle className="mt-0.5 h-4 w-4 shrink-0 text-red-600" />
          <div className="space-y-1">
            <p className="font-semibold">
              Rejected by {request.rejected_by_name} ({request.rejected_by_designation})
              {request.rejected_at ? ` · ${formatDateTime(request.rejected_at)}` : ''}
            </p>
            <p className="text-red-800">
              Reason: {request.rejection_reason}
            </p>
            <p className="text-[11px] text-red-700">
              All reserved equipment allocations for this request were automatically released back to Available stock.
            </p>
          </div>
        </div>
      )}

      {request.status === 'Cancelled' && (
        <div className="flex items-start gap-3 rounded-lg border border-slate-300 bg-slate-50 p-3.5 text-xs text-slate-800">
          <Ban className="mt-0.5 h-4 w-4 shrink-0 text-slate-500" />
          <div className="space-y-1">
            <p className="font-semibold">
              Cancelled by {request.cancelled_by_name}
              {request.cancelled_at ? ` · ${formatDateTime(request.cancelled_at)}` : ''}
            </p>
            <p className="text-slate-600">
              Reason: {request.cancellation_reason || 'Cancelled by requester'}
            </p>
            <p className="text-[11px] text-slate-500">
              Any stock reservations and active gate passes were automatically released/voided.
            </p>
          </div>
        </div>
      )}

      {/* Immutable Approval Event Ledger */}
      {request.history && request.history.length > 0 && (
        <div className="rounded-lg border border-slate-200 bg-white">
          <div className="flex items-center justify-between border-b border-slate-100 px-4 py-2.5">
            <span className="text-xs font-semibold text-slate-700">
              Approval & Custody Event Ledger (Revision #{request.approval_revision})
            </span>
            <ShieldAlert className="h-3.5 w-3.5 text-slate-400" />
          </div>
          <div className="divide-y divide-slate-100">
            {request.history.map((entry) => (
              <div key={entry.id} className="flex flex-col gap-1 px-4 py-2.5 text-xs sm:flex-row sm:items-center sm:justify-between">
                <div className="min-w-0">
                  <p className="font-medium text-slate-900">
                    {entry.actor_name}{' '}
                    <span className="font-normal text-slate-500">
                      ({entry.actor_employee_code} · {entry.actor_role})
                    </span>
                    <span className="text-slate-400"> · </span>
                    <span className="font-mono text-[11px] text-blue-700">{entry.to_status}</span>
                    {request.approval_revision > 1 && (
                      <span className="ml-1.5 font-mono text-[10px] text-slate-500">
                        Rev #{entry.approval_revision ?? 1}
                      </span>
                    )}
                  </p>
                  {entry.notes && <p className="mt-0.5 text-slate-600">{entry.notes}</p>}
                </div>
                <span className="font-mono text-[11px] text-slate-500 tabular-nums shrink-0">
                  {formatDateTime(entry.created_at)}
                </span>
              </div>
            ))}
          </div>
        </div>
      )}
    </div>
  );
};
