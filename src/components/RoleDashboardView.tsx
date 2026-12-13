import React, { useCallback, useEffect, useState } from 'react';
import { motion } from 'motion/react';
import {
  AlertTriangle,
  ArrowUpRight,
  BarChart3,
  Building2,
  CheckCircle2,
  ClipboardList,
  Clock,
  Cpu,
  FileText,
  FilterX,
  Package,
  QrCode,
  RotateCcw,
  ShieldCheck,
  Users,
  Wrench,
} from 'lucide-react';
import { tcemsApi } from '../lib/api';
import { ROLE_METADATA, formatDateTime } from '../lib/roles';
import type {
  ActiveRoute,
  DashboardSummary,
  Department,
  Employee,
  Phase4DashboardData,
  ReportFilterState,
  ReportKey,
  RequestWorkflowSummary,
} from '../types/tcems';

interface RoleDashboardViewProps {
  token: string;
  employee: Employee;
  departments: Department[];
  summary: DashboardSummary | null;
  requestSummary?: RequestWorkflowSummary | null;
  loading: boolean;
  onNavigate: (route: ActiveRoute) => void;
  onOpenReport?: (
    reportKey: ReportKey,
    filters?: ReportFilterState,
    tab?: 'reports' | 'intelligence'
  ) => void;
}

export const RoleDashboardView: React.FC<RoleDashboardViewProps> = ({
  token,
  employee,
  departments,
  summary,
  requestSummary,
  loading,
  onNavigate,
  onOpenReport,
}) => {
  const roleInfo = ROLE_METADATA[employee.role];
  const welcome = {
    Administrator: 'Manage employees, equipment and system settings in one place.',
    Requester: 'Request equipment, follow approvals and arrange returns.',
    Technician: 'Track your equipment, record installations and arrange returns.',
    'Stock Controller': 'Check stock, prepare equipment for release and record returns.',
    'Finance Manager': 'Review equipment requests and monitor stock and returns.',
    'Managing Director': 'Review final approvals and keep track of company equipment.',
    'Security Officer': 'Verify gate passes and record equipment leaving or returning to the premises.',
  }[employee.role];
  const isAdmin = employee.role === 'Administrator';
  const isAuditViewer = employee.role === 'Administrator' || employee.role === 'Security Officer';
  const isExecutiveViewer =
    employee.role === 'Administrator' ||
    employee.role === 'Managing Director' ||
    employee.role === 'Security Officer';
  const isSecurityGateUser =
    employee.role === 'Security Officer' ||
    employee.role === 'Administrator' ||
    employee.role === 'Managing Director';
  const isOversightRole =
    employee.role === 'Administrator' ||
    employee.role === 'Managing Director' ||
    employee.role === 'Finance Manager' ||
    employee.role === 'Stock Controller';
  const isRequester = employee.role === 'Requester';
  const canFilterDept = !isRequester;
  const deptActive = employee.department?.is_active !== false;

  const [dateFrom, setDateFrom] = useState('');
  const [dateTo, setDateTo] = useState('');
  const [departmentFilter, setDepartmentFilter] = useState('ALL');
  const [phase4Dash, setPhase4Dash] = useState<Phase4DashboardData | null>(null);
  const [dashLoading, setDashLoading] = useState(true);
  const [dashError, setDashError] = useState<string | null>(null);

  const loadPhase4Dashboard = useCallback(async () => {
    setDashLoading(true);
    setDashError(null);
    try {
      const res = await tcemsApi.getPhase4Dashboard(token, {
        date_from: dateFrom || undefined,
        date_to: dateTo || undefined,
        department_id: departmentFilter !== 'ALL' ? departmentFilter : undefined,
      });
      setPhase4Dash(res);
    } catch (err) {
      setDashError(err instanceof Error ? err.message : 'Unable to load management dashboard metrics.');
    } finally {
      setDashLoading(false);
    }
  }, [token, dateFrom, dateTo, departmentFilter]);

  useEffect(() => {
    loadPhase4Dashboard();
  }, [loadPhase4Dashboard]);

  const drillToReport = (reportKey: ReportKey, extraFilters: ReportFilterState = {}) => {
    if (onOpenReport) {
      onOpenReport(reportKey, {
        date_from: dateFrom || undefined,
        date_to: dateTo || undefined,
        department_id: departmentFilter !== 'ALL' ? departmentFilter : undefined,
        ...extraFilters,
      });
    } else {
      onNavigate('reports');
    }
  };

  const maxStageCount = Math.max(
    ...(phase4Dash?.request_stages_chart || []).map((s) => s.count),
    1
  );
  const maxDeptRequests = Math.max(
    ...(phase4Dash?.department_usage || []).map((d) => Math.max(d.total_requests, d.active_field_units)),
    1
  );
  const maxMonthMovements = Math.max(
    ...(phase4Dash?.monthly_movements_chart || []).map((m) => m.total_events),
    1
  );

  return (
    <motion.div
      initial={{ opacity: 0, y: 6 }}
      animate={{ opacity: 1, y: 0 }}
      transition={{ duration: 0.25, ease: [0.16, 1, 0.3, 1] }}
      className="tcems-dashboard space-y-6"
    >
      {/* Role Header & Operational Context */}
      <section className="tcems-welcome rounded-2xl border border-[#E9DED4] bg-white p-5 sm:p-7">
        <div className="flex min-w-0 flex-col gap-5">
          <div className="max-w-3xl min-w-0 space-y-2">
            <div className="flex flex-wrap items-center gap-2 text-xs text-slate-500">
              <span className="rounded-full bg-[#FFF0E4] px-3 py-1 font-semibold text-[#963A0A]">{employee.role}</span>
              <span aria-hidden="true">·</span>
              <span className="font-mono tabular-nums">{employee.employee_code}</span>
              <span aria-hidden="true">·</span>
              <span>{employee.department?.name || 'Assigned Department'}</span>
            </div>
            <h1 className="font-display text-2xl font-semibold tracking-tight text-balance text-slate-900 sm:text-[1.75rem]">
              Welcome, {employee.full_name.split(/\s+/)[0]}
            </h1>
            <p className="text-sm leading-relaxed text-slate-600">
              {welcome}
            </p>
          </div>

          <div className="tcems-quick-actions flex min-w-0 flex-wrap items-center gap-2 border-t border-[#E9DED4] pt-4">
            {isAdmin && (
              <button
                type="button"
                onClick={() => onNavigate('employees')}
                className="inline-flex items-center gap-2 rounded-lg bg-[#0F172A] px-4 py-2.5 text-xs font-medium text-white transition-colors hover:bg-[#1E293B] whitespace-nowrap shrink-0"
              >
                <Users className="h-4 w-4" />
                Manage Employees
              </button>
            )}
            <button
              type="button"
              onClick={() => onNavigate('requests')}
              className="inline-flex items-center gap-2 rounded-lg bg-[#2563EB] px-4 py-2.5 text-xs font-medium text-white transition-colors hover:bg-[#1D4ED8] whitespace-nowrap shrink-0"
            >
              <ClipboardList className="h-4 w-4" />
              {requestSummary && requestSummary.myActionRequiredCount > 0
                ? `Action Queue (${requestSummary.myActionRequiredCount})`
                : 'Equipment Requests'}
            </button>
            <button
              type="button"
              onClick={() => onNavigate('reports')}
              className="inline-flex items-center gap-2 rounded-lg border border-slate-200 bg-white px-4 py-2.5 text-xs font-medium text-slate-700 transition-colors hover:bg-slate-50 whitespace-nowrap shrink-0"
            >
              <BarChart3 className="h-4 w-4 text-blue-700" />
              Reports & Insights
            </button>
            {isSecurityGateUser && (
              <button
                type="button"
                onClick={() => onNavigate('gate-passes')}
                className="inline-flex items-center gap-2 rounded-lg border border-slate-200 bg-white px-4 py-2.5 text-xs font-medium text-slate-700 transition-colors hover:bg-slate-50 whitespace-nowrap shrink-0"
              >
                <QrCode className="h-4 w-4 text-blue-700" />
                Gate Passes & Exit
              </button>
            )}
            <button
              type="button"
              onClick={() => onNavigate('returns')}
              className="inline-flex items-center gap-2 rounded-lg border border-slate-200 bg-white px-4 py-2.5 text-xs font-medium text-slate-700 transition-colors hover:bg-slate-50 whitespace-nowrap shrink-0"
            >
              <RotateCcw className="h-4 w-4 text-blue-700" />
              Equipment Returns
            </button>
            {employee.role === 'Technician' && (
              <button
                type="button"
                onClick={() => onNavigate('installations')}
                className="inline-flex items-center gap-2 rounded-lg border border-slate-200 bg-white px-4 py-2.5 text-xs font-medium text-slate-700 transition-colors hover:bg-slate-50 whitespace-nowrap shrink-0"
              >
                <Cpu className="h-4 w-4 text-blue-700" />
                Installation Close-out
              </button>
            )}
            <button
              type="button"
              onClick={() => onNavigate('outstanding-equipment')}
              className="inline-flex items-center gap-2 rounded-lg border border-slate-200 bg-white px-4 py-2.5 text-xs font-medium text-slate-700 transition-colors hover:bg-slate-50 whitespace-nowrap shrink-0"
            >
              <AlertTriangle className="h-4 w-4 text-blue-700" />
              Outstanding Equipment
            </button>
            <button
              type="button"
              onClick={() => onNavigate('inventory')}
              className="inline-flex items-center gap-2 rounded-lg border border-slate-200 bg-white px-4 py-2.5 text-xs font-medium text-slate-700 transition-colors hover:bg-slate-50 whitespace-nowrap shrink-0"
            >
              {employee.role === 'Stock Controller'
                ? 'Manage Inventory'
                : isOversightRole
                  ? 'Inventory Oversight'
                  : 'Equipment Catalog'}
              <ArrowUpRight className="h-4 w-4 text-blue-700" />
            </button>
            {isAuditViewer && (
              <button
                type="button"
                onClick={() => onNavigate('audit-logs')}
                className="inline-flex items-center gap-2 rounded-lg border border-slate-200 bg-white px-4 py-2.5 text-xs font-medium text-slate-700 transition-colors hover:bg-slate-50 whitespace-nowrap shrink-0"
              >
                <FileText className="h-4 w-4 text-blue-700" />
                Audit Logs
              </button>
            )}
          </div>
        </div>
      </section>

      {/* ===================================================================== */}
      {/* PHASE 4: INTERACTIVE MANAGEMENT & OPERATIONAL INTELLIGENCE DASHBOARD  */}
      {/* ===================================================================== */}
      <section aria-label="Management Analytics Dashboard" className="space-y-5">
        <div className="flex flex-col gap-3 rounded-xl border border-slate-200 bg-white p-4 sm:flex-row sm:items-center sm:justify-between">
          <div>
            <h2 className="font-display text-base font-semibold text-slate-900">
              Equipment at a glance
            </h2>
            <p className="mt-0.5 text-xs text-slate-500">
              {isRequester ? 'Track your requests, returns and equipment. Select a card to see details.' : 'Track stock, approvals, installations, returns and overdue equipment. Select a card to see details.'}
            </p>
          </div>

          <div className="flex min-w-0 flex-wrap items-center gap-2">
            <div className="flex items-center gap-1.5">
              <label htmlFor="dash-from" className="text-[11px] font-medium text-slate-500">
                From
              </label>
              <input
                id="dash-from"
                type="date"
                value={dateFrom}
                onChange={(e) => setDateFrom(e.target.value)}
                className="h-8 rounded-lg border border-slate-200 bg-slate-50 px-2 text-xs text-slate-700 focus:border-blue-600 focus:bg-white focus:outline-none"
              />
            </div>
            <div className="flex items-center gap-1.5">
              <label htmlFor="dash-to" className="text-[11px] font-medium text-slate-500">
                To
              </label>
              <input
                id="dash-to"
                type="date"
                value={dateTo}
                onChange={(e) => setDateTo(e.target.value)}
                className="h-8 rounded-lg border border-slate-200 bg-slate-50 px-2 text-xs text-slate-700 focus:border-blue-600 focus:bg-white focus:outline-none"
              />
            </div>
            {canFilterDept && (
              <select
                aria-label="Filter dashboard by department"
                value={departmentFilter}
                onChange={(e) => setDepartmentFilter(e.target.value)}
                className="h-8 rounded-lg border border-slate-200 bg-slate-50 px-2.5 text-xs text-slate-700 focus:border-blue-600 focus:bg-white focus:outline-none"
              >
                <option value="ALL">All Departments</option>
                {departments.map((d) => (
                  <option key={d.id} value={d.id}>
                    {d.code} · {d.name}
                  </option>
                ))}
              </select>
            )}
            {(dateFrom || dateTo || departmentFilter !== 'ALL') && (
              <button
                type="button"
                onClick={() => {
                  setDateFrom('');
                  setDateTo('');
                  setDepartmentFilter('ALL');
                }}
                className="inline-flex h-8 items-center gap-1 rounded-lg border border-slate-200 bg-white px-2.5 text-xs font-medium text-slate-600 hover:bg-slate-50"
              >
                <FilterX className="h-3.5 w-3.5" />
                Clear
              </button>
            )}
          </div>
        </div>

        {dashError && (
          <div role="alert" className="rounded-lg border border-red-200 bg-red-50 px-4 py-3 text-xs text-red-800">
            {dashError}
          </div>
        )}

        {phase4Dash?.migrationRequired ? (
          <div className="rounded-xl border border-amber-200 bg-amber-50 p-4 text-xs text-amber-900">
            Run <span className="font-mono font-medium">supabase/migrations/007_reporting_and_analytics.sql</span> to activate management analytics and reporting charts.
          </div>
        ) : (
          phase4Dash && (
            <>
              {/* Inventory Lifecycle Buckets (Clickable KPI Cards) */}
              {phase4Dash.inventory.scope === 'warehouse' && (
                <div className="tcems-stock-grid grid gap-3">
                  {[
                    {
                      label: 'Total Equipment',
                      value: phase4Dash.inventory.total_equipment_units ?? 0,
                      sub: `${phase4Dash.inventory.active_asset_records ?? 0} records`,
                      accent: 'text-slate-900',
                      onClick: () => drillToReport('inventory_stock'),
                    },
                    {
                      label: 'Available',
                      value: phase4Dash.inventory.available_units ?? 0,
                      sub: 'Ready in stock',
                      accent: 'text-emerald-700',
                      onClick: () => drillToReport('inventory_stock', { status: 'Available' }),
                    },
                    {
                      label: 'Reserved',
                      value: phase4Dash.inventory.reserved_units ?? 0,
                      sub: 'Approval hold',
                      accent: 'text-blue-700',
                      onClick: () => drillToReport('inventory_stock', { status: 'Reserved' }),
                    },
                    {
                      label: 'Released',
                      value: phase4Dash.inventory.released_units ?? 0,
                      sub: 'Field transit',
                      accent: 'text-cyan-800',
                      onClick: () => drillToReport('outstanding_overdue'),
                    },
                    {
                      label: 'Installed',
                      value: phase4Dash.inventory.installed_units ?? 0,
                      sub: 'Active at site',
                      accent: 'text-indigo-700',
                      onClick: () => drillToReport('installation_activation'),
                    },
                    {
                      label: 'Pending Return',
                      value: phase4Dash.inventory.pending_return_units ?? 0,
                      sub: 'Return transit',
                      accent: 'text-amber-700',
                      onClick: () => drillToReport('returns_discrepancies'),
                    },
                    {
                      label: 'Maintenance',
                      value: phase4Dash.inventory.under_maintenance_units ?? 0,
                      sub: 'In servicing',
                      accent: 'text-amber-800',
                      onClick: () => drillToReport('faulty_maintenance', { status: 'Under Maintenance' }),
                    },
                    {
                      label: 'Faulty',
                      value: phase4Dash.inventory.faulty_units ?? 0,
                      sub: 'Defect hold',
                      accent: 'text-red-700',
                      onClick: () => drillToReport('faulty_maintenance', { status: 'Faulty' }),
                    },
                  ].map((card) => (
                    <button
                      key={card.label}
                      type="button"
                      onClick={card.onClick}
                      className="group tcems-kpi min-w-0 rounded-2xl border border-slate-200 bg-white p-4 text-left transition-all hover:border-[#F47B20] hover:shadow-sm"
                    >
                      <div className="flex items-center justify-between">
                        <p className="text-[11px] font-medium text-slate-500">{card.label}</p>
                        <ArrowUpRight className="h-3 w-3 text-slate-300 transition-colors group-hover:text-blue-600" />
                      </div>
                      <p className={`font-display mt-1.5 text-xl font-semibold tabular-nums ${card.accent}`}>
                        {dashLoading ? '—' : card.value}
                      </p>
                      <p className="mt-1 text-xs text-slate-500">{card.sub}</p>
                    </button>
                  ))}
                </div>
              )}

              {/* Clickable Equipment Requests, Returns, Overdue & Installation Performance Cards */}
              <div className="grid grid-cols-1 gap-4 sm:grid-cols-2 lg:grid-cols-4">
                <button
                  type="button"
                  onClick={() => drillToReport('requests_approvals')}
                  className="group tcems-kpi min-w-0 rounded-2xl border border-slate-200 bg-white p-5 text-left transition-all hover:border-[#F47B20] hover:shadow-sm"
                >
                  <div className="flex items-center justify-between">
                    <span className="text-xs font-medium text-slate-500">Equipment Requests</span>
                    <ClipboardList className="h-4 w-4 text-blue-600" />
                  </div>
                  <p className="font-display mt-2 text-2xl font-semibold text-slate-900 tabular-nums">
                    {phase4Dash.requests.approved_count} Approved
                  </p>
                  <p className="mt-1 text-xs text-slate-500 tabular-nums">
                    {phase4Dash.requests.rejected_count} rejected · {phase4Dash.requests.cancelled_count} cancelled ·{' '}
                    {phase4Dash.requests.awaiting_management_action_count} awaiting action
                  </p>
                </button>

                <button
                  type="button"
                  onClick={() => drillToReport('returns_discrepancies')}
                  className="group tcems-kpi min-w-0 rounded-2xl border border-slate-200 bg-white p-5 text-left transition-all hover:border-[#F47B20] hover:shadow-sm"
                >
                  <div className="flex items-center justify-between">
                    <span className="text-xs font-medium text-slate-500">Equipment Returns</span>
                    <RotateCcw className="h-4 w-4 text-emerald-600" />
                  </div>
                  <p className="font-display mt-2 text-2xl font-semibold text-slate-900 tabular-nums">
                    {phase4Dash.returns.completed_count} Completed
                  </p>
                  <p className="mt-1 text-xs text-slate-500 tabular-nums">
                    {phase4Dash.returns.pending_count} pending · {phase4Dash.returns.open_discrepancies_count} open discrepancies
                  </p>
                </button>

                <button
                  type="button"
                  onClick={() => drillToReport('outstanding_overdue', { overdue_only: true })}
                  className="group tcems-kpi min-w-0 rounded-2xl border border-slate-200 bg-white p-5 text-left transition-all hover:border-[#F47B20] hover:shadow-sm"
                >
                  <div className="flex items-center justify-between">
                    <span className="text-xs font-medium text-slate-500">Outstanding Equipment</span>
                    <Clock className="h-4 w-4 text-amber-600" />
                  </div>
                  <p className="font-display mt-2 text-2xl font-semibold text-slate-900 tabular-nums">
                    {phase4Dash.outstanding.outstanding_units} Units Out
                  </p>
                  <p className="mt-1 text-xs text-red-700 tabular-nums">
                    {phase4Dash.outstanding.overdue_units} overdue units ({phase4Dash.outstanding.overdue_allocations_count} allocations)
                  </p>
                </button>

                {phase4Dash.installations.total_installations !== null ? (
                  <button
                    type="button"
                    onClick={() => drillToReport('installation_activation')}
                    className="group tcems-kpi min-w-0 rounded-2xl border border-slate-200 bg-white p-5 text-left transition-all hover:border-[#F47B20] hover:shadow-sm"
                  >
                    <div className="flex items-center justify-between">
                      <span className="text-xs font-medium text-slate-500">Installation & Activation</span>
                      <Cpu className="h-4 w-4 text-indigo-600" />
                    </div>
                    <p className="font-display mt-2 text-2xl font-semibold text-slate-900 tabular-nums">
                      {phase4Dash.installations.activation_rate_pct ?? 0}% Activated
                    </p>
                    <p className="mt-1 text-xs text-slate-500 tabular-nums">
                      {phase4Dash.installations.completed_activated_count} / {phase4Dash.installations.total_installations} sites ·{' '}
                      {phase4Dash.installations.total_installed_units} units
                    </p>
                  </button>
                ) : (
                  <button
                    type="button"
                    onClick={() => onNavigate('inventory')}
                    className="group tcems-kpi min-w-0 rounded-2xl border border-slate-200 bg-white p-5 text-left transition-all hover:border-[#F47B20] hover:shadow-sm"
                  >
                    <div className="flex items-center justify-between">
                      <span className="text-xs font-medium text-slate-500">Catalog Availability</span>
                      <Package className="h-4 w-4 text-blue-600" />
                    </div>
                    <p className="font-display mt-2 text-2xl font-semibold text-slate-900 tabular-nums">
                      {phase4Dash.inventory.available_units ?? 0} Units Ready
                    </p>
                    <p className="mt-1 text-xs text-slate-500">
                      Available for approved departmental requests
                    </p>
                  </button>
                )}
              </div>

              {/* Interactive Charts Row */}
              <div className="grid grid-cols-1 gap-6 lg:grid-cols-12">
                {/* Chart 1: Requests by Approval Stage */}
                <div className="rounded-xl border border-slate-200 bg-white p-5 lg:col-span-6">
                  <div className="flex items-center justify-between border-b border-slate-100 pb-3">
                    <div>
                      <h3 className="font-display text-sm font-semibold text-slate-900">
                        Equipment Requests by Approval Stage
                      </h3>
                      <p className="mt-0.5 text-[11px] text-slate-500">
                        Click any stage bar to filter the Requests & Approvals Report.
                      </p>
                    </div>
                    <button
                      type="button"
                      onClick={() => drillToReport('requests_approvals')}
                      className="text-xs font-medium text-blue-700 hover:text-blue-800"
                    >
                      View Report
                    </button>
                  </div>
                  <div className="mt-4 space-y-2.5">
                    {phase4Dash.request_stages_chart.map((bar) => {
                      const widthPct = Math.round((bar.count / maxStageCount) * 100);
                      const colorClass =
                        bar.stage === 'Released'
                          ? 'bg-emerald-600'
                          : bar.stage === 'Rejected'
                            ? 'bg-red-500'
                            : bar.stage === 'Cancelled'
                              ? 'bg-slate-400'
                              : bar.stage === 'Awaiting Security Verification'
                                ? 'bg-cyan-600'
                                : 'bg-blue-600';
                      return (
                        <button
                          key={bar.stage}
                          type="button"
                          onClick={() => drillToReport('requests_approvals', { status: bar.stage })}
                          className="block w-full text-left group"
                        >
                          <div className="flex items-center justify-between text-xs">
                            <span className="font-medium text-slate-700 group-hover:text-blue-700">
                              {bar.stage}
                            </span>
                            <span className="font-mono font-semibold text-slate-900 tabular-nums">
                              {bar.count}
                            </span>
                          </div>
                          <div className="mt-1 h-2 w-full overflow-hidden rounded-full bg-slate-100">
                            <div
                              className={`h-full rounded-full transition-all ${colorClass}`}
                              style={{ width: `${bar.count > 0 ? Math.max(widthPct, 3) : 0}%` }}
                            />
                          </div>
                        </button>
                      );
                    })}
                  </div>
                </div>

                {/* Chart 2: Equipment Usage by Department */}
                <div className="rounded-xl border border-slate-200 bg-white p-5 lg:col-span-6">
                  <div className="flex items-center justify-between border-b border-slate-100 pb-3">
                    <div>
                      <h3 className="font-display text-sm font-semibold text-slate-900">
                        {isRequester ? 'My Equipment Usage — Assigned Department' : 'Equipment Usage by Department'}
                      </h3>
                      <p className="mt-0.5 text-[11px] text-slate-500">
                        {isRequester ? 'Your requests and equipment in your assigned department.' : 'Requests submitted vs. active field custody & installed units.'}
                      </p>
                    </div>
                    {canFilterDept && (
                      <button
                        type="button"
                        onClick={() => drillToReport('departmental_usage')}
                        className="text-xs font-medium text-blue-700 hover:text-blue-800"
                      >
                        Usage Report
                      </button>
                    )}
                  </div>
                  <div className="mt-4 space-y-3">
                    {phase4Dash.department_usage.length === 0 ? (
                      <p className="py-8 text-center text-xs text-slate-500">
                        No departmental activity recorded for the selected filters.
                      </p>
                    ) : (
                      phase4Dash.department_usage.map((dept) => {
                        const reqPct = Math.round((dept.total_requests / maxDeptRequests) * 100);
                        const fieldPct = Math.round((dept.active_field_units / maxDeptRequests) * 100);
                        return (
                          <button
                            key={dept.department_id}
                            type="button"
                            onClick={() =>
                              drillToReport('requests_approvals', {
                                department_id: dept.department_id,
                              })
                            }
                            className="block w-full rounded-lg border border-slate-100 p-2.5 text-left transition-colors hover:border-blue-200 hover:bg-slate-50/70"
                          >
                            <div className="flex flex-wrap items-center justify-between gap-2 text-xs">
                              <span className="font-medium text-slate-900">
                                <span className="font-mono text-slate-500">{dept.department_code}</span> ·{' '}
                                {dept.department_name}
                              </span>
                              <span className="font-mono text-[11px] text-slate-600 tabular-nums">
                                {dept.total_requests} reqs · {dept.active_field_units} field ·{' '}
                                {dept.installed_active_units} inst · {dept.returned_units} ret
                              </span>
                            </div>
                            <div className="mt-1.5 grid grid-cols-2 gap-2">
                              <div className="h-1.5 overflow-hidden rounded-full bg-slate-100">
                                <div
                                  className="h-full rounded-full bg-blue-600"
                                  style={{ width: `${dept.total_requests > 0 ? Math.max(reqPct, 4) : 0}%` }}
                                />
                              </div>
                              <div className="h-1.5 overflow-hidden rounded-full bg-slate-100">
                                <div
                                  className="h-full rounded-full bg-emerald-600"
                                  style={{
                                    width: `${dept.active_field_units > 0 ? Math.max(fieldPct, 4) : 0}%`,
                                  }}
                                />
                              </div>
                            </div>
                          </button>
                        );
                      })
                    )}
                  </div>
                </div>
              </div>

              {/* Monthly Movement Chart + Action Queue + Recent Movements */}
              <div className="grid grid-cols-1 gap-6 lg:grid-cols-12">
                {/* Requests Awaiting Management Action */}
                <div className="rounded-xl border border-slate-200 bg-white p-5 lg:col-span-6">
                  <div className="flex items-center justify-between border-b border-slate-100 pb-3">
                    <div>
                      <h3 className="font-display text-sm font-semibold text-slate-900">
                        {isRequester ? 'My Pending Requests' : 'Requests Awaiting Management Action'}
                      </h3>
                      <p className="mt-0.5 text-[11px] text-slate-500">
                        {isRequester ? 'Waiting for verification or approval' : 'Live approval and gate verification queue'} ({phase4Dash.requests.awaiting_management_action_count} open)
                      </p>
                    </div>
                    <button
                      type="button"
                      onClick={() => onNavigate('requests')}
                      className="text-xs font-medium text-blue-700 hover:text-blue-800"
                    >
                      Open Queue
                    </button>
                  </div>
                  <div className="mt-3 divide-y divide-slate-100">
                    {phase4Dash.awaiting_action_requests.length === 0 ? (
                      <p className="py-8 text-center text-xs text-slate-500">
                        No requests currently awaiting verification or approval.
                      </p>
                    ) : (
                      phase4Dash.awaiting_action_requests.map((reqItem) => (
                        <button
                          key={reqItem.id}
                          type="button"
                          onClick={() => onNavigate('requests')}
                          className="flex w-full items-center justify-between gap-3 py-2.5 text-left transition-colors hover:bg-slate-50/75"
                        >
                          <div className="min-w-0">
                            <div className="flex items-center gap-2 text-xs">
                              <span className="font-mono font-semibold text-blue-800">
                                {reqItem.request_ref}
                              </span>
                              <span className="text-slate-400">·</span>
                              <span className="truncate font-medium text-slate-900">
                                {reqItem.client_or_recipient}
                              </span>
                            </div>
                            <p className="mt-0.5 truncate text-[11px] text-slate-500">
                              {reqItem.requester_name} ({reqItem.department_code}) · {reqItem.requested_units} units ·{' '}
                              {reqItem.status}
                            </p>
                          </div>
                          <span className="font-mono text-[11px] text-slate-500 tabular-nums shrink-0">
                            {formatDateTime(reqItem.submitted_at)}
                          </span>
                        </button>
                      ))
                    )}
                  </div>
                </div>

                {/* Recent Equipment Movements (Oversight) or Role Repair Focus (Technician) */}
                {isOversightRole ? (
                  <div className="rounded-xl border border-slate-200 bg-white p-5 lg:col-span-6">
                    <div className="flex items-center justify-between border-b border-slate-100 pb-3">
                      <div>
                        <h3 className="font-display text-sm font-semibold text-slate-900">
                          Recent Equipment Movements
                        </h3>
                        <p className="mt-0.5 text-[11px] text-slate-500">
                          Monthly activity & latest immutable stock ledger transitions.
                        </p>
                      </div>
                      <button
                        type="button"
                        onClick={() => drillToReport('equipment_movement')}
                        className="text-xs font-medium text-blue-700 hover:text-blue-800"
                      >
                        Full Movement Log
                      </button>
                    </div>

                    {phase4Dash.monthly_movements_chart.length > 0 && (
                      <div className="mt-3 grid grid-cols-3 gap-2 border-b border-slate-100 pb-3 sm:grid-cols-6">
                        {phase4Dash.monthly_movements_chart.slice(-6).map((m) => (
                          <div key={m.month_key} className="rounded-lg bg-slate-50 p-2 text-center">
                            <p className="text-[10px] font-medium text-slate-500">{m.month}</p>
                            <div className="mx-auto mt-1.5 flex h-10 w-5 items-end justify-center overflow-hidden rounded bg-slate-200/70">
                              <div
                                className="w-full rounded-t bg-blue-600"
                                style={{
                                  height: `${Math.max(
                                    Math.round((m.total_events / maxMonthMovements) * 100),
                                    m.total_events > 0 ? 12 : 0
                                  )}%`,
                                }}
                              />
                            </div>
                            <p className="mt-1 font-mono text-[11px] font-semibold text-slate-900 tabular-nums">
                              {m.total_events}
                            </p>
                          </div>
                        ))}
                      </div>
                    )}

                    <div className="mt-3 divide-y divide-slate-100">
                      {phase4Dash.recent_movements.length === 0 ? (
                        <p className="py-6 text-center text-xs text-slate-500">
                          No stock movement entries found for this filter.
                        </p>
                      ) : (
                        phase4Dash.recent_movements.slice(0, 6).map((mov) => (
                          <button
                            key={mov.id}
                            type="button"
                            onClick={() =>
                              drillToReport('equipment_movement', { search: mov.asset_id })
                            }
                            className="flex w-full items-center justify-between gap-3 py-2 text-left transition-colors hover:bg-slate-50/75"
                          >
                            <div className="min-w-0">
                              <p className="truncate text-xs font-medium text-slate-900">
                                <span className="font-mono text-blue-800">{mov.asset_id}</span> ·{' '}
                                {mov.equipment_name}
                              </p>
                              <p className="truncate text-[11px] text-slate-500">
                                <span className="font-mono">{mov.movement_type}</span> → {mov.new_status} (
                                {mov.new_location})
                              </p>
                            </div>
                            <span className="font-mono text-[11px] text-slate-500 tabular-nums shrink-0">
                              {formatDateTime(mov.created_at)}
                            </span>
                          </button>
                        ))
                      )}
                    </div>
                  </div>
                ) : (
                  <div className="rounded-xl border border-slate-200 bg-white p-5 lg:col-span-6">
                    <div className="flex items-center justify-between border-b border-slate-100 pb-3">
                      <h3 className="font-display text-sm font-semibold text-slate-900">
                        {isRequester ? 'Quick Reports' : 'Role Analytics Shortcuts'}
                      </h3>
                      <Wrench className="h-4 w-4 text-blue-600" />
                    </div>
                    <div className="mt-4 grid grid-cols-1 gap-3 sm:grid-cols-2">
                      <button
                        type="button"
                        onClick={() => drillToReport('requests_approvals')}
                        className="rounded-lg border border-slate-200 p-3 text-left hover:border-blue-300"
                      >
                        <p className="text-xs font-semibold text-slate-900">My Requests Report</p>
                        <p className="mt-0.5 text-[11px] text-slate-500">
                          Track approval stages and export your history
                        </p>
                      </button>
                      <button
                        type="button"
                        onClick={() => drillToReport('returns_discrepancies')}
                        className="rounded-lg border border-slate-200 p-3 text-left hover:border-blue-300"
                      >
                        <p className="text-xs font-semibold text-slate-900">Returns & Discrepancies</p>
                        <p className="mt-0.5 text-[11px] text-slate-500">
                          Inspect return receipts and clearance status
                        </p>
                      </button>
                      {employee.role === 'Technician' && (
                        <>
                          <button
                            type="button"
                            onClick={() => drillToReport('installation_activation')}
                            className="rounded-lg border border-slate-200 p-3 text-left hover:border-blue-300"
                          >
                            <p className="text-xs font-semibold text-slate-900">Installations Report</p>
                            <p className="mt-0.5 text-[11px] text-slate-500">
                              Site activations and commissioning logs
                            </p>
                          </button>
                          <button
                            type="button"
                            onClick={() => drillToReport('faulty_maintenance')}
                            className="rounded-lg border border-slate-200 p-3 text-left hover:border-blue-300"
                          >
                            <p className="text-xs font-semibold text-slate-900">Faulty & Maintenance</p>
                            <p className="mt-0.5 text-[11px] text-slate-500">
                              Units held for diagnostics or repair
                            </p>
                          </button>
                        </>
                      )}
                      {employee.role === 'Security Officer' && (
                        <>
                          <button
                            type="button"
                            onClick={() => drillToReport('gate_pass_security')}
                            className="rounded-lg border border-slate-200 p-3 text-left hover:border-blue-300"
                          >
                            <p className="text-xs font-semibold text-slate-900">Gate Pass Report</p>
                            <p className="mt-0.5 text-[11px] text-slate-500">
                              Exit clearances with masked collector IDs
                            </p>
                          </button>
                          <button
                            type="button"
                            onClick={() => drillToReport('employee_activity_audit')}
                            className="rounded-lg border border-slate-200 p-3 text-left hover:border-blue-300"
                          >
                            <p className="text-xs font-semibold text-slate-900">Activity & Audit Report</p>
                            <p className="mt-0.5 text-[11px] text-slate-500">
                              Security & governance ledger exports
                            </p>
                          </button>
                        </>
                      )}
                    </div>
                  </div>
                )}
              </div>
            </>
          )
        )}
      </section>

      {isRequester && !deptActive && (
        <p role="status" className="rounded-xl border border-amber-200 bg-amber-50 p-4 text-sm text-amber-800">Your assigned department is inactive. New equipment requests are unavailable.</p>
      )}
      {/* Live Organization Metrics Strip */}
      {!isRequester && (<>
      <section aria-label="Organization Metrics" className="grid grid-cols-1 gap-4 sm:grid-cols-2 lg:grid-cols-4">
        <div className="rounded-xl border border-slate-200 bg-white p-5">
          <p className="text-xs font-medium text-slate-500">
            {isExecutiveViewer ? 'Registered Accounts' : 'Active Colleagues'}
          </p>
          <p className="font-display mt-2 text-2xl font-semibold text-slate-900 tabular-nums">
            {loading ? '—' : summary?.totalEmployees ?? 0}
          </p>
          <p className="mt-1 text-xs text-slate-500 tabular-nums">
            {loading ? 'Loading directory...' : `${summary?.activeEmployees ?? 0} active accounts`}
          </p>
        </div>

        <div className="rounded-xl border border-slate-200 bg-white p-5">
          <p className="text-xs font-medium text-slate-500">Corporate Departments</p>
          <p className="font-display mt-2 text-2xl font-semibold text-slate-900 tabular-nums">
            {loading ? '—' : summary?.totalDepartments ?? 0}
          </p>
          <p className="mt-1 text-xs text-emerald-700 tabular-nums">
            {loading
              ? 'Verifying eligibility...'
              : `${summary?.requestEligibleDepartments ?? 0} permitted to request gear`}
          </p>
        </div>

        <div className="rounded-xl border border-slate-200 bg-white p-5">
          <p className="text-xs font-medium text-slate-500">
            {isExecutiveViewer ? 'Deactivated Accounts' : 'Your Department'}
          </p>
          <p className="font-display mt-2 text-2xl font-semibold text-slate-900 tabular-nums">
            {isExecutiveViewer
              ? loading
                ? '—'
                : summary?.deactivatedEmployees ?? 0
              : employee.department?.code || 'N/A'}
          </p>
          <p className="mt-1 truncate text-xs text-slate-500">
            {isExecutiveViewer
              ? 'Blocked from sign-in and RLS access'
              : employee.department?.name || 'Assigned operational unit'}
          </p>
        </div>

        <div className="rounded-xl border border-slate-200 bg-white p-5">
          <p className="text-xs font-medium text-slate-500">Equipment Request Access</p>
          {deptActive ? (
            <>
              <p className="font-display mt-2 flex items-center gap-2 text-xl font-semibold text-slate-900">
                <CheckCircle2 className="h-5 w-5 text-emerald-600" />
                Permitted
              </p>
              <p className="mt-1 text-xs text-slate-500">
                Enforced across all active departments
              </p>
            </>
          ) : (
            <>
              <p className="font-display mt-2 flex items-center gap-2 text-xl font-semibold text-amber-800">
                <AlertTriangle className="h-5 w-5 text-amber-600" />
                Paused (Inactive Dept)
              </p>
              <p className="mt-1 text-xs text-amber-700">
                Your assigned department is inactive and excluded from new requests
              </p>
            </>
          )}
        </div>
      </section>

      {/* Two-Column Governance & Organization Matrix */}
      <section className="grid grid-cols-1 gap-6 lg:grid-cols-12">
        <div className="rounded-xl border border-slate-200 bg-white p-6 lg:col-span-5">
          <div className="flex items-center justify-between border-b border-slate-100 pb-4">
            <h2 className="font-display text-base font-semibold text-slate-900">
              Role Capabilities & Mandate
            </h2>
            <ShieldCheck className="h-4 w-4 text-blue-700" />
          </div>

          <div className="mt-5 space-y-5">
            <div>
              <h3 className="text-xs font-semibold tracking-wide text-slate-500 uppercase">
                Operational Responsibilities
              </h3>
              <ul className="mt-2.5 space-y-2.5 text-sm text-slate-700">
                {roleInfo.responsibilities.map((item) => (
                  <li key={item} className="flex items-start gap-2.5">
                    <span className="mt-1.5 h-1.5 w-1.5 shrink-0 rounded-full bg-blue-600" />
                    <span className="leading-relaxed">{item}</span>
                  </li>
                ))}
              </ul>
            </div>

            <div className="border-t border-slate-100 pt-4">
              <h3 className="text-xs font-semibold tracking-wide text-slate-500 uppercase">
                Verified Permissions
              </h3>
              <div className="mt-2.5 grid grid-cols-1 gap-2 sm:grid-cols-2">
                {roleInfo.phase1Permissions.map((perm) => (
                  <div key={perm} className="flex items-center gap-2 text-xs text-slate-700">
                    <CheckCircle2 className="h-3.5 w-3.5 shrink-0 text-emerald-600" />
                    <span>{perm}</span>
                  </div>
                ))}
              </div>
            </div>
          </div>
        </div>

        <div className="rounded-xl border border-slate-200 bg-white p-6 lg:col-span-7">
          <div className="flex items-center justify-between border-b border-slate-100 pb-4">
            <div>
              <h2 className="font-display text-base font-semibold text-slate-900">
                Department Roster & Request Eligibility
              </h2>
              <p className="mt-0.5 text-xs text-slate-500">
                Every active T-Connect department is verified eligible for equipment requests
              </p>
            </div>
            <button
              type="button"
              onClick={() => onNavigate('departments')}
              className="inline-flex items-center gap-1 text-xs font-medium text-blue-700 hover:text-blue-800 whitespace-nowrap shrink-0"
            >
              <Building2 className="h-3.5 w-3.5" />
              All Departments
            </button>
          </div>

          <div className="mt-4 overflow-x-auto">
            <table className="w-full text-left text-sm">
              <thead>
                <tr className="border-b border-slate-200 text-xs text-slate-500">
                  <th className="py-2.5 pr-4 font-medium">Code</th>
                  <th className="py-2.5 pr-4 font-medium">Department</th>
                  <th className="py-2.5 pr-4 font-medium">Request Policy</th>
                  <th className="py-2.5 text-right font-medium">Staff</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-100">
                {loading ? (
                  Array.from({ length: 5 }).map((_, i) => (
                    <tr key={i}>
                      <td className="py-3 pr-4"><div className="h-4 w-16 animate-pulse rounded bg-slate-100" /></td>
                      <td className="py-3 pr-4"><div className="h-4 w-40 animate-pulse rounded bg-slate-100" /></td>
                      <td className="py-3 pr-4"><div className="h-4 w-24 animate-pulse rounded bg-slate-100" /></td>
                      <td className="py-3 text-right"><div className="ml-auto h-4 w-8 animate-pulse rounded bg-slate-100" /></td>
                    </tr>
                  ))
                ) : (summary?.departmentBreakdown || []).length === 0 ? (
                  <tr>
                    <td colSpan={4} className="py-6 text-center text-xs text-slate-500">
                      No departments found in the database.
                    </td>
                  </tr>
                ) : (
                  summary?.departmentBreakdown.map((dept) => (
                    <tr key={dept.id} className="transition-colors hover:bg-slate-50/80">
                      <td className="py-2.5 pr-4 font-mono text-xs text-slate-600 tabular-nums">
                        {dept.code}
                      </td>
                      <td className="py-2.5 pr-4 font-medium text-slate-900">{dept.name}</td>
                      <td className="py-2.5 pr-4 text-xs">
                        {dept.is_active ? (
                          <span className="inline-flex items-center gap-1.5 text-emerald-700">
                            <CheckCircle2 className="h-3.5 w-3.5 shrink-0" />
                            Equipment Requests Allowed
                          </span>
                        ) : (
                          <span className="inline-flex items-center gap-1.5 text-slate-500">
                            Inactive · Excluded from Requests
                          </span>
                        )}
                      </td>
                      <td className="py-2.5 text-right font-mono text-xs font-medium text-slate-700 tabular-nums">
                        {dept.count}
                      </td>
                    </tr>
                  ))
                )}
              </tbody>
            </table>
          </div>
        </div>
      </section>

      </>)}

      {/* Role Distribution & Recent Security Events */}
      {isExecutiveViewer && summary && (
        <section className="grid grid-cols-1 gap-6 lg:grid-cols-12">
          <div className={`rounded-xl border border-slate-200 bg-white p-6 ${isAuditViewer ? 'lg:col-span-5' : 'lg:col-span-12'}`}>
            <h2 className="font-display border-b border-slate-100 pb-4 text-base font-semibold text-slate-900">
              Role Allocation Breakdown
            </h2>
            <div className="mt-4 divide-y divide-slate-100">
              {summary.roleBreakdown.map((item) => (
                <div key={item.role} className="flex items-center justify-between py-2.5 text-sm">
                  <span className="text-slate-700">{item.role}</span>
                  <span className="font-mono text-xs font-semibold text-slate-900 tabular-nums">
                    {item.count}
                  </span>
                </div>
              ))}
            </div>
          </div>

          {isAuditViewer && (
            <div className="rounded-xl border border-slate-200 bg-white p-6 lg:col-span-7">
              <div className="flex items-center justify-between border-b border-slate-100 pb-4">
                <h2 className="font-display text-base font-semibold text-slate-900">
                  Recent Security & Governance Events
                </h2>
                <button
                  type="button"
                  onClick={() => onNavigate('audit-logs')}
                  className="text-xs font-medium text-blue-700 hover:text-blue-800 whitespace-nowrap shrink-0"
                >
                  Full Audit Ledger
                </button>
              </div>
              <div className="mt-4 divide-y divide-slate-100">
                {summary.recentAuditLogs.length === 0 ? (
                  <p className="py-8 text-center text-xs text-slate-500">
                    No account or permission audit events recorded yet.
                  </p>
                ) : (
                  summary.recentAuditLogs.map((log) => (
                    <div key={log.id} className="flex flex-col gap-1 py-3 sm:flex-row sm:items-center sm:justify-between">
                      <div className="min-w-0">
                        <p className="truncate text-sm font-medium text-slate-900">{log.summary}</p>
                        <p className="mt-0.5 text-xs text-slate-500">
                          <span>{log.actor_email}</span>
                          <span aria-hidden="true"> · </span>
                          <span className="font-mono text-[11px] text-slate-600">{log.action}</span>
                        </p>
                      </div>
                      <span className="font-mono text-xs text-slate-500 tabular-nums shrink-0">
                        {formatDateTime(log.created_at)}
                      </span>
                    </div>
                  ))
                )}
              </div>
            </div>
          )}
        </section>
      )}
    </motion.div>
  );
};
