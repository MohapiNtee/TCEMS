import React, { useCallback, useEffect, useState } from 'react';
import { motion } from 'motion/react';
import { ChevronDown, ChevronRight, FilterX, RefreshCw, Search, Shield } from 'lucide-react';
import { tcemsApi } from '../lib/api';
import { formatDateTime } from '../lib/roles';
import {
  TCEMS_ROLES,
  type AuditActionType,
  type AuditLogSearchItem,
  type Department,
} from '../types/tcems';

interface AuditLogsViewProps {
  token: string;
  departments?: Department[];
}

const EVENT_TYPES = [
  'ALL',
  'Identity & Roles',
  'Departments',
  'Security & Auth',
  'Inventory & Stock',
  'Requests & Approvals',
  'Gate Passes & Security',
  'Returns & Discrepancies',
  'Installations & Lifecycle',
] as const;

const AUDIT_ACTIONS: Array<{ value: 'ALL' | AuditActionType; label: string }> = [
  { value: 'ALL', label: 'All Actions' },
  { value: 'EMPLOYEE_REGISTERED', label: 'Employee Registered' },
  { value: 'ROLE_CHANGED', label: 'Role Changed' },
  { value: 'DEPARTMENT_CHANGED', label: 'Department Changed' },
  { value: 'ACCOUNT_ACTIVATED', label: 'Account Activated' },
  { value: 'ACCOUNT_DEACTIVATED', label: 'Account Deactivated' },
  { value: 'PROFILE_UPDATED', label: 'Profile Updated' },
  { value: 'DEPARTMENT_CREATED', label: 'Department Created' },
  { value: 'DEPARTMENT_UPDATED', label: 'Department Updated' },
  { value: 'DEPARTMENT_DEACTIVATED', label: 'Department Deactivated' },
  { value: 'DEPARTMENT_REACTIVATED', label: 'Department Reactivated' },
  { value: 'PASSWORD_RESET_REQUESTED', label: 'Password Reset Requested' },
  { value: 'PASSWORD_UPDATED', label: 'Password Updated' },
  { value: 'LOGIN_BLOCKED_DEACTIVATED', label: 'Blocked Deactivated Login' },
  { value: 'INVENTORY_CATEGORY_CREATED', label: 'Inventory Category Created' },
  { value: 'INVENTORY_CATEGORY_UPDATED', label: 'Inventory Category Updated' },
  { value: 'EQUIPMENT_TYPE_CREATED', label: 'Equipment Type Registered' },
  { value: 'EQUIPMENT_TYPE_UPDATED', label: 'Equipment Type Updated' },
  { value: 'INVENTORY_STOCK_RECEIVED', label: 'Inventory Stock Received' },
  { value: 'INVENTORY_STOCK_INCREASED', label: 'Inventory Stock Increased' },
  { value: 'INVENTORY_ITEM_UPDATED', label: 'Inventory Item Updated' },
  { value: 'INVENTORY_BULK_IMPORTED', label: 'Inventory Bulk Imported' },
  { value: 'EQUIPMENT_REQUEST_CREATED', label: 'Request Created' },
  { value: 'EQUIPMENT_REQUEST_UPDATED', label: 'Request Updated' },
  { value: 'EQUIPMENT_REQUEST_SUBMITTED', label: 'Request Submitted' },
  { value: 'EQUIPMENT_REQUEST_STOCK_VERIFIED', label: 'Request Stock Verified' },
  { value: 'EQUIPMENT_REQUEST_FINANCE_APPROVED', label: 'Request Finance Approved' },
  { value: 'EQUIPMENT_REQUEST_MD_APPROVED', label: 'Request MD Approved' },
  { value: 'EQUIPMENT_REQUEST_REJECTED', label: 'Request Rejected' },
  { value: 'EQUIPMENT_REQUEST_CANCELLED', label: 'Request Cancelled' },
  { value: 'EQUIPMENT_REQUEST_REOPENED', label: 'Request Reopened' },
  { value: 'GATE_PASS_GENERATED', label: 'Gate Pass Generated' },
  { value: 'GATE_PASS_VOIDED', label: 'Gate Pass Voided' },
  { value: 'GATE_PASS_EXIT_VERIFIED', label: 'Gate Pass Exit Verified' },
  { value: 'EQUIPMENT_RETURN_INITIATED', label: 'Return Initiated' },
  { value: 'EQUIPMENT_RETURN_CANCELLED', label: 'Return Cancelled' },
  { value: 'RETURN_SECURITY_VERIFIED', label: 'Return Security Verified' },
  { value: 'RETURN_STOCK_CONFIRMED', label: 'Return Stock Confirmed' },
  { value: 'RETURN_DISCREPANCY_RECORDED', label: 'Discrepancy Recorded' },
  { value: 'RETURN_DISCREPANCY_RESOLVED', label: 'Discrepancy Resolved' },
  { value: 'EQUIPMENT_INSTALLED', label: 'Equipment Installed' },
  { value: 'EQUIPMENT_ACTIVATED', label: 'Equipment Activated' },
  { value: 'OVERDUE_RETURN_ALERTED', label: 'Overdue Return Alerted' },
];

export const AuditLogsView: React.FC<AuditLogsViewProps> = ({ token, departments = [] }) => {
  const [logs, setLogs] = useState<AuditLogSearchItem[]>([]);
  const [loading, setLoading] = useState(true);
  const [errorMsg, setErrorMsg] = useState<string | null>(null);

  const [actionFilter, setActionFilter] = useState<'ALL' | AuditActionType>('ALL');
  const [eventTypeFilter, setEventTypeFilter] = useState<string>('ALL');
  const [roleFilter, setRoleFilter] = useState<string>('ALL');
  const [departmentFilter, setDepartmentFilter] = useState<string>('ALL');
  const [employeeQuery, setEmployeeQuery] = useState('');
  const [recordRefQuery, setRecordRefQuery] = useState('');
  const [dateFrom, setDateFrom] = useState('');
  const [dateTo, setDateTo] = useState('');
  const [search, setSearch] = useState('');
  const [expandedId, setExpandedId] = useState<string | null>(null);

  const loadLogs = useCallback(async () => {
    setLoading(true);
    setErrorMsg(null);
    try {
      const res = await tcemsApi.getAuditLogs(token, {
        action: actionFilter,
        event_type: eventTypeFilter,
        role: roleFilter,
        department_id: departmentFilter,
        employee: employeeQuery.trim() || undefined,
        record_ref: recordRefQuery.trim() || undefined,
        date_from: dateFrom || undefined,
        date_to: dateTo || undefined,
        search: search.trim() || undefined,
        limit: 200,
      });
      setLogs(res.logs);
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : 'Unable to load audit logs.');
    } finally {
      setLoading(false);
    }
  }, [
    token,
    actionFilter,
    eventTypeFilter,
    roleFilter,
    departmentFilter,
    employeeQuery,
    recordRefQuery,
    dateFrom,
    dateTo,
    search,
  ]);

  useEffect(() => {
    loadLogs();
  }, [actionFilter, eventTypeFilter, roleFilter, departmentFilter, dateFrom, dateTo]);

  const handleSearchSubmit = (e: React.FormEvent) => {
    e.preventDefault();
    loadLogs();
  };

  const handleClearFilters = () => {
    setActionFilter('ALL');
    setEventTypeFilter('ALL');
    setRoleFilter('ALL');
    setDepartmentFilter('ALL');
    setEmployeeQuery('');
    setRecordRefQuery('');
    setDateFrom('');
    setDateTo('');
    setSearch('');
  };

  const hasActiveFilters =
    actionFilter !== 'ALL' ||
    eventTypeFilter !== 'ALL' ||
    roleFilter !== 'ALL' ||
    departmentFilter !== 'ALL' ||
    Boolean(employeeQuery || recordRefQuery || dateFrom || dateTo || search);

  return (
    <motion.div
      initial={{ opacity: 0, y: 6 }}
      animate={{ opacity: 1, y: 0 }}
      transition={{ duration: 0.25, ease: [0.16, 1, 0.3, 1] }}
      className="space-y-6"
    >
      <div className="tcems-page-heading flex flex-col gap-4 sm:flex-row sm:items-center sm:justify-between">
        <div>
          <h1 className="font-display text-2xl font-semibold tracking-tight text-slate-900">
            Security & Governance Audit Trail
          </h1>
          <p className="mt-1 text-sm text-slate-600">
            Immutable PostgreSQL ledger covering identity governance, inventory custody, requests, gate passes, returns, and installations.
          </p>
        </div>

        <div className="flex items-center gap-2 shrink-0">
          {hasActiveFilters && (
            <button
              type="button"
              onClick={handleClearFilters}
              className="inline-flex items-center gap-1.5 rounded-lg border border-slate-200 bg-white px-3 py-2 text-xs font-medium text-slate-600 transition-colors hover:bg-slate-50 whitespace-nowrap"
            >
              <FilterX className="h-3.5 w-3.5" />
              Reset Filters
            </button>
          )}
          <button
            type="button"
            onClick={() => loadLogs()}
            className="inline-flex items-center gap-2 rounded-lg border border-slate-200 bg-white px-4 py-2 text-xs font-medium text-slate-700 transition-colors hover:bg-slate-50 whitespace-nowrap shrink-0"
          >
            <RefreshCw className={`h-3.5 w-3.5 ${loading ? 'animate-spin' : ''}`} />
            Refresh Ledger
          </button>
        </div>
      </div>

      {/* Multi-Facet Search & Filter Bar */}
      <form
        onSubmit={handleSearchSubmit}
        className="space-y-3 rounded-xl border border-slate-200 bg-white p-4"
      >
        <div className="grid grid-cols-1 gap-3 md:grid-cols-2 lg:grid-cols-4">
          <div className="relative">
            <Search className="pointer-events-none absolute top-1/2 left-3 h-4 w-4 -translate-y-1/2 text-slate-400" />
            <input
              type="search"
              value={search}
              onChange={(e) => setSearch(e.target.value)}
              placeholder="Search event summary or email..."
              className="h-9 w-full rounded-lg border border-slate-200 bg-slate-50 pr-3 pl-9 text-xs text-slate-900 placeholder:text-slate-400 focus:border-blue-600 focus:bg-white focus:outline-none"
            />
          </div>

          <input
            type="text"
            value={employeeQuery}
            onChange={(e) => setEmployeeQuery(e.target.value)}
            placeholder="Employee name, code, or email..."
            aria-label="Filter by employee"
            className="h-9 w-full rounded-lg border border-slate-200 bg-slate-50 px-3 text-xs text-slate-900 placeholder:text-slate-400 focus:border-blue-600 focus:bg-white focus:outline-none"
          />

          <input
            type="text"
            value={recordRefQuery}
            onChange={(e) => setRecordRefQuery(e.target.value)}
            placeholder="Record ref (TC-REQ-, TC-GP-, TC-AST-)..."
            aria-label="Filter by record reference"
            className="h-9 w-full rounded-lg border border-slate-200 bg-slate-50 px-3 font-mono text-xs text-slate-900 placeholder:font-sans placeholder:text-slate-400 focus:border-blue-600 focus:bg-white focus:outline-none"
          />

          <div className="flex items-center gap-2">
            <select
              aria-label="Filter by event type category"
              value={eventTypeFilter}
              onChange={(e) => setEventTypeFilter(e.target.value)}
              className="h-9 flex-1 rounded-lg border border-slate-200 bg-white px-2.5 text-xs font-medium text-slate-700 focus:border-blue-600 focus:outline-none"
            >
              {EVENT_TYPES.map((t) => (
                <option key={t} value={t}>
                  {t === 'ALL' ? 'All Event Types' : t}
                </option>
              ))}
            </select>
            <button
              type="submit"
              className="h-9 rounded-lg bg-[#0F172A] px-3.5 text-xs font-medium text-white hover:bg-[#1E293B] whitespace-nowrap shrink-0"
            >
              Apply
            </button>
          </div>
        </div>

        <div className="grid grid-cols-1 gap-3 border-t border-slate-100 pt-3 sm:grid-cols-2 lg:grid-cols-5">
          <select
            aria-label="Filter by action"
            value={actionFilter}
            onChange={(e) => setActionFilter(e.target.value as 'ALL' | AuditActionType)}
            className="h-9 rounded-lg border border-slate-200 bg-white px-2.5 text-xs font-medium text-slate-700 focus:border-blue-600 focus:outline-none"
          >
            {AUDIT_ACTIONS.map((opt) => (
              <option key={opt.value} value={opt.value}>
                {opt.label}
              </option>
            ))}
          </select>

          <select
            aria-label="Filter by role"
            value={roleFilter}
            onChange={(e) => setRoleFilter(e.target.value)}
            className="h-9 rounded-lg border border-slate-200 bg-white px-2.5 text-xs font-medium text-slate-700 focus:border-blue-600 focus:outline-none"
          >
            <option value="ALL">All Roles</option>
            {TCEMS_ROLES.map((role) => (
              <option key={role} value={role}>
                {role}
              </option>
            ))}
          </select>

          <select
            aria-label="Filter by department"
            value={departmentFilter}
            onChange={(e) => setDepartmentFilter(e.target.value)}
            className="h-9 rounded-lg border border-slate-200 bg-white px-2.5 text-xs font-medium text-slate-700 focus:border-blue-600 focus:outline-none"
          >
            <option value="ALL">All Departments</option>
            {departments.map((dept) => (
              <option key={dept.id} value={dept.id}>
                {dept.code} · {dept.name}
              </option>
            ))}
          </select>

          <div className="flex items-center gap-2">
            <label htmlFor="audit-date-from" className="text-[11px] font-medium text-slate-500 shrink-0">
              From
            </label>
            <input
              id="audit-date-from"
              type="date"
              value={dateFrom}
              onChange={(e) => setDateFrom(e.target.value)}
              className="h-9 w-full rounded-lg border border-slate-200 bg-white px-2.5 text-xs text-slate-700 focus:border-blue-600 focus:outline-none"
            />
          </div>

          <div className="flex items-center gap-2">
            <label htmlFor="audit-date-to" className="text-[11px] font-medium text-slate-500 shrink-0">
              To
            </label>
            <input
              id="audit-date-to"
              type="date"
              value={dateTo}
              onChange={(e) => setDateTo(e.target.value)}
              className="h-9 w-full rounded-lg border border-slate-200 bg-white px-2.5 text-xs text-slate-700 focus:border-blue-600 focus:outline-none"
            />
          </div>
        </div>
      </form>

      {errorMsg && (
        <div role="alert" className="rounded-lg border border-red-200 bg-red-50 px-4 py-3 text-xs text-red-800">
          {errorMsg}
        </div>
      )}

      {/* Immutable Ledger Table */}
      <div className="overflow-hidden rounded-xl border border-slate-200 bg-white">
        <div className="flex items-center justify-between border-b border-slate-100 px-4 py-2.5 text-xs text-slate-500">
          <span>
            Showing <strong className="text-slate-900 tabular-nums">{logs.length}</strong> immutable audit entries
          </span>
          <span className="font-mono text-[11px] text-slate-400">Append-only · UPDATE/DELETE blocked</span>
        </div>
        <div className="overflow-x-auto">
          <table className="w-full text-left text-sm">
            <thead>
              <tr className="border-b border-slate-200 bg-slate-50/70 text-xs text-slate-500">
                <th className="px-4 py-3 font-medium">Timestamp</th>
                <th className="px-4 py-3 font-medium">Category & Action</th>
                <th className="px-4 py-3 font-medium">Actor</th>
                <th className="px-4 py-3 font-medium">Department / Ref</th>
                <th className="px-4 py-3 font-medium">Summary</th>
                <th className="px-4 py-3 text-right font-medium">State Diff</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-slate-100">
              {loading ? (
                Array.from({ length: 6 }).map((_, idx) => (
                  <tr key={idx}>
                    <td className="px-4 py-3.5"><div className="h-4 w-32 animate-pulse rounded bg-slate-100" /></td>
                    <td className="px-4 py-3.5"><div className="h-4 w-36 animate-pulse rounded bg-slate-100" /></td>
                    <td className="px-4 py-3.5"><div className="h-4 w-40 animate-pulse rounded bg-slate-100" /></td>
                    <td className="px-4 py-3.5"><div className="h-4 w-28 animate-pulse rounded bg-slate-100" /></td>
                    <td className="px-4 py-3.5"><div className="h-4 w-64 animate-pulse rounded bg-slate-100" /></td>
                    <td className="px-4 py-3.5"><div className="ml-auto h-4 w-12 animate-pulse rounded bg-slate-100" /></td>
                  </tr>
                ))
              ) : logs.length === 0 ? (
                <tr>
                  <td colSpan={6} className="px-4 py-12 text-center">
                    <Shield className="mx-auto h-6 w-6 text-slate-300" />
                    <p className="mt-2 text-sm font-medium text-slate-900">No audit records match your filter</p>
                    <p className="mt-1 text-xs text-slate-500">
                      Adjust employee, role, department, event type, record reference, or date filters to inspect earlier events.
                    </p>
                  </td>
                </tr>
              ) : (
                logs.map((log) => {
                  const hasDiff = Boolean(log.previous_values || log.new_values);
                  const isExpanded = expandedId === log.id;
                  return (
                    <React.Fragment key={log.id}>
                      <tr className="transition-colors hover:bg-slate-50/75">
                        <td className="px-4 py-3 font-mono text-xs text-slate-500 tabular-nums whitespace-nowrap">
                          {formatDateTime(log.created_at)}
                        </td>
                        <td className="px-4 py-3 text-xs whitespace-nowrap">
                          {log.event_type && (
                            <div className="text-[11px] font-medium text-slate-500">{log.event_type}</div>
                          )}
                          <div className="font-mono font-medium text-blue-800">{log.action}</div>
                        </td>
                        <td className="px-4 py-3 text-xs">
                          <div className="font-medium text-slate-900">
                            {log.actor_name && log.actor_name !== log.actor_email
                              ? log.actor_name
                              : log.actor_email}
                          </div>
                          <div className="text-slate-500">
                            {log.actor_email} · {log.actor_role}
                          </div>
                        </td>
                        <td className="px-4 py-3 text-xs whitespace-nowrap">
                          <div className="text-slate-700">{log.department_name || '—'}</div>
                          {log.record_ref && (
                            <div className="font-mono text-[11px] text-blue-700">{log.record_ref}</div>
                          )}
                        </td>
                        <td className="px-4 py-3 text-xs leading-relaxed text-slate-700">
                          {log.summary}
                        </td>
                        <td className="px-4 py-3 text-right whitespace-nowrap">
                          {hasDiff ? (
                            <button
                              type="button"
                              onClick={() => setExpandedId(isExpanded ? null : log.id)}
                              className="inline-flex items-center gap-1 text-xs font-medium text-blue-700 hover:text-blue-800"
                            >
                              {isExpanded ? <ChevronDown className="h-3.5 w-3.5" /> : <ChevronRight className="h-3.5 w-3.5" />}
                              Inspect
                            </button>
                          ) : (
                            <span className="text-xs text-slate-400">—</span>
                          )}
                        </td>
                      </tr>
                      {isExpanded && hasDiff && (
                        <tr className="bg-slate-50/80">
                          <td colSpan={6} className="px-6 py-4">
                            <div className="grid grid-cols-1 gap-4 md:grid-cols-2">
                              <div>
                                <p className="mb-1 text-xs font-semibold text-slate-500">Previous Values</p>
                                <pre className="overflow-x-auto rounded-lg border border-slate-200 bg-white p-3 font-mono text-xs text-slate-700">
                                  {JSON.stringify(log.previous_values || {}, null, 2)}
                                </pre>
                              </div>
                              <div>
                                <p className="mb-1 text-xs font-semibold text-slate-500">New Values</p>
                                <pre className="overflow-x-auto rounded-lg border border-slate-200 bg-white p-3 font-mono text-xs text-slate-700">
                                  {JSON.stringify(log.new_values || {}, null, 2)}
                                </pre>
                              </div>
                            </div>
                          </td>
                        </tr>
                      )}
                    </React.Fragment>
                  );
                })
              )}
            </tbody>
          </table>
        </div>
      </div>
    </motion.div>
  );
};
