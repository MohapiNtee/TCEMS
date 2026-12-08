import type { FutureModuleSpec, SystemBranding, TcemsRole } from '../types/tcems';

let activeSystemTimezone = 'Africa/Maseru';
let activeSystemBranding: SystemBranding = {
  company_name: 'T-Connect Equipment Management System',
  company_short_name: 'T-Connect (TCEMS)',
  company_email: 'operations@t-connect.co.ls',
  company_phone: '+266 2200 0000',
  company_address: 'Maseru, Lesotho',
  company_website: '',
  company_logo_url: '',
  include_logo_in_documents: false,
  document_header_subtitle: 'Corporate Equipment Governance & Custody Register',
  document_footer_text:
    'T-Connect Equipment Management System · Official Operational Record · Confidential',
  system_timezone: 'Africa/Maseru',
  date_format: 'YYYY-MM-DD',
};

export function setSystemTimezone(timezone: string | null | undefined) {
  if (timezone && timezone.trim()) {
    activeSystemTimezone = timezone.trim();
  }
}

export function getSystemTimezone(): string {
  return activeSystemTimezone;
}

export function setSystemBranding(branding: SystemBranding | null | undefined) {
  if (!branding) return;
  activeSystemBranding = { ...activeSystemBranding, ...branding };
  if (branding.system_timezone) {
    setSystemTimezone(branding.system_timezone);
  }
}

export function getSystemBranding(): SystemBranding {
  return activeSystemBranding;
}

export interface RoleMetadata {
  role: TcemsRole;
  title: string;
  governanceScope: string;
  responsibilities: string[];
  phase1Permissions: string[];
  upcomingFocus: string;
}

export const ROLE_METADATA: Record<TcemsRole, RoleMetadata> = {
  Administrator: {
    role: 'Administrator',
    title: 'System & Identity Administrator',
    governanceScope: 'Full organizational governance, employee onboarding, RBAC policy, system settings, and audit oversight.',
    responsibilities: [
      'Register new employees and assign corporate roles',
      'Create and maintain departments with universal equipment request eligibility',
      'Activate or deactivate employee access immediately across auth and database layers',
      'Configure corporate branding, timezones, notification channels, and system readiness',
    ],
    phase1Permissions: [
      'Register & edit employees',
      'Assign & modify user roles',
      'Activate / deactivate accounts',
      'Manage departments & system settings',
      'Inspect full audit trail',
      'Submit equipment requests',
    ],
    upcomingFocus: 'Scheduled external warehouse catalog federation and enterprise single sign-on bindings.',
  },
  Requester: {
    role: 'Requester',
    title: 'Department Equipment Requester',
    governanceScope: 'Departmental equipment requisitioning, gate pass tracking, and return initiation.',
    responsibilities: [
      'Submit equipment and hardware requests on behalf of any T-Connect department',
      'Track Stock Controller, Finance, MD, and Security release milestones',
      'Initiate equipment returns promptly before expected return deadlines',
    ],
    phase1Permissions: [
      'View requestable equipment catalog',
      'Create, edit, submit & cancel requests',
      'Initiate equipment returns',
      'Track overdue allocations',
    ],
    upcomingFocus: 'Automated recurring project requisition templates and site delivery scheduling.',
  },
  Technician: {
    role: 'Technician',
    title: 'Hardware & Field Technician',
    governanceScope: 'Equipment commissioning, activation confirmation, field installation close-out, and repair oversight.',
    responsibilities: [
      'Record field installations and confirm live service activation milestones',
      'Inspect and verify equipment readiness prior to customer deployment',
      'Initiate equipment returns or repair workflows for faulty units',
    ],
    phase1Permissions: [
      'Record site installations & activations',
      'Inspect faulty & maintenance assets',
      'Inspect Digital Equipment Passports',
      'Submit equipment requests',
    ],
    upcomingFocus: 'Preventive maintenance calibration tickets and vendor warranty RMA workflows.',
  },
  'Stock Controller': {
    role: 'Stock Controller',
    title: 'Warehouse & Inventory Controller',
    governanceScope: 'Central warehouse custody, serialized asset allocation, stock intake, and return inspection.',
    responsibilities: [
      'Receive, classify, and reconcile serialized and quantity-batch warehouse stock',
      'Verify and reserve stock for submitted equipment requests',
      'Inspect returned equipment conditions and resolve quantity discrepancies',
    ],
    phase1Permissions: [
      'Manage inventory & receive stock',
      'Verify requests & reserve stock',
      'Confirm returns & resolve discrepancies',
      'Bulk CSV/Excel inventory import',
    ],
    upcomingFocus: 'External ERP stock synchronization and barcode label batch printing.',
  },
  'Finance Manager': {
    role: 'Finance Manager',
    title: 'Capital & Budget Manager',
    governanceScope: 'Cost-center validation, commercial status oversight, and Stage-1 financial approval governance.',
    responsibilities: [
      'Review and approve equipment release requests following stock verification',
      'Monitor departmental usage, outstanding custody, and return discrepancy alerts',
      'Oversee commercial request posture (Trial, Rental, Contract) across departments',
    ],
    phase1Permissions: [
      'Approve or reject verified requests',
      'Read-only inventory & custody oversight',
      'Access Management Intelligence & Reports',
      'Receive completed return & discrepancy alerts',
    ],
    upcomingFocus: 'Departmental CapEx budget envelopes and vendor purchase order reconciliation.',
  },
  'Managing Director': {
    role: 'Managing Director',
    title: 'Executive Oversight & Sign-Off',
    governanceScope: 'Final executive authorization for equipment releases and company-wide operational intelligence.',
    responsibilities: [
      'Authorize Stage-2 release approvals triggering Digital Gate Pass issuance',
      'Monitor enterprise stock posture, turnaround times, and return compliance',
      'Oversee cross-departmental equipment custody and operational KPIs',
    ],
    phase1Permissions: [
      'Final executive release approval',
      'Access executive dashboard & analytics',
      'Export PDF, Excel & CSV reports',
      'Receive completed return & discrepancy alerts',
    ],
    upcomingFocus: 'Executive procurement sign-off thresholds and annual asset depreciation insights.',
  },
  'Security Officer': {
    role: 'Security Officer',
    title: 'Corporate Security & Compliance Officer',
    governanceScope: 'Gate exit and entry verification, Digital Gate Pass validation, and immutable audit inspection.',
    responsibilities: [
      'Verify Digital Gate Passes via QR token and release equipment at the physical gate',
      'Verify returned equipment quantities and serials entering warehouse custody',
      'Inspect immutable audit logs for security compliance and access control events',
    ],
    phase1Permissions: [
      'Verify gate pass exits & void passes',
      'Verify incoming return gate entries',
      'Inspect immutable security audit logs',
      'Monitor deactivated sign-in blocks',
    ],
    upcomingFocus: 'Automated gate-barrier integration and driver biometric ID scanning.',
  },
};

export const FUTURE_MODULES: FutureModuleSpec[] = [
  {
    id: 'future-maintenance',
    title: 'Preventive Maintenance',
    phase: 'Planned Extension',
    summary: 'Preventive service intervals, diagnostic ticket queues, calibration logs, and vendor RMA repair turnaround telemetry.',
    intendedRoles: ['Technician', 'Stock Controller', 'Administrator'],
    capabilities: [
      'Technician repair ticket queue and diagnostic inspection checklists',
      'Scheduled preventive maintenance and calibration intervals',
      'Warranty claim tracking and external vendor RMA dispatch',
    ],
  },
  {
    id: 'future-procurement',
    title: 'Procurement & Budgets',
    phase: 'Planned Extension',
    summary: 'Cost-center budget envelopes, purchase order generation, and CapEx/OpEx variance tracking linked to department codes.',
    intendedRoles: ['Finance Manager', 'Managing Director', 'Administrator'],
    capabilities: [
      'Annual budget allocation per department cost center',
      'Vendor quotation comparison and purchase order issuance',
      'Asset depreciation and total cost of ownership reporting',
    ],
  },
];

export function formatDateTime(
  iso: string | null | undefined,
  timezone?: string
): string {
  if (!iso) return 'Never';
  const date = new Date(iso);
  if (Number.isNaN(date.getTime())) return 'Invalid date';
  const tz = timezone || activeSystemTimezone || 'Africa/Maseru';
  try {
    return new Intl.DateTimeFormat('en-US', {
      timeZone: tz,
      year: 'numeric',
      month: 'short',
      day: '2-digit',
      hour: '2-digit',
      minute: '2-digit',
    }).format(date);
  } catch {
    return new Intl.DateTimeFormat('en-US', {
      year: 'numeric',
      month: 'short',
      day: '2-digit',
      hour: '2-digit',
      minute: '2-digit',
    }).format(date);
  }
}

