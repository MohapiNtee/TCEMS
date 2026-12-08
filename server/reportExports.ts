import ExcelJS from 'exceljs';
import { jsPDF } from 'jspdf';
import type {
  Phase4ReportResponse,
  ReportFilterState,
  ReportKey,
  SystemBranding,
} from '../src/types/tcems.ts';
import { DEFAULT_SYSTEM_BRANDING } from './phase5Routes.ts';

export interface ReportColumnDef {
  key: string;
  label: string;
  width: number;
  minPdfWidth?: number;
  format?: 'text' | 'number' | 'date' | 'datetime' | 'boolean';
}

export interface ReportSummaryDef {
  key: string;
  label: string;
}

export const REPORT_DEFINITIONS: Record<
  ReportKey,
  {
    title: string;
    subtitle: string;
    columns: ReportColumnDef[];
    summaryFields: ReportSummaryDef[];
  }
> = {
  inventory_stock: {
    title: 'Inventory and Stock Report',
    subtitle: 'Live physical stock posture across lifecycle buckets and warehouse locations',
    columns: [
      { key: 'asset_id', label: 'Asset ID', width: 15, minPdfWidth: 58 },
      { key: 'sku_code', label: 'SKU', width: 14, minPdfWidth: 50 },
      { key: 'equipment_name', label: 'Equipment', width: 26 },
      { key: 'category_name', label: 'Category', width: 18 },
      { key: 'tracking_mode', label: 'Mode', width: 12 },
      { key: 'serial_identifiers', label: 'Serial Identifiers', width: 24 },
      { key: 'condition', label: 'Condition', width: 13, minPdfWidth: 46 },
      { key: 'status', label: 'Status', width: 16 },
      { key: 'current_location', label: 'Warehouse Loc', width: 18 },
      { key: 'current_custodian_name', label: 'Custodian', width: 22 },
      { key: 'date_received', label: 'Received', width: 13, minPdfWidth: 52, format: 'date' },
      { key: 'quantity', label: 'Total', width: 9, minPdfWidth: 28, format: 'number' },
      { key: 'available_quantity', label: 'Avail', width: 9, minPdfWidth: 28, format: 'number' },
      { key: 'reserved_quantity', label: 'Rsrv', width: 9, minPdfWidth: 28, format: 'number' },
      { key: 'released_quantity', label: 'Rel', width: 9, minPdfWidth: 26, format: 'number' },
      { key: 'installed_quantity', label: 'Inst', width: 9, minPdfWidth: 26, format: 'number' },
      { key: 'pending_return_quantity', label: 'Pend Ret', width: 10, minPdfWidth: 34, format: 'number' },
      { key: 'under_maintenance_quantity', label: 'Maint', width: 9, minPdfWidth: 30, format: 'number' },
      { key: 'faulty_quantity', label: 'Faulty', width: 9, minPdfWidth: 30, format: 'number' },
    ],
    summaryFields: [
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
  equipment_movement: {
    title: 'Equipment Movement Report',
    subtitle: 'Immutable ledger of stock receipts, reservations, releases, installations, and returns',
    columns: [
      { key: 'created_at', label: 'Timestamp', width: 20, minPdfWidth: 74, format: 'datetime' },
      { key: 'asset_id', label: 'Asset ID', width: 15, minPdfWidth: 56 },
      { key: 'equipment_name', label: 'Equipment', width: 24 },
      { key: 'category_name', label: 'Category', width: 18 },
      { key: 'movement_type', label: 'Movement Type', width: 24 },
      { key: 'quantity_delta', label: 'Delta', width: 9, format: 'number' },
      { key: 'quantity_after', label: 'Qty After', width: 10, format: 'number' },
      { key: 'previous_status', label: 'Prev Status', width: 15 },
      { key: 'new_status', label: 'New Status', width: 16 },
      { key: 'new_location', label: 'Location', width: 18 },
      { key: 'performed_by_email', label: 'Actor', width: 24 },
      { key: 'performed_by_role', label: 'Role', width: 16 },
      { key: 'reason', label: 'Reason', width: 30 },
    ],
    summaryFields: [
      { key: 'total_movements', label: 'Movement Events' },
      { key: 'distinct_assets_moved', label: 'Distinct Assets' },
      { key: 'stock_in_units', label: 'Stock-In Units' },
      { key: 'release_movements', label: 'Release/Install Events' },
      { key: 'return_movements', label: 'Return/Recovery Events' },
    ],
  },
  departmental_usage: {
    title: 'Departmental Equipment Usage Report',
    subtitle: 'Departmental request volume, field deployment, installation, return, and overdue breakdown',
    columns: [
      { key: 'department_code', label: 'Code', width: 10, minPdfWidth: 38 },
      { key: 'department_name', label: 'Department', width: 24 },
      { key: 'cost_center', label: 'Cost Center', width: 14 },
      { key: 'is_active', label: 'Active', width: 10, format: 'boolean' },
      { key: 'total_requests', label: 'Requests', width: 11, format: 'number' },
      { key: 'approved_requests', label: 'Approved', width: 11, format: 'number' },
      { key: 'released_requests', label: 'Released', width: 11, format: 'number' },
      { key: 'rejected_or_cancelled_requests', label: 'Rej/Canc', width: 11, format: 'number' },
      { key: 'active_allocations_count', label: 'Open Allocs', width: 12, format: 'number' },
      { key: 'released_outstanding_units', label: 'Released Units', width: 14, format: 'number' },
      { key: 'installed_active_units', label: 'Installed Units', width: 14, format: 'number' },
      { key: 'pending_return_units', label: 'Pending Return', width: 14, format: 'number' },
      { key: 'returned_units', label: 'Returned Units', width: 14, format: 'number' },
      { key: 'overdue_allocations_count', label: 'Overdue Allocs', width: 14, format: 'number' },
      { key: 'completed_returns_count', label: 'Completed Returns', width: 16, format: 'number' },
    ],
    summaryFields: [
      { key: 'total_departments', label: 'Departments' },
      { key: 'total_requests', label: 'Total Requests' },
      { key: 'total_released_outstanding_units', label: 'Released Units' },
      { key: 'total_installed_units', label: 'Installed Units' },
      { key: 'total_returned_units', label: 'Returned Units' },
      { key: 'total_overdue_allocations', label: 'Overdue Allocations' },
    ],
  },
  requests_approvals: {
    title: 'Equipment Requests and Approvals Report',
    subtitle: 'Active revision request status, stage timestamps, quantities, and approval turnaround',
    columns: [
      { key: 'request_ref', label: 'Request Ref', width: 16, minPdfWidth: 62 },
      { key: 'status', label: 'Status', width: 24 },
      { key: 'approval_revision', label: 'Rev', width: 7, format: 'number' },
      { key: 'requester_name', label: 'Requester', width: 22 },
      { key: 'department_code', label: 'Dept', width: 10 },
      { key: 'client_or_recipient', label: 'Client / Recipient', width: 22 },
      { key: 'purpose', label: 'Purpose', width: 16 },
      { key: 'commercial_status', label: 'Commercial', width: 12 },
      { key: 'requested_units', label: 'Req Units', width: 11, format: 'number' },
      { key: 'allocated_units', label: 'Alloc Units', width: 11, format: 'number' },
      { key: 'submitted_at', label: 'Submitted', width: 19, minPdfWidth: 72, format: 'datetime' },
      { key: 'released_at', label: 'Released', width: 19, minPdfWidth: 72, format: 'datetime' },
      { key: 'turnaround_hours', label: 'Turnaround (h)', width: 14, format: 'number' },
      { key: 'expected_return_date', label: 'Expected Return', width: 14, minPdfWidth: 52, format: 'date' },
    ],
    summaryFields: [
      { key: 'total_requests', label: 'Total Requests' },
      { key: 'pending_approval_count', label: 'Pending Action' },
      { key: 'approved_or_released_count', label: 'Approved / Released' },
      { key: 'rejected_or_cancelled_count', label: 'Rejected / Cancelled' },
      { key: 'total_requested_units', label: 'Requested Units' },
      { key: 'total_allocated_units', label: 'Allocated Units' },
      { key: 'avg_turnaround_hours', label: 'Avg Turnaround (h)' },
    ],
  },
  gate_pass_security: {
    title: 'Digital Gate Pass and Security Release Report',
    subtitle: 'Authorized gate passes and masked security collector exit verifications',
    columns: [
      { key: 'gate_pass_number', label: 'Gate Pass #', width: 16, minPdfWidth: 62 },
      { key: 'status', label: 'Status', width: 12 },
      { key: 'request_ref', label: 'Request Ref', width: 16, minPdfWidth: 62 },
      { key: 'approval_revision', label: 'Rev', width: 7, format: 'number' },
      { key: 'requester_name', label: 'Requester', width: 22 },
      { key: 'department_code', label: 'Dept', width: 10 },
      { key: 'client_or_recipient', label: 'Client / Site', width: 22 },
      { key: 'purpose', label: 'Purpose', width: 16 },
      { key: 'authorized_units', label: 'Auth Units', width: 11, format: 'number' },
      { key: 'verified_total_units', label: 'Exit Units', width: 11, format: 'number' },
      { key: 'collector_name', label: 'Collector', width: 20 },
      { key: 'collector_id_masked', label: 'Collector ID (Masked)', width: 18 },
      { key: 'vehicle_registration', label: 'Vehicle Reg', width: 14 },
      { key: 'security_officer_name', label: 'Security Officer', width: 20 },
      { key: 'issued_at', label: 'Issued', width: 19, minPdfWidth: 72, format: 'datetime' },
      { key: 'used_at', label: 'Exited', width: 19, minPdfWidth: 72, format: 'datetime' },
    ],
    summaryFields: [
      { key: 'total_gate_passes', label: 'Total Gate Passes' },
      { key: 'active_count', label: 'Active' },
      { key: 'used_count', label: 'Used (Exited)' },
      { key: 'voided_count', label: 'Voided' },
      { key: 'total_verified_units', label: 'Verified Exit Units' },
    ],
  },
  returns_discrepancies: {
    title: 'Equipment Returns and Discrepancies Report',
    subtitle: 'Gate entry verification, warehouse condition classification, and discrepancy accountability',
    columns: [
      { key: 'return_ref', label: 'Return Ref', width: 16, minPdfWidth: 62 },
      { key: 'status', label: 'Status', width: 24 },
      { key: 'request_ref', label: 'Request Ref', width: 16, minPdfWidth: 62 },
      { key: 'gate_pass_number', label: 'Gate Pass #', width: 16, minPdfWidth: 62 },
      { key: 'department_code', label: 'Dept', width: 10 },
      { key: 'client_or_recipient', label: 'Client', width: 22 },
      { key: 'returner_name', label: 'Returner', width: 20 },
      { key: 'returner_id_masked', label: 'Returner ID (Masked)', width: 18 },
      { key: 'initiated_units', label: 'Initiated', width: 10, format: 'number' },
      { key: 'security_received_units', label: 'Sec Rcvd', width: 10, format: 'number' },
      { key: 'stock_confirmed_units', label: 'Stock Conf', width: 11, format: 'number' },
      { key: 'available_units', label: 'Avail', width: 9, format: 'number' },
      { key: 'maintenance_units', label: 'Maint', width: 9, format: 'number' },
      { key: 'faulty_units', label: 'Faulty', width: 9, format: 'number' },
      { key: 'discrepancy_units', label: 'Disc Units', width: 11, format: 'number' },
      { key: 'initiated_at', label: 'Initiated', width: 19, minPdfWidth: 72, format: 'datetime' },
      { key: 'completed_at', label: 'Completed', width: 19, minPdfWidth: 72, format: 'datetime' },
    ],
    summaryFields: [
      { key: 'total_returns', label: 'Total Returns' },
      { key: 'completed_clean_count', label: 'Completed Clean' },
      { key: 'completed_with_discrepancy_count', label: 'Completed w/ Discrepancy' },
      { key: 'pending_count', label: 'Pending Receipt' },
      { key: 'total_returned_units', label: 'Confirmed Units' },
      { key: 'open_discrepancy_units', label: 'Open Discrepancy Units' },
    ],
  },
  installation_activation: {
    title: 'Installation and Activation Report',
    subtitle: 'Technician commissioning records, activation dates, and site deployment metrics',
    columns: [
      { key: 'installation_ref', label: 'Installation Ref', width: 16, minPdfWidth: 62 },
      { key: 'outcome', label: 'Outcome', width: 26 },
      { key: 'request_ref', label: 'Request Ref', width: 16, minPdfWidth: 62 },
      { key: 'gate_pass_number', label: 'Gate Pass #', width: 16, minPdfWidth: 62 },
      { key: 'department_code', label: 'Dept', width: 10 },
      { key: 'client_or_recipient', label: 'Client / Recipient', width: 22 },
      { key: 'actual_installation_location', label: 'Site Location', width: 24 },
      { key: 'installer_name', label: 'Technician', width: 20 },
      { key: 'installed_units', label: 'Installed Units', width: 14, format: 'number' },
      { key: 'installation_date', label: 'Installed Date', width: 14, minPdfWidth: 52, format: 'date' },
      { key: 'activation_date', label: 'Activated Date', width: 14, minPdfWidth: 52, format: 'date' },
      { key: 'activation_days', label: 'Days to Activate', width: 15, format: 'number' },
      { key: 'activation_confirmed_by_name', label: 'Activated By', width: 20 },
    ],
    summaryFields: [
      { key: 'total_installations', label: 'Installations' },
      { key: 'completed_activated_count', label: 'Completed & Activated' },
      { key: 'pending_activation_count', label: 'Pending Activation' },
      { key: 'partially_commissioned_count', label: 'Partially Commissioned' },
      { key: 'total_installed_units', label: 'Installed Units' },
      { key: 'activation_rate_pct', label: 'Activation Rate (%)' },
    ],
  },
  outstanding_overdue: {
    title: 'Outstanding and Overdue Equipment Report',
    subtitle: 'Open field custody quantities, return deadlines, and overdue allocations',
    columns: [
      { key: 'request_ref', label: 'Request Ref', width: 16, minPdfWidth: 62 },
      { key: 'gate_pass_number', label: 'Gate Pass #', width: 16, minPdfWidth: 62 },
      { key: 'asset_id', label: 'Asset ID', width: 15, minPdfWidth: 58 },
      { key: 'equipment_name', label: 'Equipment', width: 24 },
      { key: 'serial_identifiers', label: 'Serials', width: 22 },
      { key: 'requester_name', label: 'Requester', width: 20 },
      { key: 'department_code', label: 'Dept', width: 10 },
      { key: 'client_or_recipient', label: 'Client', width: 22 },
      { key: 'purpose', label: 'Purpose', width: 15 },
      { key: 'released_outstanding_qty', label: 'Rel Out', width: 10, format: 'number' },
      { key: 'installed_active_qty', label: 'Installed', width: 10, format: 'number' },
      { key: 'pending_return_qty', label: 'Pend Ret', width: 10, format: 'number' },
      { key: 'discrepancy_pending_qty', label: 'Disc Held', width: 10, format: 'number' },
      { key: 'total_outstanding_qty', label: 'Total Out', width: 10, format: 'number' },
      { key: 'expected_return_date', label: 'Due Date', width: 13, minPdfWidth: 52, format: 'date' },
      { key: 'days_overdue', label: 'Days Overdue', width: 13, format: 'number' },
      { key: 'overdue_status', label: 'Return Status', width: 20 },
    ],
    summaryFields: [
      { key: 'total_open_allocations', label: 'Open Allocations' },
      { key: 'total_outstanding_units', label: 'Outstanding Units' },
      { key: 'released_uninstalled_units', label: 'Released Uninstalled' },
      { key: 'installed_active_units', label: 'Installed Active' },
      { key: 'pending_return_units', label: 'Pending Return' },
      { key: 'discrepancy_held_units', label: 'Discrepancy Held' },
      { key: 'overdue_allocations_count', label: 'Overdue Allocs' },
      { key: 'overdue_units', label: 'Overdue Units' },
    ],
  },
  faulty_maintenance: {
    title: 'Faulty and Maintenance Equipment Report',
    subtitle: 'Equipment units partitioned or classified under Faulty or Under Maintenance repair holds',
    columns: [
      { key: 'asset_id', label: 'Asset ID', width: 15, minPdfWidth: 58 },
      { key: 'sku_code', label: 'SKU', width: 14, minPdfWidth: 50 },
      { key: 'equipment_name', label: 'Equipment', width: 24 },
      { key: 'category_name', label: 'Category', width: 18 },
      { key: 'tracking_mode', label: 'Mode', width: 12 },
      { key: 'serial_identifiers', label: 'Serials', width: 22 },
      { key: 'status', label: 'Status', width: 18 },
      { key: 'condition', label: 'Condition', width: 13, minPdfWidth: 46 },
      { key: 'current_location', label: 'Warehouse Loc', width: 18 },
      { key: 'parent_asset_id', label: 'Parent Batch', width: 15, minPdfWidth: 54 },
      { key: 'under_maintenance_quantity', label: 'Maint Units', width: 12, format: 'number' },
      { key: 'faulty_quantity', label: 'Faulty Units', width: 12, format: 'number' },
      { key: 'updated_at', label: 'Last Updated', width: 19, minPdfWidth: 72, format: 'datetime' },
      { key: 'notes', label: 'Notes', width: 30 },
    ],
    summaryFields: [
      { key: 'total_affected_records', label: 'Affected Records' },
      { key: 'total_maintenance_units', label: 'Maintenance Units' },
      { key: 'total_faulty_units', label: 'Faulty Units' },
      { key: 'total_affected_units', label: 'Total Affected Units' },
      { key: 'serialized_affected_count', label: 'Serialized Assets' },
      { key: 'quantity_batch_affected_count', label: 'Quantity Batches' },
    ],
  },
  employee_activity_audit: {
    title: 'Employee Activity and Audit Report',
    subtitle: 'Immutable governance, workflow, security, and inventory audit trail',
    columns: [
      { key: 'created_at', label: 'Timestamp', width: 20, minPdfWidth: 76, format: 'datetime' },
      { key: 'event_type', label: 'Category', width: 22 },
      { key: 'action', label: 'Action', width: 28 },
      { key: 'actor_name', label: 'Actor Name', width: 20 },
      { key: 'actor_email', label: 'Actor Email', width: 24 },
      { key: 'actor_role', label: 'Role', width: 16 },
      { key: 'department_name', label: 'Department', width: 20 },
      { key: 'record_ref', label: 'Record Ref', width: 16, minPdfWidth: 62 },
      { key: 'target_email', label: 'Target Email', width: 22 },
      { key: 'summary', label: 'Event Summary', width: 38 },
    ],
    summaryFields: [
      { key: 'total_events', label: 'Audit Events' },
      { key: 'unique_actors', label: 'Unique Actors' },
      { key: 'security_blocks_count', label: 'Security Blocks / Voids' },
      { key: 'workflow_events_count', label: 'Workflow Events' },
      { key: 'inventory_events_count', label: 'Inventory Events' },
    ],
  },
};

export function neutralizeSpreadsheetFormula(value: string): string {
  return /^\s*[=+\-@\t\r]/.test(value) ? `'${value}` : value;
}

function sanitizeCsvCell(raw: unknown, timezone = 'Africa/Maseru'): string {
  const str = formatDisplayValue(raw, 'text', timezone);
  const safe = neutralizeSpreadsheetFormula(str);
  return `"${safe.replace(/"/g, '""')}"`;
}

export function formatDisplayValue(
  raw: unknown,
  format: ReportColumnDef['format'] = 'text',
  timezone = 'Africa/Maseru'
): string {
  if (raw === null || raw === undefined || raw === '') return '—';
  if (format === 'boolean') {
    return raw === true ? 'Yes' : 'No';
  }
  if (format === 'number') {
    const num = Number(raw);
    return Number.isFinite(num) ? String(num) : String(raw);
  }
  if (format === 'date') {
    const str = String(raw);
    return str.length >= 10 ? str.slice(0, 10) : str;
  }
  if (format === 'datetime') {
    const d = new Date(String(raw));
    if (Number.isNaN(d.getTime())) return String(raw);
    try {
      const formatter = new Intl.DateTimeFormat('sv-SE', {
        timeZone: timezone || 'Africa/Maseru',
        year: 'numeric',
        month: '2-digit',
        day: '2-digit',
        hour: '2-digit',
        minute: '2-digit',
        hour12: false,
      });
      const tzShort = timezone === 'Africa/Maseru' ? 'SAST' : timezone;
      return `${formatter.format(d)} (${tzShort})`;
    } catch {
      return d.toISOString().replace('T', ' ').slice(0, 16) + ' UTC';
    }
  }
  return String(raw);
}

function buildReportingPeriodLabel(filters: ReportFilterState = {}): string {
  if (filters.date_from && filters.date_to) {
    return `${filters.date_from} to ${filters.date_to}`;
  }
  if (filters.date_from) {
    return `From ${filters.date_from}`;
  }
  if (filters.date_to) {
    return `Up to ${filters.date_to}`;
  }
  return 'All Recorded Dates';
}

function parseRasterLogoDataUrl(logoUrl: string): { base64: string; format: 'PNG' | 'JPEG' } | null {
  const trimmed = (logoUrl || '').trim();
  const match = /^data:image\/(png|jpe?g|webp);base64,([A-Za-z0-9+/=]+)$/i.exec(trimmed);
  if (!match) return null;
  const fmt = match[1].toLowerCase().startsWith('png') ? 'PNG' : 'JPEG';
  return { base64: match[2], format: fmt };
}

export function generateReportCsv(
  report: Phase4ReportResponse,
  filters: ReportFilterState = {},
  branding: SystemBranding = DEFAULT_SYSTEM_BRANDING
): Buffer {
  const def = REPORT_DEFINITIONS[report.report_key];
  const tz = branding.system_timezone || 'Africa/Maseru';
  const headerLines = [
    [sanitizeCsvCell(`${branding.company_name} - ${def.title}`, tz)],
    [
      sanitizeCsvCell('Generated At', tz),
      sanitizeCsvCell(formatDisplayValue(report.generated_at, 'datetime', tz), tz),
      sanitizeCsvCell('Timezone', tz),
      sanitizeCsvCell(tz, tz),
      sanitizeCsvCell('Reporting Period', tz),
      sanitizeCsvCell(buildReportingPeriodLabel(filters), tz),
      sanitizeCsvCell('Generated By', tz),
      sanitizeCsvCell(
        `${report.generated_by.full_name} (${report.generated_by.employee_code} - ${report.generated_by.role})`,
        tz
      ),
    ],
    [],
    def.columns.map((c) => sanitizeCsvCell(c.label, tz)),
  ];

  const dataLines = report.rows.map((row) =>
    def.columns.map((col) => {
      const formatted = formatDisplayValue(row[col.key], col.format, tz);
      return sanitizeCsvCell(formatted, tz);
    })
  );

  const csvString =
    '\uFEFF' + [...headerLines, ...dataLines].map((line) => line.join(',')).join('\r\n');
  return Buffer.from(csvString, 'utf8');
}

export async function generateReportExcel(
  report: Phase4ReportResponse,
  filters: ReportFilterState = {},
  branding: SystemBranding = DEFAULT_SYSTEM_BRANDING
): Promise<Buffer> {
  const def = REPORT_DEFINITIONS[report.report_key];
  const tz = branding.system_timezone || 'Africa/Maseru';
  const workbook = new ExcelJS.Workbook();
  workbook.creator = branding.company_name;
  workbook.created = new Date(report.generated_at);

  const sheet = workbook.addWorksheet(def.title.slice(0, 31), {
    views: [{ state: 'frozen', ySplit: 6 }],
  });

  const colCount = Math.max(def.columns.length, def.summaryFields.length, 4);
  sheet.mergeCells(1, 1, 1, colCount);
  const titleCell = sheet.getCell(1, 1);
  titleCell.value = neutralizeSpreadsheetFormula(
    `${branding.company_name.toUpperCase()} · ${def.title.toUpperCase()}`
  );
  titleCell.font = { bold: true, size: 13, color: { argb: 'FFFFFFFF' } };
  titleCell.fill = { type: 'pattern', pattern: 'solid', fgColor: { argb: 'FF080E1F' } };
  titleCell.alignment = { vertical: 'middle', horizontal: 'left', indent: 1 };
  sheet.getRow(1).height = 28;

  sheet.mergeCells(2, 1, 2, colCount);
  const metaCell = sheet.getCell(2, 1);
  metaCell.value = neutralizeSpreadsheetFormula(
    `Generated: ${formatDisplayValue(report.generated_at, 'datetime', tz)}   |   Period: ${buildReportingPeriodLabel(filters)}   |   Generated By: ${report.generated_by.full_name} (${report.generated_by.employee_code} · ${report.generated_by.role})`
  );
  metaCell.font = { size: 9.5, color: { argb: 'FF334155' } };
  metaCell.fill = { type: 'pattern', pattern: 'solid', fgColor: { argb: 'FFF1F5F9' } };
  metaCell.alignment = { vertical: 'middle', horizontal: 'left', indent: 1 };
  sheet.getRow(2).height = 20;

  // Summary KPI Strip on rows 3 & 4 (all summary fields preserved)
  def.summaryFields.forEach((sf, idx) => {
    const colIdx = idx + 1;
    const lbl = sheet.getCell(3, colIdx);
    lbl.value = neutralizeSpreadsheetFormula(sf.label);
    lbl.font = { bold: true, size: 8.5, color: { argb: 'FF64748B' } };
    lbl.fill = { type: 'pattern', pattern: 'solid', fgColor: { argb: 'FFF8FAFC' } };

    const val = sheet.getCell(4, colIdx);
    const rawVal = report.summary[sf.key];
    val.value =
      typeof rawVal === 'number'
        ? rawVal
        : neutralizeSpreadsheetFormula(formatDisplayValue(rawVal, 'text', tz));
    val.font = { bold: true, size: 11, color: { argb: 'FF0F172A' } };
    val.fill = { type: 'pattern', pattern: 'solid', fgColor: { argb: 'FFF8FAFC' } };
  });
  sheet.getRow(3).height = 17;
  sheet.getRow(4).height = 20;
  sheet.getRow(5).height = 8;

  // Table Headers on row 6
  const headerRow = sheet.getRow(6);
  headerRow.height = 24;
  def.columns.forEach((col, i) => {
    const cell = headerRow.getCell(i + 1);
    cell.value = neutralizeSpreadsheetFormula(col.label);
    cell.font = { bold: true, size: 9.5, color: { argb: 'FFFFFFFF' } };
    cell.fill = { type: 'pattern', pattern: 'solid', fgColor: { argb: 'FF1E293B' } };
    cell.alignment = {
      vertical: 'middle',
      horizontal: col.format === 'number' ? 'right' : 'left',
    };
    sheet.getColumn(i + 1).width = col.width;
  });

  // Data rows
  report.rows.forEach((row, rIdx) => {
    const excelRow = sheet.getRow(7 + rIdx);
    excelRow.height = 20;
    const isAlt = rIdx % 2 === 1;
    def.columns.forEach((col, cIdx) => {
      const cell = excelRow.getCell(cIdx + 1);
      const raw = row[col.key];
      if (col.format === 'number' && raw !== null && raw !== undefined && raw !== '') {
        const num = Number(raw);
        cell.value = Number.isFinite(num) ? num : neutralizeSpreadsheetFormula(String(raw));
        cell.alignment = { vertical: 'middle', horizontal: 'right' };
      } else {
        const display = formatDisplayValue(raw, col.format, tz);
        cell.value = neutralizeSpreadsheetFormula(display);
        cell.alignment = { vertical: 'middle', horizontal: 'left' };
      }
      cell.font = { size: 9.5, color: { argb: 'FF0F172A' } };
      if (isAlt) {
        cell.fill = { type: 'pattern', pattern: 'solid', fgColor: { argb: 'FFF8FAFC' } };
      }
      cell.border = {
        bottom: { style: 'thin', color: { argb: 'FFE2E8F0' } },
      };
    });
  });

  const footerRowIdx = 8 + report.rows.length;
  sheet.mergeCells(footerRowIdx, 1, footerRowIdx, colCount);
  const footerCell = sheet.getCell(footerRowIdx, 1);
  footerCell.value = neutralizeSpreadsheetFormula(branding.document_footer_text);
  footerCell.font = { size: 8.5, italic: true, color: { argb: 'FF64748B' } };

  const buffer = await workbook.xlsx.writeBuffer();
  return Buffer.from(buffer);
}

export function generateReportPdf(
  report: Phase4ReportResponse,
  filters: ReportFilterState = {},
  branding: SystemBranding = DEFAULT_SYSTEM_BRANDING
): Buffer {
  const def = REPORT_DEFINITIONS[report.report_key];
  const tz = branding.system_timezone || 'Africa/Maseru';
  const useA3 = def.columns.length >= 15;
  const doc = new jsPDF({
    orientation: 'landscape',
    unit: 'pt',
    format: useA3 ? 'a3' : 'a4',
  });
  const pageWidth = doc.internal.pageSize.getWidth();
  const pageHeight = doc.internal.pageSize.getHeight();
  const marginX = 30;
  const contentWidth = pageWidth - marginX * 2;
  const bottomLimit = pageHeight - 46;

  // Enforce non-clipping minimum widths for critical reference/condition/date columns, then distribute remaining space
  const minWidths = def.columns.map((c) => c.minPdfWidth ?? Math.max(c.width * 3.1, 32));
  const sumMin = minWidths.reduce((s, w) => s + w, 0);
  const extraAvailable = Math.max(contentWidth - sumMin, 0);
  const sumWeights = def.columns.reduce((s, c) => s + c.width, 0) || 1;
  const colWidths = def.columns.map((c, idx) =>
    sumMin <= contentWidth
      ? minWidths[idx] + (c.width / sumWeights) * extraAvailable
      : (minWidths[idx] / sumMin) * contentWidth
  );

  const logoRaster = branding.include_logo_in_documents
    ? parseRasterLogoDataUrl(branding.company_logo_url)
    : null;

  const drawTopHeader = (isFirstPage: boolean): number => {
    const bannerH = isFirstPage ? 66 : 36;
    doc.setFillColor(8, 14, 31);
    doc.rect(marginX, 22, contentWidth, bannerH, 'F');
    doc.setFillColor(37, 99, 235);
    doc.rect(marginX, 22, 5, bannerH, 'F');

    let textOffsetX = marginX + 14;
    if (isFirstPage && logoRaster && logoRaster.format !== ('WEBP' as string)) {
      try {
        doc.addImage(
          `data:image/${logoRaster.format === 'PNG' ? 'png' : 'jpeg'};base64,${logoRaster.base64}`,
          logoRaster.format,
          marginX + 12,
          29,
          44,
          44
        );
        textOffsetX = marginX + 66;
      } catch {
        // Fallback to clean text header if embedded image cannot be decoded
      }
    }

    doc.setTextColor(255, 255, 255);
    doc.setFont('helvetica', 'bold');
    doc.setFontSize(isFirstPage ? 12.5 : 10);
    doc.text(
      `${branding.company_short_name.toUpperCase()} · ${def.title.toUpperCase()}`,
      textOffsetX,
      isFirstPage ? 41 : 44
    );

    if (!isFirstPage) {
      doc.setFont('helvetica', 'normal');
      doc.setFontSize(8);
      doc.setTextColor(203, 213, 225);
      doc.text(
        `Period: ${buildReportingPeriodLabel(filters)} · TZ: ${tz}`,
        pageWidth - marginX - 12,
        44,
        { align: 'right' }
      );
      return 70;
    }

    doc.setFont('helvetica', 'normal');
    doc.setFontSize(8);
    doc.setTextColor(203, 213, 225);
    doc.text(
      `${branding.document_header_subtitle}   |   ${branding.company_email}${
        branding.company_phone ? ` · ${branding.company_phone}` : ''
      }`,
      textOffsetX,
      54
    );
    doc.text(
      `Generated: ${formatDisplayValue(report.generated_at, 'datetime', tz)}   |   Period: ${buildReportingPeriodLabel(filters)}   |   By: ${report.generated_by.full_name} (${report.generated_by.employee_code} · ${report.generated_by.role})   |   Rows: ${report.rows.length}`,
      textOffsetX,
      68
    );

    // Summary KPI strip across wrapped rows (max 5 cards per row so every metric such as Faulty renders cleanly)
    let y = 98;
    const totalSummary = def.summaryFields.length;
    if (totalSummary > 0) {
      const maxPerRow = 5;
      const cardGap = 6;
      for (let start = 0; start < totalSummary; start += maxPerRow) {
        const chunk = def.summaryFields.slice(start, start + maxPerRow);
        const cardW = (contentWidth - cardGap * (chunk.length - 1)) / chunk.length;
        chunk.forEach((sf, idx) => {
          const x = marginX + idx * (cardW + cardGap);
          doc.setFillColor(248, 250, 252);
          doc.setDrawColor(226, 232, 240);
          doc.rect(x, y, cardW, 34, 'FD');

          doc.setFont('helvetica', 'normal');
          doc.setFontSize(7);
          doc.setTextColor(100, 116, 139);
          doc.text(sf.label, x + 7, y + 12);

          doc.setFont('helvetica', 'bold');
          doc.setFontSize(10.5);
          doc.setTextColor(15, 23, 42);
          const valText = formatDisplayValue(report.summary[sf.key], 'text', tz);
          doc.text(valText, x + 7, y + 26);
        });
        y += 40;
      }
      y += 6;
    }
    return y;
  };

  const drawTableHeader = (y: number): number => {
    doc.setFont('helvetica', 'bold');
    doc.setFontSize(6.8);
    const wrappedHeaders = def.columns.map((col, i) => {
      const lines = doc.splitTextToSize(col.label, Math.max(colWidths[i] - 6, 16)) as string[];
      return lines.slice(0, 2);
    });
    const maxHeaderLines = Math.max(...wrappedHeaders.map((l) => l.length), 1);
    const headerH = maxHeaderLines > 1 ? 28 : 22;

    doc.setFillColor(30, 41, 59);
    doc.rect(marginX, y, contentWidth, headerH, 'F');
    doc.setTextColor(255, 255, 255);

    let x = marginX;
    def.columns.forEach((col, i) => {
      const w = colWidths[i];
      const lines = wrappedHeaders[i];
      lines.forEach((line, lIdx) => {
        doc.text(
          line,
          col.format === 'number' ? x + w - 4 : x + 4,
          y + (maxHeaderLines > 1 ? 11 + lIdx * 9 : 14),
          { align: col.format === 'number' ? 'right' : 'left' }
        );
      });
      x += w;
    });
    return y + headerH;
  };

  let y = drawTopHeader(true);
  y = drawTableHeader(y);

  if (report.rows.length === 0) {
    doc.setFont('helvetica', 'normal');
    doc.setFontSize(9.5);
    doc.setTextColor(100, 116, 139);
    doc.text('No records match the selected reporting filters.', marginX + 10, y + 24);
  } else {
    doc.setFont('helvetica', 'normal');
    doc.setFontSize(6.8);

    report.rows.forEach((row, rIdx) => {
      const wrappedCells = def.columns.map((col, i) => {
        const text = formatDisplayValue(row[col.key], col.format, tz);
        const lines = doc.splitTextToSize(text, Math.max(colWidths[i] - 6, 16)) as string[];
        return lines.slice(0, 3);
      });
      const maxLines = Math.max(...wrappedCells.map((lines) => lines.length), 1);
      const rowHeight = maxLines * 9 + 8;

      if (y + rowHeight > bottomLimit) {
        doc.addPage();
        y = drawTopHeader(false);
        y = drawTableHeader(y);
      }

      if (rIdx % 2 === 1) {
        doc.setFillColor(248, 250, 252);
        doc.rect(marginX, y, contentWidth, rowHeight, 'F');
      }
      doc.setDrawColor(226, 232, 240);
      doc.line(marginX, y + rowHeight, marginX + contentWidth, y + rowHeight);

      doc.setFont('helvetica', 'normal');
      doc.setFontSize(6.8);
      doc.setTextColor(15, 23, 42);

      let x = marginX;
      def.columns.forEach((col, i) => {
        const w = colWidths[i];
        const lines = wrappedCells[i];
        lines.forEach((line, lIdx) => {
          doc.text(
            line,
            col.format === 'number' ? x + w - 4 : x + 4,
            y + 11 + lIdx * 9,
            { align: col.format === 'number' ? 'right' : 'left' }
          );
        });
        x += w;
      });

      y += rowHeight;
    });
  }

  // Stamp corporate footer & Page X of Y across every page
  const totalPages = doc.getNumberOfPages();
  for (let p = 1; p <= totalPages; p += 1) {
    doc.setPage(p);
    doc.setDrawColor(226, 232, 240);
    doc.line(marginX, pageHeight - 30, pageWidth - marginX, pageHeight - 30);
    doc.setFont('helvetica', 'normal');
    doc.setFontSize(7.5);
    doc.setTextColor(100, 116, 139);
    doc.text(branding.document_footer_text, marginX, pageHeight - 16);
    doc.text(`Page ${p} of ${totalPages}`, pageWidth - marginX, pageHeight - 16, {
      align: 'right',
    });
  }

  return Buffer.from(doc.output('arraybuffer'));
}
