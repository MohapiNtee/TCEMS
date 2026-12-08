import React, { useCallback, useEffect, useMemo, useState } from 'react';
import { motion } from 'motion/react';
import {
  ArrowDownUp,
  BarChart3,
  ChevronLeft,
  ChevronRight,
  Download,
  FileSpreadsheet,
  FileText,
  FilterX,
  RefreshCw,
  Search,
  ShieldAlert,
  TrendingUp,
} from 'lucide-react';
import { tcemsApi } from '../lib/api';
import { formatDateTime } from '../lib/roles';
import {
  EQUIPMENT_REQUEST_STATUSES,
  EQUIPMENT_RETURN_STATUSES,
  EQUIPMENT_STATUSES,
  INSTALLATION_OUTCOMES,
  REQUEST_PURPOSES,
  TCEMS_ROLES,
  type Department,
  type Employee,
  type EquipmentCategory,
  type Phase4IntelligenceData,
  type Phase4ReportResponse,
  type ReportExportFormat,
  type ReportFilterState,
  type ReportKey,
  type TcemsRole,
} from '../types/tcems';

interface ReportsCenterViewProps {
  token: string;
  currentUser: Employee;
  departments: Department[];
  initialTab?: 'reports' | 'intelligence';
  initialReportKey?: ReportKey;
  initialFilters?: ReportFilterState;
}

interface ReportCatalogItem {
  key: ReportKey;
  title: string;
  shortLabel: string;
  description: string;
  allowedRoles: TcemsRole[];
  columns: Array<{ key: string; label: string; align?: 'left' | 'right'; format?: 'text' | 'number' | 'date' | 'datetime' | 'boolean'; sortable?: boolean }>;
  summaryLabels: Array<{ key: string; label: string }>;
}

const INTELLIGENCE_ROLES: TcemsRole[] = [
  'Administrator',
  'Managing Director',
  'Finance Manager',
  'Stock Controller',
];

const REPORT_CATALOG: ReportCatalogItem[] = [
  {
    key: 'inventory_stock',
    title: 'Inventory and Stock Report',
    shortLabel: 'Inventory & Stock',
    description: 'Physical asset records and unit quantities across all 7 lifecycle buckets.',
    allowedRoles: ['Administrator', 'Managing Director', 'Finance Manager', 'Stock Controller'],
    columns: [
      { key: 'asset_id', label: 'Asset ID', sortable: true },
      { key: 'sku_code', label: 'SKU' },
      { key: 'equipment_name', label: 'Equipment', sortable: true },
      { key: 'category_name', label: 'Category' },
      { key: 'tracking_mode', label: 'Mode' },
      { key: 'serial_identifiers', label: 'Serials' },
      { key: 'status', label: 'Status' },
      { key: 'current_location', label: 'Location' },
      { key: 'quantity', label: 'Total', align: 'right', format: 'number', sortable: true },
      { key: 'available_quantity', label: 'Avail', align: 'right', format: 'number' },
      { key: 'reserved_quantity', label: 'Rsrv', align: 'right', format: 'number' },
      { key: 'released_quantity', label: 'Rel', align: 'right', format: 'number' },
      { key: 'installed_quantity', label: 'Inst', align: 'right', format: 'number' },
      { key: 'pending_return_quantity', label: 'Pend Ret', align: 'right', format: 'number' },
      { key: 'under_maintenance_quantity', label: 'Maint', align: 'right', format: 'number' },
      { key: 'faulty_quantity', label: 'Faulty', align: 'right', format: 'number' },
    ],
    summaryLabels: [
      { key: 'total_records', label: 'Active Records' },
      { key: 'total_units', label: 'Total Units' },
      { key: 'available_units', label: 'Available' },
      { key: 'reserved_units', label: 'Reserved' },
      { key: 'released_units', label: 'Released' },
      { key: 'installed_units', label: 'Installed' },
      { key: 'pending_return_units', label: 'Pending Return' },
      { key: 'maintenance_units', label: 'Maintenance' },
      { key: 'faulty_units', label: 'Faulty' },
    ],
  },
  {
    key: 'equipment_movement',
    title: 'Equipment Movement Report',
    shortLabel: 'Equipment Movements',
    description: 'Immutable stock movement history covering receipts, allocations, releases, and returns.',
    allowedRoles: ['Administrator', 'Managing Director', 'Finance Manager', 'Stock Controller'],
    columns: [
      { key: 'created_at', label: 'Timestamp', format: 'datetime', sortable: true },
      { key: 'asset_id', label: 'Asset ID', sortable: true },
      { key: 'equipment_name', label: 'Equipment' },
      { key: 'movement_type', label: 'Movement Type', sortable: true },
      { key: 'quantity_delta', label: 'Delta', align: 'right', format: 'number' },
      { key: 'quantity_after', label: 'Qty After', align: 'right', format: 'number' },
      { key: 'previous_status', label: 'Prev Status' },
      { key: 'new_status', label: 'New Status' },
      { key: 'new_location', label: 'Location' },
      { key: 'performed_by_email', label: 'Actor' },
      { key: 'reason', label: 'Reason' },
    ],
    summaryLabels: [
      { key: 'total_movements', label: 'Movement Events' },
      { key: 'distinct_assets_moved', label: 'Distinct Assets' },
      { key: 'stock_in_units', label: 'Stock-In Units' },
      { key: 'release_movements', label: 'Release/Install Events' },
      { key: 'return_movements', label: 'Return/Recovery Events' },
    ],
  },
  {
    key: 'departmental_usage',
    title: 'Departmental Equipment Usage Report',
    shortLabel: 'Dept Usage',
    description: 'Requests, active field deployments, installed units, returns, and overdue counts per department.',
    allowedRoles: ['Administrator', 'Managing Director', 'Finance Manager', 'Stock Controller', 'Security Officer'],
    columns: [
      { key: 'department_code', label: 'Code' },
      { key: 'department_name', label: 'Department', sortable: true },
      { key: 'cost_center', label: 'Cost Center' },
      { key: 'is_active', label: 'Active', format: 'boolean' },
      { key: 'total_requests', label: 'Requests', align: 'right', format: 'number', sortable: true },
      { key: 'approved_requests', label: 'Approved', align: 'right', format: 'number' },
      { key: 'released_requests', label: 'Released', align: 'right', format: 'number' },
      { key: 'active_allocations_count', label: 'Open Allocs', align: 'right', format: 'number' },
      { key: 'released_outstanding_units', label: 'Rel Units', align: 'right', format: 'number' },
      { key: 'installed_active_units', label: 'Inst Units', align: 'right', format: 'number' },
      { key: 'returned_units', label: 'Returned', align: 'right', format: 'number' },
      { key: 'overdue_allocations_count', label: 'Overdue', align: 'right', format: 'number' },
    ],
    summaryLabels: [
      { key: 'total_departments', label: 'Departments' },
      { key: 'total_requests', label: 'Total Requests' },
      { key: 'total_released_outstanding_units', label: 'Released Units' },
      { key: 'total_installed_units', label: 'Installed Units' },
      { key: 'total_returned_units', label: 'Returned Units' },
      { key: 'total_overdue_allocations', label: 'Overdue Allocations' },
    ],
  },
  {
    key: 'requests_approvals',
    title: 'Equipment Requests and Approvals Report',
    shortLabel: 'Requests & Approvals',
    description: 'Active-revision request status, multi-stage timestamps, and approval turnaround hours.',
    allowedRoles: ['Administrator', 'Managing Director', 'Finance Manager', 'Stock Controller', 'Security Officer', 'Technician', 'Requester'],
    columns: [
      { key: 'request_ref', label: 'Request Ref', sortable: true },
      { key: 'status', label: 'Status', sortable: true },
      { key: 'approval_revision', label: 'Rev', align: 'right', format: 'number' },
      { key: 'requester_name', label: 'Requester' },
      { key: 'department_code', label: 'Dept' },
      { key: 'client_or_recipient', label: 'Client / Recipient' },
      { key: 'purpose', label: 'Purpose' },
      { key: 'requested_units', label: 'Req Units', align: 'right', format: 'number' },
      { key: 'allocated_units', label: 'Alloc Units', align: 'right', format: 'number' },
      { key: 'submitted_at', label: 'Submitted', format: 'datetime', sortable: true },
      { key: 'released_at', label: 'Released', format: 'datetime' },
      { key: 'turnaround_hours', label: 'Turnaround (h)', align: 'right', format: 'number' },
    ],
    summaryLabels: [
      { key: 'total_requests', label: 'Total Requests' },
      { key: 'pending_approval_count', label: 'Pending Action' },
      { key: 'approved_or_released_count', label: 'Approved / Released' },
      { key: 'rejected_or_cancelled_count', label: 'Rejected / Cancelled' },
      { key: 'total_requested_units', label: 'Requested Units' },
      { key: 'total_allocated_units', label: 'Allocated Units' },
      { key: 'avg_turnaround_hours', label: 'Avg Turnaround (h)' },
    ],
  },
  {
    key: 'gate_pass_security',
    title: 'Digital Gate Pass and Security Release Report',
    shortLabel: 'Gate Passes & Exit',
    description: 'Issued gate passes and exit verification logs with masked collector identifiers.',
    allowedRoles: ['Administrator', 'Managing Director', 'Finance Manager', 'Stock Controller', 'Security Officer'],
    columns: [
      { key: 'gate_pass_number', label: 'Gate Pass #', sortable: true },
      { key: 'status', label: 'Status' },
      { key: 'request_ref', label: 'Request Ref' },
      { key: 'requester_name', label: 'Requester' },
      { key: 'department_code', label: 'Dept' },
      { key: 'client_or_recipient', label: 'Client / Site' },
      { key: 'authorized_units', label: 'Auth Units', align: 'right', format: 'number' },
      { key: 'verified_total_units', label: 'Exit Units', align: 'right', format: 'number' },
      { key: 'collector_name', label: 'Collector' },
      { key: 'collector_id_masked', label: 'Collector ID' },
      { key: 'vehicle_registration', label: 'Vehicle' },
      { key: 'security_officer_name', label: 'Security Officer' },
      { key: 'issued_at', label: 'Issued', format: 'datetime', sortable: true },
      { key: 'used_at', label: 'Exited', format: 'datetime' },
    ],
    summaryLabels: [
      { key: 'total_gate_passes', label: 'Total Gate Passes' },
      { key: 'active_count', label: 'Active' },
      { key: 'used_count', label: 'Used (Exited)' },
      { key: 'voided_count', label: 'Voided' },
      { key: 'total_verified_units', label: 'Verified Exit Units' },
    ],
  },
  {
    key: 'returns_discrepancies',
    title: 'Equipment Returns and Discrepancies Report',
    shortLabel: 'Returns & Discrepancies',
    description: 'Return gate entry, warehouse condition breakdown, and open/resolved discrepancies.',
    allowedRoles: ['Administrator', 'Managing Director', 'Finance Manager', 'Stock Controller', 'Security Officer', 'Technician', 'Requester'],
    columns: [
      { key: 'return_ref', label: 'Return Ref', sortable: true },
      { key: 'status', label: 'Status' },
      { key: 'request_ref', label: 'Request Ref' },
      { key: 'department_code', label: 'Dept' },
      { key: 'returner_name', label: 'Returner' },
      { key: 'returner_id_masked', label: 'Returner ID' },
      { key: 'initiated_units', label: 'Init', align: 'right', format: 'number' },
      { key: 'security_received_units', label: 'Sec', align: 'right', format: 'number' },
      { key: 'stock_confirmed_units', label: 'Conf', align: 'right', format: 'number' },
      { key: 'available_units', label: 'Avail', align: 'right', format: 'number' },
      { key: 'maintenance_units', label: 'Maint', align: 'right', format: 'number' },
      { key: 'faulty_units', label: 'Faulty', align: 'right', format: 'number' },
      { key: 'discrepancy_units', label: 'Disc', align: 'right', format: 'number' },
      { key: 'initiated_at', label: 'Initiated', format: 'datetime', sortable: true },
    ],
    summaryLabels: [
      { key: 'total_returns', label: 'Total Returns' },
      { key: 'completed_clean_count', label: 'Completed Clean' },
      { key: 'completed_with_discrepancy_count', label: 'Completed w/ Discrepancy' },
      { key: 'pending_count', label: 'Pending Receipt' },
      { key: 'total_returned_units', label: 'Confirmed Units' },
      { key: 'open_discrepancy_units', label: 'Open Discrepancy Units' },
    ],
  },
  {
    key: 'installation_activation',
    title: 'Installation and Activation Report',
    shortLabel: 'Installations',
    description: 'Site commissioning outcomes, technician sign-off, and activation turnaround.',
    allowedRoles: ['Administrator', 'Managing Director', 'Finance Manager', 'Stock Controller', 'Security Officer', 'Technician'],
    columns: [
      { key: 'installation_ref', label: 'Installation Ref', sortable: true },
      { key: 'outcome', label: 'Outcome' },
      { key: 'request_ref', label: 'Request Ref' },
      { key: 'department_code', label: 'Dept' },
      { key: 'client_or_recipient', label: 'Client' },
      { key: 'actual_installation_location', label: 'Site Location' },
      { key: 'installer_name', label: 'Technician' },
      { key: 'installed_units', label: 'Units', align: 'right', format: 'number' },
      { key: 'installation_date', label: 'Installed', format: 'date', sortable: true },
      { key: 'activation_date', label: 'Activated', format: 'date' },
      { key: 'activation_days', label: 'Days', align: 'right', format: 'number' },
    ],
    summaryLabels: [
      { key: 'total_installations', label: 'Installations' },
      { key: 'completed_activated_count', label: 'Completed & Activated' },
      { key: 'pending_activation_count', label: 'Pending Activation' },
      { key: 'partially_commissioned_count', label: 'Partially Commissioned' },
      { key: 'total_installed_units', label: 'Installed Units' },
      { key: 'activation_rate_pct', label: 'Activation Rate (%)' },
    ],
  },
  {
    key: 'outstanding_overdue',
    title: 'Outstanding and Overdue Equipment Report',
    shortLabel: 'Outstanding & Overdue',
    description: 'Open released/installed allocations, pending return holds, and overdue return alerts.',
    allowedRoles: ['Administrator', 'Managing Director', 'Finance Manager', 'Stock Controller', 'Security Officer', 'Technician', 'Requester'],
    columns: [
      { key: 'request_ref', label: 'Request Ref' },
      { key: 'asset_id', label: 'Asset ID', sortable: true },
      { key: 'equipment_name', label: 'Equipment' },
      { key: 'requester_name', label: 'Requester' },
      { key: 'department_code', label: 'Dept' },
      { key: 'client_or_recipient', label: 'Client' },
      { key: 'purpose', label: 'Purpose' },
      { key: 'released_outstanding_qty', label: 'Rel Out', align: 'right', format: 'number' },
      { key: 'installed_active_qty', label: 'Inst', align: 'right', format: 'number' },
      { key: 'pending_return_qty', label: 'Pend Ret', align: 'right', format: 'number' },
      { key: 'discrepancy_pending_qty', label: 'Disc', align: 'right', format: 'number' },
      { key: 'total_outstanding_qty', label: 'Total Out', align: 'right', format: 'number' },
      { key: 'expected_return_date', label: 'Due Date', format: 'date' },
      { key: 'days_overdue', label: 'Overdue (d)', align: 'right', format: 'number', sortable: true },
      { key: 'overdue_status', label: 'Status' },
    ],
    summaryLabels: [
      { key: 'total_open_allocations', label: 'Open Allocations' },
      { key: 'total_outstanding_units', label: 'Outstanding Units' },
      { key: 'released_uninstalled_units', label: 'Released Uninstalled' },
      { key: 'installed_active_units', label: 'Installed Active' },
      { key: 'overdue_allocations_count', label: 'Overdue Allocs' },
      { key: 'overdue_units', label: 'Overdue Units' },
    ],
  },
  {
    key: 'faulty_maintenance',
    title: 'Faulty and Maintenance Equipment Report',
    shortLabel: 'Faulty & Maintenance',
    description: 'Serialized assets and partitioned batches currently under maintenance or marked faulty.',
    allowedRoles: ['Administrator', 'Managing Director', 'Finance Manager', 'Stock Controller', 'Technician'],
    columns: [
      { key: 'asset_id', label: 'Asset ID', sortable: true },
      { key: 'sku_code', label: 'SKU' },
      { key: 'equipment_name', label: 'Equipment' },
      { key: 'category_name', label: 'Category' },
      { key: 'tracking_mode', label: 'Mode' },
      { key: 'serial_identifiers', label: 'Serials' },
      { key: 'status', label: 'Status' },
      { key: 'condition', label: 'Condition' },
      { key: 'current_location', label: 'Location' },
      { key: 'parent_asset_id', label: 'Parent Batch' },
      { key: 'under_maintenance_quantity', label: 'Maint', align: 'right', format: 'number' },
      { key: 'faulty_quantity', label: 'Faulty', align: 'right', format: 'number' },
      { key: 'updated_at', label: 'Updated', format: 'datetime', sortable: true },
    ],
    summaryLabels: [
      { key: 'total_affected_records', label: 'Affected Records' },
      { key: 'total_maintenance_units', label: 'Maintenance Units' },
      { key: 'total_faulty_units', label: 'Faulty Units' },
      { key: 'total_affected_units', label: 'Total Affected Units' },
      { key: 'serialized_affected_count', label: 'Serialized' },
      { key: 'quantity_batch_affected_count', label: 'Quantity Batches' },
    ],
  },
  {
    key: 'employee_activity_audit',
    title: 'Employee Activity and Audit Report',
    shortLabel: 'Activity & Audit',
    description: 'Immutable activity and security audit ledger restricted to Administrators and Security Officers.',
    allowedRoles: ['Administrator', 'Security Officer'],
    columns: [
      { key: 'created_at', label: 'Timestamp', format: 'datetime', sortable: true },
      { key: 'event_type', label: 'Category' },
      { key: 'action', label: 'Action', sortable: true },
      { key: 'actor_name', label: 'Actor' },
      { key: 'actor_role', label: 'Role' },
      { key: 'department_name', label: 'Department' },
      { key: 'record_ref', label: 'Record Ref' },
      { key: 'summary', label: 'Summary' },
    ],
    summaryLabels: [
      { key: 'total_events', label: 'Audit Events' },
      { key: 'unique_actors', label: 'Unique Actors' },
      { key: 'security_blocks_count', label: 'Security Blocks / Voids' },
      { key: 'workflow_events_count', label: 'Workflow Events' },
      { key: 'inventory_events_count', label: 'Inventory Events' },
    ],
  },
];

function formatCellValue(
  raw: unknown,
  format: 'text' | 'number' | 'date' | 'datetime' | 'boolean' = 'text'
): string {
  if (raw === null || raw === undefined || raw === '') return '—';
  if (format === 'boolean') return raw === true ? 'Active' : 'Inactive';
  if (format === 'number') {
    const n = Number(raw);
    return Number.isFinite(n) ? n.toLocaleString() : String(raw);
  }
  if (format === 'date') {
    return String(raw).slice(0, 10);
  }
  if (format === 'datetime') {
    return formatDateTime(String(raw));
  }
  return String(raw);
}

export const ReportsCenterView: React.FC<ReportsCenterViewProps> = ({
  token,
  currentUser,
  departments,
  initialTab = 'reports',
  initialReportKey,
  initialFilters,
}) => {
  const allowedReports = useMemo(
    () => REPORT_CATALOG.filter((r) => r.allowedRoles.includes(currentUser.role)),
    [currentUser.role]
  );
  const canViewIntelligence = INTELLIGENCE_ROLES.includes(currentUser.role);
  const canFilterDept = currentUser.role !== 'Requester';

  const [activeTab, setActiveTab] = useState<'reports' | 'intelligence'>(
    initialTab === 'intelligence' && canViewIntelligence ? 'intelligence' : 'reports'
  );
  const [selectedReportKey, setSelectedReportKey] = useState<ReportKey>(() => {
    if (initialReportKey && allowedReports.some((r) => r.key === initialReportKey)) {
      return initialReportKey;
    }
    return allowedReports[0]?.key || 'requests_approvals';
  });

  const [filters, setFilters] = useState<ReportFilterState>(() => ({
    page: 1,
    page_size: 25,
    sort_by: 'default',
    sort_dir: 'desc',
    ...(initialFilters || {}),
  }));
  const [searchInput, setSearchInput] = useState(initialFilters?.search || '');
  const [categories, setCategories] = useState<EquipmentCategory[]>([]);

  const [reportData, setReportData] = useState<Phase4ReportResponse | null>(null);
  const [intelligenceData, setIntelligenceData] = useState<Phase4IntelligenceData | null>(null);
  const [loading, setLoading] = useState(true);
  const [exporting, setExporting] = useState<ReportExportFormat | null>(null);
  const [errorMsg, setErrorMsg] = useState<string | null>(null);

  const [intelDateFrom, setIntelDateFrom] = useState(initialFilters?.date_from || '');
  const [intelDateTo, setIntelDateTo] = useState(initialFilters?.date_to || '');
  const [intelDeptId, setIntelDeptId] = useState(initialFilters?.department_id || 'ALL');

  useEffect(() => {
    if (initialReportKey && allowedReports.some((r) => r.key === initialReportKey)) {
      setSelectedReportKey(initialReportKey);
      setActiveTab('reports');
    }
  }, [initialReportKey, allowedReports]);

  useEffect(() => {
    if (initialFilters) {
      setFilters((prev) => ({
        ...prev,
        ...initialFilters,
        page: 1,
      }));
      setSearchInput(initialFilters.search || '');
    }
  }, [initialFilters]);

  useEffect(() => {
    if (
      currentUser.role === 'Administrator' ||
      currentUser.role === 'Managing Director' ||
      currentUser.role === 'Finance Manager' ||
      currentUser.role === 'Stock Controller' ||
      currentUser.role === 'Technician'
    ) {
      tcemsApi
        .getInventoryCategories(token)
        .then((res) => setCategories(res.categories || []))
        .catch(() => undefined);
    }
  }, [token, currentUser.role]);

  const activeReportDef = useMemo(
    () => allowedReports.find((r) => r.key === selectedReportKey) || allowedReports[0],
    [allowedReports, selectedReportKey]
  );

  const loadReport = useCallback(async () => {
    if (!activeReportDef) return;
    setLoading(true);
    setErrorMsg(null);
    try {
      const res = await tcemsApi.getPhase4Report(token, activeReportDef.key, filters);
      setReportData(res);
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : 'Unable to load report data.');
    } finally {
      setLoading(false);
    }
  }, [token, activeReportDef, filters]);

  const loadIntelligence = useCallback(async () => {
    if (!canViewIntelligence) return;
    setLoading(true);
    setErrorMsg(null);
    try {
      const res = await tcemsApi.getPhase4Intelligence(token, {
        date_from: intelDateFrom || undefined,
        date_to: intelDateTo || undefined,
        department_id: intelDeptId !== 'ALL' ? intelDeptId : undefined,
      });
      setIntelligenceData(res);
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : 'Unable to load management intelligence.');
    } finally {
      setLoading(false);
    }
  }, [token, canViewIntelligence, intelDateFrom, intelDateTo, intelDeptId]);

  useEffect(() => {
    if (activeTab === 'reports') {
      loadReport();
    } else if (activeTab === 'intelligence' && canViewIntelligence) {
      loadIntelligence();
    }
  }, [activeTab, loadReport, loadIntelligence, canViewIntelligence]);

  const handleSelectReport = (key: ReportKey) => {
    setSelectedReportKey(key);
    setSearchInput('');
    setFilters({
      page: 1,
      page_size: 25,
      sort_by: 'default',
      sort_dir: 'desc',
    });
  };

  const handleSort = (columnKey: string) => {
    setFilters((prev) => ({
      ...prev,
      page: 1,
      sort_by: columnKey,
      sort_dir: prev.sort_by === columnKey && prev.sort_dir === 'asc' ? 'desc' : 'asc',
    }));
  };

  const handleSearchSubmit = (e: React.FormEvent) => {
    e.preventDefault();
    setFilters((prev) => ({
      ...prev,
      page: 1,
      search: searchInput.trim() || undefined,
    }));
  };

  const handleExport = async (format: ReportExportFormat) => {
    if (!activeReportDef) return;
    setExporting(format);
    setErrorMsg(null);
    try {
      const blob = await tcemsApi.exportPhase4Report(token, activeReportDef.key, format, filters);
      const url = URL.createObjectURL(blob);
      const a = document.createElement('a');
      a.href = url;
      a.download = `tcems_${activeReportDef.key}_${new Date().toISOString().slice(0, 10)}.${format}`;
      document.body.appendChild(a);
      a.click();
      a.remove();
      URL.revokeObjectURL(url);
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : `Unable to export ${format.toUpperCase()} report.`);
    } finally {
      setExporting(null);
    }
  };

  const resetReportFilters = () => {
    setSearchInput('');
    setFilters({
      page: 1,
      page_size: 25,
      sort_by: 'default',
      sort_dir: 'desc',
    });
  };

  const migrationRequired =
    (activeTab === 'reports' && reportData?.migrationRequired) ||
    (activeTab === 'intelligence' && intelligenceData?.migrationRequired);

  return (
    <motion.div
      initial={{ opacity: 0, y: 6 }}
      animate={{ opacity: 1, y: 0 }}
      transition={{ duration: 0.25, ease: [0.16, 1, 0.3, 1] }}
      className="space-y-6"
    >
      {/* Header & Top Mode Switcher */}
      <div className="flex flex-col gap-4 sm:flex-row sm:items-center sm:justify-between">
        <div>
          <h1 className="font-display text-2xl font-semibold tracking-tight text-slate-900">
            Reports Centre & Management Intelligence
          </h1>
          <p className="mt-1 text-sm text-slate-600">
            Role-enforced operational reports, lifecycle analytics, and audit-compliant Excel, PDF, and CSV exports.
          </p>
        </div>

        <div className="flex items-center gap-2 shrink-0">
          <div className="inline-flex rounded-lg border border-slate-200 bg-white p-1">
            <button
              type="button"
              onClick={() => setActiveTab('reports')}
              className={`inline-flex items-center gap-1.5 rounded-md px-3 py-1.5 text-xs font-medium transition-colors whitespace-nowrap ${
                activeTab === 'reports'
                  ? 'bg-[#0F172A] text-white'
                  : 'text-slate-600 hover:text-slate-900'
              }`}
            >
              <FileText className="h-3.5 w-3.5" />
              Reports Centre ({allowedReports.length})
            </button>
            {canViewIntelligence && (
              <button
                type="button"
                onClick={() => setActiveTab('intelligence')}
                className={`inline-flex items-center gap-1.5 rounded-md px-3 py-1.5 text-xs font-medium transition-colors whitespace-nowrap ${
                  activeTab === 'intelligence'
                    ? 'bg-[#0F172A] text-white'
                    : 'text-slate-600 hover:text-slate-900'
                }`}
              >
                <TrendingUp className="h-3.5 w-3.5" />
                Management Intelligence
              </button>
            )}
          </div>
          <button
            type="button"
            onClick={() => (activeTab === 'reports' ? loadReport() : loadIntelligence())}
            className="inline-flex items-center gap-1.5 rounded-lg border border-slate-200 bg-white px-3 py-2 text-xs font-medium text-slate-700 hover:bg-slate-50 whitespace-nowrap"
          >
            <RefreshCw className={`h-3.5 w-3.5 ${loading ? 'animate-spin' : ''}`} />
            Refresh
          </button>
        </div>
      </div>

      {migrationRequired && (
        <div className="flex items-start gap-3 rounded-xl border border-amber-200 bg-amber-50 p-4 text-xs text-amber-900">
          <ShieldAlert className="mt-0.5 h-4 w-4 shrink-0 text-amber-700" />
          <div>
            <p className="font-semibold">Reporting Database Migration Required</p>
            <p className="mt-1 text-amber-800">
              Run <span className="font-mono font-medium">supabase/migrations/007_reporting_and_analytics.sql</span> in your Supabase SQL Editor to enable reporting views, management intelligence, and exports.
            </p>
          </div>
        </div>
      )}

      {errorMsg && (
        <div role="alert" className="rounded-lg border border-red-200 bg-red-50 px-4 py-3 text-xs text-red-800">
          {errorMsg}
        </div>
      )}

      {/* ===================================================================== */}
      {/* TAB 1: REPORTS CENTRE                                                 */}
      {/* ===================================================================== */}
      {activeTab === 'reports' && activeReportDef && (
        <div className="grid grid-cols-1 gap-6 lg:grid-cols-12">
          {/* Left Report Selector */}
          <aside className="space-y-2 rounded-xl border border-slate-200 bg-white p-3 lg:col-span-3 lg:self-start">
            <div className="px-2 py-1">
              <p className="text-[11px] font-semibold tracking-wider text-slate-400 uppercase">
                Authorized Reports ({currentUser.role})
              </p>
            </div>
            <div className="space-y-1">
              {allowedReports.map((rep) => {
                const selected = rep.key === activeReportDef.key;
                return (
                  <button
                    key={rep.key}
                    type="button"
                    onClick={() => handleSelectReport(rep.key)}
                    className={`w-full rounded-lg px-3 py-2.5 text-left transition-colors ${
                      selected
                        ? 'bg-[#0F172A] text-white'
                        : 'text-slate-700 hover:bg-slate-50'
                    }`}
                  >
                    <p className="text-xs font-semibold">{rep.shortLabel}</p>
                    <p className={`mt-0.5 line-clamp-2 text-[11px] ${selected ? 'text-slate-300' : 'text-slate-500'}`}>
                      {rep.description}
                    </p>
                  </button>
                );
              })}
            </div>
          </aside>

          {/* Main Report Workspace */}
          <div className="space-y-4 lg:col-span-9">
            {/* Report Header + Export Actions */}
            <div className="flex flex-col gap-4 rounded-xl border border-slate-200 bg-white p-5 sm:flex-row sm:items-center sm:justify-between">
              <div className="min-w-0">
                <h2 className="font-display text-lg font-semibold text-slate-900">
                  {activeReportDef.title}
                </h2>
                <p className="mt-0.5 text-xs text-slate-600">{activeReportDef.description}</p>
              </div>

              <div className="flex flex-wrap items-center gap-2 shrink-0">
                <button
                  type="button"
                  disabled={loading || exporting !== null || Boolean(migrationRequired)}
                  onClick={() => handleExport('xlsx')}
                  className="inline-flex items-center gap-1.5 rounded-lg border border-slate-200 bg-white px-3 py-2 text-xs font-medium text-slate-700 hover:bg-slate-50 disabled:opacity-50 whitespace-nowrap"
                >
                  <FileSpreadsheet className="h-3.5 w-3.5 text-emerald-700" />
                  {exporting === 'xlsx' ? 'Exporting...' : 'Excel (.xlsx)'}
                </button>
                <button
                  type="button"
                  disabled={loading || exporting !== null || Boolean(migrationRequired)}
                  onClick={() => handleExport('pdf')}
                  className="inline-flex items-center gap-1.5 rounded-lg bg-[#0F172A] px-3 py-2 text-xs font-medium text-white hover:bg-[#1E293B] disabled:opacity-50 whitespace-nowrap"
                >
                  <Download className="h-3.5 w-3.5 text-blue-300" />
                  {exporting === 'pdf' ? 'Rendering...' : 'PDF'}
                </button>
                <button
                  type="button"
                  disabled={loading || exporting !== null || Boolean(migrationRequired)}
                  onClick={() => handleExport('csv')}
                  className="inline-flex items-center gap-1.5 rounded-lg border border-slate-200 bg-white px-3 py-2 text-xs font-medium text-slate-700 hover:bg-slate-50 disabled:opacity-50 whitespace-nowrap"
                >
                  <Download className="h-3.5 w-3.5 text-slate-600" />
                  {exporting === 'csv' ? 'Exporting...' : 'CSV'}
                </button>
              </div>
            </div>

            {/* Report Filter Bar */}
            <form
              onSubmit={handleSearchSubmit}
              className="space-y-3 rounded-xl border border-slate-200 bg-white p-4"
            >
              <div className="grid grid-cols-1 gap-3 sm:grid-cols-2 lg:grid-cols-4">
                <div className="relative">
                  <Search className="pointer-events-none absolute top-1/2 left-3 h-4 w-4 -translate-y-1/2 text-slate-400" />
                  <input
                    type="search"
                    value={searchInput}
                    onChange={(e) => setSearchInput(e.target.value)}
                    placeholder="Search reference, asset, person..."
                    className="h-9 w-full rounded-lg border border-slate-200 bg-slate-50 pr-3 pl-9 text-xs text-slate-900 placeholder:text-slate-400 focus:border-blue-600 focus:bg-white focus:outline-none"
                  />
                </div>

                <div className="flex items-center gap-2">
                  <label htmlFor="rep-date-from" className="text-[11px] font-medium text-slate-500 shrink-0">
                    From
                  </label>
                  <input
                    id="rep-date-from"
                    type="date"
                    value={filters.date_from || ''}
                    onChange={(e) =>
                      setFilters((prev) => ({
                        ...prev,
                        page: 1,
                        date_from: e.target.value || undefined,
                      }))
                    }
                    className="h-9 w-full rounded-lg border border-slate-200 bg-white px-2.5 text-xs text-slate-700 focus:border-blue-600 focus:outline-none"
                  />
                </div>

                <div className="flex items-center gap-2">
                  <label htmlFor="rep-date-to" className="text-[11px] font-medium text-slate-500 shrink-0">
                    To
                  </label>
                  <input
                    id="rep-date-to"
                    type="date"
                    value={filters.date_to || ''}
                    onChange={(e) =>
                      setFilters((prev) => ({
                        ...prev,
                        page: 1,
                        date_to: e.target.value || undefined,
                      }))
                    }
                    className="h-9 w-full rounded-lg border border-slate-200 bg-white px-2.5 text-xs text-slate-700 focus:border-blue-600 focus:outline-none"
                  />
                </div>

                {canFilterDept &&
                activeReportDef.key !== 'inventory_stock' &&
                activeReportDef.key !== 'equipment_movement' &&
                activeReportDef.key !== 'faulty_maintenance' ? (
                  <select
                    aria-label="Filter by department"
                    value={filters.department_id || 'ALL'}
                    onChange={(e) =>
                      setFilters((prev) => ({
                        ...prev,
                        page: 1,
                        department_id: e.target.value === 'ALL' ? undefined : e.target.value,
                      }))
                    }
                    className="h-9 rounded-lg border border-slate-200 bg-white px-2.5 text-xs text-slate-700 focus:border-blue-600 focus:outline-none"
                  >
                    <option value="ALL">All Departments</option>
                    {departments.map((d) => (
                      <option key={d.id} value={d.id}>
                        {d.code} · {d.name}
                      </option>
                    ))}
                  </select>
                ) : (
                  <div className="flex items-center gap-2">
                    <button
                      type="submit"
                      className="h-9 flex-1 rounded-lg bg-[#0F172A] px-3 text-xs font-medium text-white hover:bg-[#1E293B]"
                    >
                      Search
                    </button>
                    <button
                      type="button"
                      onClick={resetReportFilters}
                      className="inline-flex h-9 items-center gap-1 rounded-lg border border-slate-200 bg-white px-2.5 text-xs font-medium text-slate-600 hover:bg-slate-50"
                    >
                      <FilterX className="h-3.5 w-3.5" />
                    </button>
                  </div>
                )}
              </div>

              {/* Context-Specific Secondary Filters */}
              <div className="flex flex-wrap items-center gap-2.5 border-t border-slate-100 pt-3">
                {(activeReportDef.key === 'inventory_stock' ||
                  activeReportDef.key === 'equipment_movement' ||
                  activeReportDef.key === 'faulty_maintenance') && (
                  <select
                    aria-label="Filter by equipment category"
                    value={filters.category_id || 'ALL'}
                    onChange={(e) =>
                      setFilters((prev) => ({
                        ...prev,
                        page: 1,
                        category_id: e.target.value === 'ALL' ? undefined : e.target.value,
                      }))
                    }
                    className="h-8 rounded-lg border border-slate-200 bg-white px-2.5 text-xs text-slate-700"
                  >
                    <option value="ALL">All Categories</option>
                    {categories.map((cat) => (
                      <option key={cat.id} value={cat.id}>
                        {cat.name}
                      </option>
                    ))}
                  </select>
                )}

                {activeReportDef.key === 'inventory_stock' && (
                  <>
                    <select
                      aria-label="Filter by equipment status"
                      value={filters.status || 'ALL'}
                      onChange={(e) =>
                        setFilters((prev) => ({
                          ...prev,
                          page: 1,
                          status: e.target.value === 'ALL' ? undefined : e.target.value,
                        }))
                      }
                      className="h-8 rounded-lg border border-slate-200 bg-white px-2.5 text-xs text-slate-700"
                    >
                      <option value="ALL">All Statuses</option>
                      {EQUIPMENT_STATUSES.map((st) => (
                        <option key={st} value={st}>
                          {st}
                        </option>
                      ))}
                    </select>
                    <select
                      aria-label="Filter by tracking mode"
                      value={filters.tracking_mode || 'ALL'}
                      onChange={(e) =>
                        setFilters((prev) => ({
                          ...prev,
                          page: 1,
                          tracking_mode: e.target.value === 'ALL' ? undefined : e.target.value,
                        }))
                      }
                      className="h-8 rounded-lg border border-slate-200 bg-white px-2.5 text-xs text-slate-700"
                    >
                      <option value="ALL">All Modes</option>
                      <option value="serialized">Serialized</option>
                      <option value="quantity">Quantity Batch</option>
                    </select>
                  </>
                )}

                {activeReportDef.key === 'requests_approvals' && (
                  <>
                    <select
                      aria-label="Filter by request status"
                      value={filters.status || 'ALL'}
                      onChange={(e) =>
                        setFilters((prev) => ({
                          ...prev,
                          page: 1,
                          status: e.target.value === 'ALL' ? undefined : e.target.value,
                        }))
                      }
                      className="h-8 rounded-lg border border-slate-200 bg-white px-2.5 text-xs text-slate-700"
                    >
                      <option value="ALL">All Request Statuses</option>
                      {EQUIPMENT_REQUEST_STATUSES.map((st) => (
                        <option key={st} value={st}>
                          {st}
                        </option>
                      ))}
                    </select>
                    <select
                      aria-label="Filter by purpose"
                      value={filters.purpose || 'ALL'}
                      onChange={(e) =>
                        setFilters((prev) => ({
                          ...prev,
                          page: 1,
                          purpose: e.target.value === 'ALL' ? undefined : e.target.value,
                        }))
                      }
                      className="h-8 rounded-lg border border-slate-200 bg-white px-2.5 text-xs text-slate-700"
                    >
                      <option value="ALL">All Purposes</option>
                      {REQUEST_PURPOSES.map((p) => (
                        <option key={p} value={p}>
                          {p}
                        </option>
                      ))}
                    </select>
                  </>
                )}

                {activeReportDef.key === 'gate_pass_security' && (
                  <select
                    aria-label="Filter by gate pass status"
                    value={filters.status || 'ALL'}
                    onChange={(e) =>
                      setFilters((prev) => ({
                        ...prev,
                        page: 1,
                        status: e.target.value === 'ALL' ? undefined : e.target.value,
                      }))
                    }
                    className="h-8 rounded-lg border border-slate-200 bg-white px-2.5 text-xs text-slate-700"
                  >
                    <option value="ALL">All Gate Pass Statuses</option>
                    <option value="Active">Active</option>
                    <option value="Used">Used (Exited)</option>
                    <option value="Voided">Voided</option>
                  </select>
                )}

                {activeReportDef.key === 'returns_discrepancies' && (
                  <>
                    <select
                      aria-label="Filter by return status"
                      value={filters.status || 'ALL'}
                      onChange={(e) =>
                        setFilters((prev) => ({
                          ...prev,
                          page: 1,
                          status: e.target.value === 'ALL' ? undefined : e.target.value,
                        }))
                      }
                      className="h-8 rounded-lg border border-slate-200 bg-white px-2.5 text-xs text-slate-700"
                    >
                      <option value="ALL">All Return Statuses</option>
                      {EQUIPMENT_RETURN_STATUSES.map((st) => (
                        <option key={st} value={st}>
                          {st}
                        </option>
                      ))}
                    </select>
                    <label className="inline-flex cursor-pointer items-center gap-1.5 rounded-lg border border-slate-200 bg-slate-50 px-2.5 py-1 text-xs text-slate-700">
                      <input
                        type="checkbox"
                        checked={Boolean(filters.discrepancy_only)}
                        onChange={(e) =>
                          setFilters((prev) => ({
                            ...prev,
                            page: 1,
                            discrepancy_only: e.target.checked,
                          }))
                        }
                      />
                      Discrepancies Only
                    </label>
                  </>
                )}

                {activeReportDef.key === 'installation_activation' && (
                  <select
                    aria-label="Filter by installation outcome"
                    value={filters.outcome || 'ALL'}
                    onChange={(e) =>
                      setFilters((prev) => ({
                        ...prev,
                        page: 1,
                        outcome: e.target.value === 'ALL' ? undefined : e.target.value,
                      }))
                    }
                    className="h-8 rounded-lg border border-slate-200 bg-white px-2.5 text-xs text-slate-700"
                  >
                    <option value="ALL">All Outcomes</option>
                    {INSTALLATION_OUTCOMES.map((out) => (
                      <option key={out} value={out}>
                        {out}
                      </option>
                    ))}
                  </select>
                )}

                {activeReportDef.key === 'outstanding_overdue' && (
                  <>
                    <select
                      aria-label="Filter by purpose"
                      value={filters.purpose || 'ALL'}
                      onChange={(e) =>
                        setFilters((prev) => ({
                          ...prev,
                          page: 1,
                          purpose: e.target.value === 'ALL' ? undefined : e.target.value,
                        }))
                      }
                      className="h-8 rounded-lg border border-slate-200 bg-white px-2.5 text-xs text-slate-700"
                    >
                      <option value="ALL">All Purposes</option>
                      {REQUEST_PURPOSES.map((p) => (
                        <option key={p} value={p}>
                          {p}
                        </option>
                      ))}
                    </select>
                    <label className="inline-flex cursor-pointer items-center gap-1.5 rounded-lg border border-slate-200 bg-slate-50 px-2.5 py-1 text-xs text-slate-700">
                      <input
                        type="checkbox"
                        checked={Boolean(filters.overdue_only)}
                        onChange={(e) =>
                          setFilters((prev) => ({
                            ...prev,
                            page: 1,
                            overdue_only: e.target.checked,
                          }))
                        }
                      />
                      Overdue Only
                    </label>
                  </>
                )}

                {activeReportDef.key === 'faulty_maintenance' && (
                  <select
                    aria-label="Filter by repair status"
                    value={filters.status || 'ALL'}
                    onChange={(e) =>
                      setFilters((prev) => ({
                        ...prev,
                        page: 1,
                        status: e.target.value === 'ALL' ? undefined : e.target.value,
                      }))
                    }
                    className="h-8 rounded-lg border border-slate-200 bg-white px-2.5 text-xs text-slate-700"
                  >
                    <option value="ALL">Faulty & Under Maintenance</option>
                    <option value="Under Maintenance">Under Maintenance Only</option>
                    <option value="Faulty">Faulty Only</option>
                  </select>
                )}

                {activeReportDef.key === 'employee_activity_audit' && (
                  <>
                    <select
                      aria-label="Filter by role"
                      value={filters.role || 'ALL'}
                      onChange={(e) =>
                        setFilters((prev) => ({
                          ...prev,
                          page: 1,
                          role: e.target.value === 'ALL' ? undefined : e.target.value,
                        }))
                      }
                      className="h-8 rounded-lg border border-slate-200 bg-white px-2.5 text-xs text-slate-700"
                    >
                      <option value="ALL">All Roles</option>
                      {TCEMS_ROLES.map((r) => (
                        <option key={r} value={r}>
                          {r}
                        </option>
                      ))}
                    </select>
                    <select
                      aria-label="Filter by event category"
                      value={filters.event_type || 'ALL'}
                      onChange={(e) =>
                        setFilters((prev) => ({
                          ...prev,
                          page: 1,
                          event_type: e.target.value === 'ALL' ? undefined : e.target.value,
                        }))
                      }
                      className="h-8 rounded-lg border border-slate-200 bg-white px-2.5 text-xs text-slate-700"
                    >
                      <option value="ALL">All Categories</option>
                      <option value="Identity & Roles">Identity & Roles</option>
                      <option value="Departments">Departments</option>
                      <option value="Security & Auth">Security & Auth</option>
                      <option value="Inventory & Stock">Inventory & Stock</option>
                      <option value="Requests & Approvals">Requests & Approvals</option>
                      <option value="Gate Passes & Security">Gate Passes & Security</option>
                      <option value="Returns & Discrepancies">Returns & Discrepancies</option>
                      <option value="Installations & Lifecycle">Installations & Lifecycle</option>
                    </select>
                  </>
                )}

                <div className="ml-auto flex items-center gap-2">
                  <button
                    type="submit"
                    className="h-8 rounded-lg bg-[#0F172A] px-3 text-xs font-medium text-white hover:bg-[#1E293B]"
                  >
                    Apply Filters
                  </button>
                  <button
                    type="button"
                    onClick={resetReportFilters}
                    className="inline-flex h-8 items-center gap-1 rounded-lg border border-slate-200 bg-white px-2.5 text-xs font-medium text-slate-600 hover:bg-slate-50"
                  >
                    <FilterX className="h-3.5 w-3.5" />
                    Reset
                  </button>
                </div>
              </div>
            </form>

            {/* Summary KPI Strip */}
            {reportData && !reportData.migrationRequired && (
              <div className="grid grid-cols-2 gap-3 sm:grid-cols-3 lg:grid-cols-4">
                {activeReportDef.summaryLabels.map((sf) => (
                  <div key={sf.key} className="rounded-xl border border-slate-200 bg-white px-4 py-3">
                    <p className="text-[11px] font-medium text-slate-500">{sf.label}</p>
                    <p className="font-display mt-1 text-lg font-semibold text-slate-900 tabular-nums">
                      {formatCellValue(reportData.summary?.[sf.key], 'number')}
                    </p>
                  </div>
                ))}
              </div>
            )}

            {/* Report Data Table */}
            <div className="overflow-hidden rounded-xl border border-slate-200 bg-white">
              <div className="overflow-x-auto">
                <table className="w-full text-left text-xs">
                  <thead>
                    <tr className="border-b border-slate-200 bg-slate-50/80 text-slate-600">
                      {activeReportDef.columns.map((col) => (
                        <th
                          key={col.key}
                          className={`px-3.5 py-3 font-semibold whitespace-nowrap ${
                            col.align === 'right' ? 'text-right' : 'text-left'
                          }`}
                        >
                          {col.sortable ? (
                            <button
                              type="button"
                              onClick={() => handleSort(col.key)}
                              className="inline-flex items-center gap-1 hover:text-slate-900"
                            >
                              {col.label}
                              <ArrowDownUp className="h-3 w-3 text-slate-400" />
                            </button>
                          ) : (
                            col.label
                          )}
                        </th>
                      ))}
                    </tr>
                  </thead>
                  <tbody className="divide-y divide-slate-100">
                    {loading ? (
                      Array.from({ length: 6 }).map((_, rIdx) => (
                        <tr key={rIdx}>
                          {activeReportDef.columns.map((col) => (
                            <td key={col.key} className="px-3.5 py-3">
                              <div className="h-3.5 w-16 animate-pulse rounded bg-slate-100" />
                            </td>
                          ))}
                        </tr>
                      ))
                    ) : !reportData || reportData.rows.length === 0 ? (
                      <tr>
                        <td colSpan={activeReportDef.columns.length} className="px-4 py-12 text-center">
                          <BarChart3 className="mx-auto h-6 w-6 text-slate-300" />
                          <p className="mt-2 text-sm font-medium text-slate-900">
                            No records match these report filters
                          </p>
                          <p className="mt-1 text-xs text-slate-500">
                            Try widening your date window, clearing search terms, or resetting filters.
                          </p>
                        </td>
                      </tr>
                    ) : (
                      reportData.rows.map((row, idx) => (
                        <tr key={String(row.id || row.allocation_id || idx)} className="hover:bg-slate-50/75">
                          {activeReportDef.columns.map((col) => {
                            const val = row[col.key];
                            const isMonoRef =
                              col.key === 'asset_id' ||
                              col.key === 'sku_code' ||
                              col.key === 'request_ref' ||
                              col.key === 'gate_pass_number' ||
                              col.key === 'return_ref' ||
                              col.key === 'installation_ref' ||
                              col.key === 'record_ref';
                            return (
                              <td
                                key={col.key}
                                className={`px-3.5 py-2.5 whitespace-nowrap ${
                                  col.align === 'right' ? 'text-right font-mono tabular-nums' : ''
                                } ${isMonoRef ? 'font-mono font-medium text-blue-800' : 'text-slate-700'}`}
                              >
                                {formatCellValue(val, col.format)}
                              </td>
                            );
                          })}
                        </tr>
                      ))
                    )}
                  </tbody>
                </table>
              </div>

              {/* Pagination Footer */}
              {reportData && reportData.pagination && (
                <div className="flex flex-wrap items-center justify-between gap-3 border-t border-slate-200 bg-slate-50/60 px-4 py-3 text-xs text-slate-600">
                  <div>
                    Total records:{' '}
                    <strong className="text-slate-900 tabular-nums">
                      {reportData.pagination.total_count}
                    </strong>{' '}
                    · Page{' '}
                    <strong className="text-slate-900 tabular-nums">
                      {reportData.pagination.page}
                    </strong>{' '}
                    of{' '}
                    <strong className="text-slate-900 tabular-nums">
                      {reportData.pagination.total_pages}
                    </strong>
                  </div>

                  <div className="flex items-center gap-2">
                    <select
                      aria-label="Rows per page"
                      value={filters.page_size || 25}
                      onChange={(e) =>
                        setFilters((prev) => ({
                          ...prev,
                          page: 1,
                          page_size: Number(e.target.value),
                        }))
                      }
                      className="h-8 rounded-md border border-slate-200 bg-white px-2 text-xs text-slate-700"
                    >
                      <option value={15}>15 / page</option>
                      <option value={25}>25 / page</option>
                      <option value={50}>50 / page</option>
                      <option value={100}>100 / page</option>
                    </select>

                    <button
                      type="button"
                      disabled={reportData.pagination.page <= 1 || loading}
                      onClick={() =>
                        setFilters((prev) => ({
                          ...prev,
                          page: Math.max((prev.page || 1) - 1, 1),
                        }))
                      }
                      className="inline-flex h-8 items-center gap-1 rounded-md border border-slate-200 bg-white px-2.5 text-xs font-medium text-slate-700 hover:bg-slate-50 disabled:opacity-40"
                    >
                      <ChevronLeft className="h-3.5 w-3.5" />
                      Prev
                    </button>
                    <button
                      type="button"
                      disabled={
                        reportData.pagination.page >= reportData.pagination.total_pages || loading
                      }
                      onClick={() =>
                        setFilters((prev) => ({
                          ...prev,
                          page: (prev.page || 1) + 1,
                        }))
                      }
                      className="inline-flex h-8 items-center gap-1 rounded-md border border-slate-200 bg-white px-2.5 text-xs font-medium text-slate-700 hover:bg-slate-50 disabled:opacity-40"
                    >
                      Next
                      <ChevronRight className="h-3.5 w-3.5" />
                    </button>
                  </div>
                </div>
              )}
            </div>
          </div>
        </div>
      )}

      {/* ===================================================================== */}
      {/* TAB 2: MANAGEMENT INTELLIGENCE                                        */}
      {/* ===================================================================== */}
      {activeTab === 'intelligence' && canViewIntelligence && (
        <div className="space-y-6">
          {/* Intelligence Filter Bar */}
          <div className="flex flex-wrap items-center gap-3 rounded-xl border border-slate-200 bg-white p-4">
            <div className="flex items-center gap-2">
              <label htmlFor="intel-date-from" className="text-xs font-medium text-slate-500">
                From
              </label>
              <input
                id="intel-date-from"
                type="date"
                value={intelDateFrom}
                onChange={(e) => setIntelDateFrom(e.target.value)}
                className="h-9 rounded-lg border border-slate-200 bg-white px-2.5 text-xs text-slate-700"
              />
            </div>
            <div className="flex items-center gap-2">
              <label htmlFor="intel-date-to" className="text-xs font-medium text-slate-500">
                To
              </label>
              <input
                id="intel-date-to"
                type="date"
                value={intelDateTo}
                onChange={(e) => setIntelDateTo(e.target.value)}
                className="h-9 rounded-lg border border-slate-200 bg-white px-2.5 text-xs text-slate-700"
              />
            </div>
            <select
              aria-label="Filter intelligence by department"
              value={intelDeptId}
              onChange={(e) => setIntelDeptId(e.target.value)}
              className="h-9 rounded-lg border border-slate-200 bg-white px-3 text-xs text-slate-700"
            >
              <option value="ALL">All Departments</option>
              {departments.map((d) => (
                <option key={d.id} value={d.id}>
                  {d.code} · {d.name}
                </option>
              ))}
            </select>
            {(intelDateFrom || intelDateTo || intelDeptId !== 'ALL') && (
              <button
                type="button"
                onClick={() => {
                  setIntelDateFrom('');
                  setIntelDateTo('');
                  setIntelDeptId('ALL');
                }}
                className="inline-flex h-9 items-center gap-1 rounded-lg border border-slate-200 bg-white px-3 text-xs font-medium text-slate-600 hover:bg-slate-50"
              >
                <FilterX className="h-3.5 w-3.5" />
                Reset
              </button>
            )}
          </div>

          {intelligenceData && !intelligenceData.migrationRequired && (
            <>
              {/* 4 Headline Intelligence Cards */}
              <div className="grid grid-cols-1 gap-4 sm:grid-cols-2 lg:grid-cols-4">
                <div className="rounded-xl border border-slate-200 bg-white p-5">
                  <p className="text-xs font-medium text-slate-500">Avg End-to-End Turnaround</p>
                  <p className="font-display mt-2 text-2xl font-semibold text-slate-900 tabular-nums">
                    {intelligenceData.approval_turnaround.avg_end_to_end_hours !== null
                      ? `${intelligenceData.approval_turnaround.avg_end_to_end_hours} h`
                      : '—'}
                  </p>
                  <p className="mt-1 text-xs text-slate-500 tabular-nums">
                    Across {intelligenceData.approval_turnaround.released_requests_count} released requests
                  </p>
                </div>

                <div className="rounded-xl border border-slate-200 bg-white p-5">
                  <p className="text-xs font-medium text-slate-500">On-Time Return Compliance</p>
                  <p className="font-display mt-2 text-2xl font-semibold text-emerald-700 tabular-nums">
                    {intelligenceData.return_compliance.compliance_rate_pct}%
                  </p>
                  <p className="mt-1 text-xs text-slate-500 tabular-nums">
                    {intelligenceData.return_compliance.currently_overdue_count} currently overdue of{' '}
                    {intelligenceData.return_compliance.total_returnable_requests} returnable
                  </p>
                </div>

                <div className="rounded-xl border border-slate-200 bg-white p-5">
                  <p className="text-xs font-medium text-slate-500">Installation Activation Rate</p>
                  <p className="font-display mt-2 text-2xl font-semibold text-blue-700 tabular-nums">
                    {intelligenceData.installation_performance.activation_completion_rate_pct}%
                  </p>
                  <p className="mt-1 text-xs text-slate-500 tabular-nums">
                    {intelligenceData.installation_performance.total_installed_units} units across{' '}
                    {intelligenceData.installation_performance.total_installations} installations
                  </p>
                </div>

                <div className="rounded-xl border border-slate-200 bg-white p-5">
                  <p className="text-xs font-medium text-slate-500">Outstanding Field Units</p>
                  <p className="font-display mt-2 text-2xl font-semibold text-slate-900 tabular-nums">
                    {intelligenceData.overdue_equipment.total_outstanding_units}
                  </p>
                  <p className="mt-1 text-xs text-amber-700 tabular-nums">
                    {intelligenceData.overdue_equipment.overdue_units} overdue units ·{' '}
                    {intelligenceData.overdue_equipment.distinct_outstanding_assets} distinct assets
                  </p>
                </div>
              </div>

              {/* Approval Stage Turnaround + Return Compliance + Installation SLA */}
              <div className="grid grid-cols-1 gap-6 lg:grid-cols-3">
                <div className="rounded-xl border border-slate-200 bg-white p-5">
                  <h3 className="font-display text-sm font-semibold text-slate-900">
                    Approval Stage Turnaround (Hours)
                  </h3>
                  <div className="mt-4 space-y-3 text-xs">
                    {[
                      {
                        label: 'Submission → Stock Verify',
                        val: intelligenceData.approval_turnaround.avg_submission_to_stock_hours,
                      },
                      {
                        label: 'Stock Verify → Finance',
                        val: intelligenceData.approval_turnaround.avg_stock_to_finance_hours,
                      },
                      {
                        label: 'Finance → MD Sign-Off',
                        val: intelligenceData.approval_turnaround.avg_finance_to_md_hours,
                      },
                      {
                        label: 'MD Sign-Off → Gate Release',
                        val: intelligenceData.approval_turnaround.avg_md_to_release_hours,
                      },
                    ].map((stage) => (
                      <div key={stage.label} className="flex items-center justify-between border-b border-slate-100 pb-2">
                        <span className="text-slate-600">{stage.label}</span>
                        <span className="font-mono font-semibold text-slate-900 tabular-nums">
                          {stage.val !== null ? `${stage.val} h` : '—'}
                        </span>
                      </div>
                    ))}
                  </div>
                </div>

                <div className="rounded-xl border border-slate-200 bg-white p-5">
                  <h3 className="font-display text-sm font-semibold text-slate-900">
                    Return Compliance Breakdown
                  </h3>
                  <div className="mt-4 space-y-3 text-xs">
                    <div className="flex justify-between border-b border-slate-100 pb-2">
                      <span className="text-slate-600">Returned On Time</span>
                      <span className="font-mono font-semibold text-emerald-700 tabular-nums">
                        {intelligenceData.return_compliance.returned_on_time_count}
                      </span>
                    </div>
                    <div className="flex justify-between border-b border-slate-100 pb-2">
                      <span className="text-slate-600">Returned Late</span>
                      <span className="font-mono font-semibold text-amber-700 tabular-nums">
                        {intelligenceData.return_compliance.returned_late_count}
                      </span>
                    </div>
                    <div className="flex justify-between border-b border-slate-100 pb-2">
                      <span className="text-slate-600">Currently Overdue</span>
                      <span className="font-mono font-semibold text-red-700 tabular-nums">
                        {intelligenceData.return_compliance.currently_overdue_count}
                      </span>
                    </div>
                    <div className="flex justify-between">
                      <span className="text-slate-600">Within Return Window</span>
                      <span className="font-mono font-semibold text-slate-900 tabular-nums">
                        {intelligenceData.return_compliance.within_return_window_count}
                      </span>
                    </div>
                  </div>
                </div>

                <div className="rounded-xl border border-slate-200 bg-white p-5">
                  <h3 className="font-display text-sm font-semibold text-slate-900">
                    Return Discrepancy Recovery
                  </h3>
                  <div className="mt-4 space-y-3 text-xs">
                    <div className="flex justify-between border-b border-slate-100 pb-2">
                      <span className="text-slate-600">Open Discrepancies / Units</span>
                      <span className="font-mono font-semibold text-red-700 tabular-nums">
                        {intelligenceData.discrepancy_trends.open_count} ({intelligenceData.discrepancy_trends.open_discrepancy_units} units)
                      </span>
                    </div>
                    <div className="flex justify-between border-b border-slate-100 pb-2">
                      <span className="text-slate-600">Recovered to Available</span>
                      <span className="font-mono font-semibold text-emerald-700 tabular-nums">
                        {intelligenceData.discrepancy_trends.recovered_available_units} units
                      </span>
                    </div>
                    <div className="flex justify-between border-b border-slate-100 pb-2">
                      <span className="text-slate-600">Recovered to Maintenance</span>
                      <span className="font-mono font-semibold text-amber-700 tabular-nums">
                        {intelligenceData.discrepancy_trends.recovered_maintenance_units} units
                      </span>
                    </div>
                    <div className="flex justify-between">
                      <span className="text-slate-600">Recovered to Faulty</span>
                      <span className="font-mono font-semibold text-slate-900 tabular-nums">
                        {intelligenceData.discrepancy_trends.recovered_faulty_units} units
                      </span>
                    </div>
                  </div>
                </div>
              </div>

              {/* Most Requested Equipment & Demand by Department */}
              <div className="grid grid-cols-1 gap-6 lg:grid-cols-2">
                <div className="rounded-xl border border-slate-200 bg-white p-5">
                  <div className="border-b border-slate-100 pb-3">
                    <h3 className="font-display text-sm font-semibold text-slate-900">
                      Most Requested Equipment (Active Revisions)
                    </h3>
                    <p className="mt-0.5 text-[11px] text-slate-500">
                      Separates distinct request counts from requested and allocated unit quantities.
                    </p>
                  </div>
                  <div className="mt-3 overflow-x-auto">
                    <table className="w-full text-left text-xs">
                      <thead>
                        <tr className="border-b border-slate-200 text-slate-500">
                          <th className="py-2 pr-3 font-medium">Equipment</th>
                          <th className="py-2 pr-3 font-medium">Mode</th>
                          <th className="py-2 pr-3 text-right font-medium">Requests</th>
                          <th className="py-2 pr-3 text-right font-medium">Req Units</th>
                          <th className="py-2 text-right font-medium">Alloc Units</th>
                        </tr>
                      </thead>
                      <tbody className="divide-y divide-slate-100">
                        {intelligenceData.most_requested_equipment.length === 0 ? (
                          <tr>
                            <td colSpan={5} className="py-6 text-center text-slate-500">
                              No submitted equipment requests in this window.
                            </td>
                          </tr>
                        ) : (
                          intelligenceData.most_requested_equipment.map((item) => (
                            <tr key={item.equipment_type_id}>
                              <td className="py-2 pr-3">
                                <div className="font-medium text-slate-900">{item.equipment_name}</div>
                                <div className="font-mono text-[11px] text-slate-500">{item.sku_code}</div>
                              </td>
                              <td className="py-2 pr-3 text-slate-600">{item.tracking_mode}</td>
                              <td className="py-2 pr-3 text-right font-mono tabular-nums text-slate-700">
                                {item.request_count}
                              </td>
                              <td className="py-2 pr-3 text-right font-mono font-semibold tabular-nums text-slate-900">
                                {item.requested_unit_quantity}
                              </td>
                              <td className="py-2 text-right font-mono tabular-nums text-blue-700">
                                {item.allocated_unit_quantity}
                              </td>
                            </tr>
                          ))
                        )}
                      </tbody>
                    </table>
                  </div>
                </div>

                <div className="rounded-xl border border-slate-200 bg-white p-5">
                  <div className="border-b border-slate-100 pb-3">
                    <h3 className="font-display text-sm font-semibold text-slate-900">
                      Equipment Demand by Department
                    </h3>
                    <p className="mt-0.5 text-[11px] text-slate-500">
                      Request volume, unit allocations, active field custody, and completed returns.
                    </p>
                  </div>
                  <div className="mt-3 overflow-x-auto">
                    <table className="w-full text-left text-xs">
                      <thead>
                        <tr className="border-b border-slate-200 text-slate-500">
                          <th className="py-2 pr-3 font-medium">Dept</th>
                          <th className="py-2 pr-3 text-right font-medium">Reqs</th>
                          <th className="py-2 pr-3 text-right font-medium">Req Units</th>
                          <th className="py-2 pr-3 text-right font-medium">Field Out</th>
                          <th className="py-2 text-right font-medium">Returned</th>
                        </tr>
                      </thead>
                      <tbody className="divide-y divide-slate-100">
                        {intelligenceData.demand_by_department.map((dept) => (
                          <tr key={dept.department_id}>
                            <td className="py-2 pr-3">
                              <span className="font-mono font-semibold text-slate-700">{dept.department_code}</span>{' '}
                              <span className="text-slate-600">{dept.department_name}</span>
                            </td>
                            <td className="py-2 pr-3 text-right font-mono tabular-nums">{dept.request_count}</td>
                            <td className="py-2 pr-3 text-right font-mono font-semibold tabular-nums text-slate-900">
                              {dept.requested_unit_quantity}
                            </td>
                            <td className="py-2 pr-3 text-right font-mono tabular-nums text-blue-700">
                              {dept.outstanding_unit_quantity}
                            </td>
                            <td className="py-2 text-right font-mono tabular-nums text-emerald-700">
                              {dept.returned_unit_quantity}
                            </td>
                          </tr>
                        ))}
                      </tbody>
                    </table>
                  </div>
                </div>
              </div>

              {/* Monthly Movements Trend */}
              <div className="rounded-xl border border-slate-200 bg-white p-5">
                <div className="border-b border-slate-100 pb-3">
                  <h3 className="font-display text-sm font-semibold text-slate-900">
                    Monthly Equipment Movement Telemetry
                  </h3>
                  <p className="mt-0.5 text-[11px] text-slate-500">
                    Distinguishes movement ledger events, distinct asset records moved, and stock-in unit quantities.
                  </p>
                </div>
                <div className="mt-4 overflow-x-auto">
                  <table className="w-full text-left text-xs">
                    <thead>
                      <tr className="border-b border-slate-200 text-slate-500">
                        <th className="py-2 pr-4 font-medium">Month</th>
                        <th className="py-2 pr-4 text-right font-medium">Movement Events</th>
                        <th className="py-2 pr-4 text-right font-medium">Distinct Assets</th>
                        <th className="py-2 pr-4 text-right font-medium">Stock-In Units</th>
                        <th className="py-2 pr-4 text-right font-medium">Releases</th>
                        <th className="py-2 pr-4 text-right font-medium">Installations</th>
                        <th className="py-2 text-right font-medium">Returns to Stock</th>
                      </tr>
                    </thead>
                    <tbody className="divide-y divide-slate-100">
                      {intelligenceData.monthly_movements.length === 0 ? (
                        <tr>
                          <td colSpan={7} className="py-6 text-center text-slate-500">
                            No stock movement events recorded for the selected period.
                          </td>
                        </tr>
                      ) : (
                        intelligenceData.monthly_movements.map((m) => (
                          <tr key={m.month_key}>
                            <td className="py-2 pr-4 font-medium text-slate-900">{m.month}</td>
                            <td className="py-2 pr-4 text-right font-mono tabular-nums">{m.movement_events}</td>
                            <td className="py-2 pr-4 text-right font-mono tabular-nums">{m.distinct_asset_records}</td>
                            <td className="py-2 pr-4 text-right font-mono tabular-nums text-emerald-700">
                              {m.stock_received_units}
                            </td>
                            <td className="py-2 pr-4 text-right font-mono tabular-nums text-blue-700">
                              {m.released_events}
                            </td>
                            <td className="py-2 pr-4 text-right font-mono tabular-nums">{m.installed_events}</td>
                            <td className="py-2 text-right font-mono tabular-nums">{m.returned_to_stock_events}</td>
                          </tr>
                        ))
                      )}
                    </tbody>
                  </table>
                </div>
              </div>
            </>
          )}
        </div>
      )}
    </motion.div>
  );
};
