export const TCEMS_ROLES = [
  'Administrator',
  'Requester',
  'Technician',
  'Stock Controller',
  'Finance Manager',
  'Managing Director',
  'Security Officer',
] as const;

export type TcemsRole = (typeof TCEMS_ROLES)[number];

export type AccountStatus = 'active' | 'deactivated';

export const EQUIPMENT_TRACKING_MODES = ['serialized', 'quantity'] as const;
export type EquipmentTrackingMode = (typeof EQUIPMENT_TRACKING_MODES)[number];

export const EQUIPMENT_CONDITIONS = ['New', 'Good', 'Fair', 'Refurbished', 'Damaged'] as const;
export type EquipmentCondition = (typeof EQUIPMENT_CONDITIONS)[number];

export const EQUIPMENT_STATUSES = [
  'Available',
  'Reserved',
  'Released',
  'Installed',
  'Pending Return',
  'Under Maintenance',
  'Faulty',
] as const;
export type EquipmentStatus = (typeof EQUIPMENT_STATUSES)[number];

export const MANUAL_OPERATIONAL_STATUSES = [
  'Available',
  'Under Maintenance',
  'Faulty',
] as const;
export type ManualOperationalStatus = (typeof MANUAL_OPERATIONAL_STATUSES)[number];

export const WORKFLOW_LOCKED_STATUSES = [
  'Reserved',
  'Released',
  'Installed',
  'Pending Return',
] as const;

export type StockMovementType =
  | 'STOCK_RECEIVED'
  | 'STOCK_INCREASED'
  | 'STATUS_CHANGED'
  | 'LOCATION_CHANGED'
  | 'CONDITION_UPDATED'
  | 'DETAILS_UPDATED'
  | 'QUANTITY_STATUS_ADJUSTED'
  | 'PARTIAL_ALLOCATION'
  | 'BULK_IMPORTED'
  | 'REQUEST_RESERVED'
  | 'REQUEST_RESERVATION_RELEASED'
  | 'REQUEST_RELEASED'
  | 'EQUIPMENT_INSTALLED'
  | 'RETURN_INITIATED'
  | 'RETURN_CANCELLED'
  | 'RETURN_SHORTFALL_REVERTED'
  | 'RETURN_DISCREPANCY_HELD'
  | 'RETURN_DISCREPANCY_RESOLVED'
  | 'RETURN_TO_AVAILABLE'
  | 'RETURN_TO_FAULTY'
  | 'RETURN_TO_MAINTENANCE'
  | 'BATCH_PARTITIONED_OUT'
  | 'BATCH_PARTITIONED_IN'
  | 'STOCK_WRITTEN_OFF';

export const REQUEST_COMMERCIAL_STATUSES = ['Trial', 'Rental', 'Contract', 'N/A'] as const;
export type RequestCommercialStatus = (typeof REQUEST_COMMERCIAL_STATUSES)[number];

export const REQUEST_PURPOSES = [
  'New installation',
  'Trial/Demo',
  'Replacement/Swap',
  'Repair/RMA',
  'Relocation',
  'Other',
] as const;
export type RequestPurpose = (typeof REQUEST_PURPOSES)[number];

export const RETURN_DATE_MANDATORY_PURPOSES: readonly RequestPurpose[] = [
  'Trial/Demo',
  'Repair/RMA',
  'Other',
];

export const EQUIPMENT_REQUEST_STATUSES = [
  'Draft',
  'Pending Stock Verification',
  'Pending Finance Approval',
  'Pending MD Approval',
  'Awaiting Security Verification',
  'Released',
  'Rejected',
  'Cancelled',
] as const;
export type EquipmentRequestStatus = (typeof EQUIPMENT_REQUEST_STATUSES)[number];

export type GatePassStatus = 'Active' | 'Used' | 'Voided';

export const EQUIPMENT_RETURN_STATUSES = [
  'Awaiting Security Entry',
  'Awaiting Stock Confirmation',
  'Completed',
  'Completed with Discrepancy',
  'Cancelled',
] as const;
export type EquipmentReturnStatus = (typeof EQUIPMENT_RETURN_STATUSES)[number];

export const INSTALLATION_OUTCOMES = [
  'Completed & Activated',
  'Installed - Pending Activation',
  'Partially Commissioned',
] as const;
export type InstallationOutcome = (typeof INSTALLATION_OUTCOMES)[number];

export type NotificationType =
  | 'REQUEST_SUBMITTED'
  | 'STOCK_VERIFIED'
  | 'FINANCE_APPROVED'
  | 'MD_APPROVED_GATE_PASS'
  | 'REQUEST_REJECTED'
  | 'REQUEST_CANCELLED'
  | 'EQUIPMENT_RELEASED'
  | 'ALTERNATE_APPROVER_REQUIRED'
  | 'RETURN_INITIATED'
  | 'RETURN_CANCELLED'
  | 'RETURN_SECURITY_VERIFIED'
  | 'RETURN_COMPLETED'
  | 'RETURN_DISCREPANCY'
  | 'RETURN_DISCREPANCY_RESOLVED'
  | 'EQUIPMENT_INSTALLED'
  | 'EQUIPMENT_ACTIVATED'
  | 'RETURN_OVERDUE';

export type AuditActionType =
  | 'EMPLOYEE_REGISTERED'
  | 'ROLE_CHANGED'
  | 'DEPARTMENT_CHANGED'
  | 'ACCOUNT_ACTIVATED'
  | 'ACCOUNT_DEACTIVATED'
  | 'PROFILE_UPDATED'
  | 'DEPARTMENT_CREATED'
  | 'DEPARTMENT_UPDATED'
  | 'DEPARTMENT_DEACTIVATED'
  | 'DEPARTMENT_REACTIVATED'
  | 'PASSWORD_RESET_REQUESTED'
  | 'PASSWORD_UPDATED'
  | 'LOGIN_BLOCKED_DEACTIVATED'
  | 'INVENTORY_CATEGORY_CREATED'
  | 'INVENTORY_CATEGORY_UPDATED'
  | 'EQUIPMENT_TYPE_CREATED'
  | 'EQUIPMENT_TYPE_UPDATED'
  | 'INVENTORY_STOCK_RECEIVED'
  | 'INVENTORY_STOCK_INCREASED'
  | 'INVENTORY_ITEM_UPDATED'
  | 'INVENTORY_BULK_IMPORTED'
  | 'EQUIPMENT_REQUEST_CREATED'
  | 'EQUIPMENT_REQUEST_UPDATED'
  | 'EQUIPMENT_REQUEST_SUBMITTED'
  | 'EQUIPMENT_REQUEST_STOCK_VERIFIED'
  | 'EQUIPMENT_REQUEST_FINANCE_APPROVED'
  | 'EQUIPMENT_REQUEST_MD_APPROVED'
  | 'EQUIPMENT_REQUEST_REJECTED'
  | 'EQUIPMENT_REQUEST_CANCELLED'
  | 'EQUIPMENT_REQUEST_REOPENED'
  | 'GATE_PASS_GENERATED'
  | 'GATE_PASS_VOIDED'
  | 'GATE_PASS_EXIT_VERIFIED'
  | 'EQUIPMENT_RETURN_INITIATED'
  | 'EQUIPMENT_RETURN_CANCELLED'
  | 'RETURN_SECURITY_VERIFIED'
  | 'RETURN_STOCK_CONFIRMED'
  | 'RETURN_DISCREPANCY_RECORDED'
  | 'RETURN_DISCREPANCY_RESOLVED'
  | 'EQUIPMENT_INSTALLED'
  | 'EQUIPMENT_ACTIVATED'
  | 'OVERDUE_RETURN_ALERTED'
  | 'SYSTEM_SETTINGS_UPDATED'
  | 'NOTIFICATION_TEST_SENT'
  | 'NOTIFICATION_DELIVERY_RETRIED'
  | 'AUTHORIZED_TEST_DATA_CLEANUP';

export interface Department {
  id: string;
  code: string;
  name: string;
  description: string;
  cost_center: string;
  can_request_equipment: boolean;
  is_active: boolean;
  created_at: string;
  updated_at: string;
  employee_count?: number;
  assigned_employee_count?: number;
}

export interface Employee {
  id: string;
  employee_code: string;
  email: string;
  full_name: string;
  job_title: string;
  role: TcemsRole;
  department_id: string;
  status: AccountStatus;
  phone: string | null;
  created_by: string | null;
  deactivated_at: string | null;
  deactivated_by: string | null;
  last_sign_in_at: string | null;
  created_at: string;
  updated_at: string;
  department?: Department | null;
}

export interface AuditLog {
  id: string;
  actor_id: string | null;
  actor_email: string;
  actor_role: string;
  target_employee_id: string | null;
  target_email: string | null;
  target_department_id: string | null;
  action: AuditActionType;
  summary: string;
  previous_values: Record<string, unknown> | null;
  new_values: Record<string, unknown> | null;
  ip_address: string | null;
  created_at: string;
}

export interface EquipmentCategory {
  id: string;
  code: string;
  name: string;
  description: string;
  is_active: boolean;
  created_by: string | null;
  created_at: string;
  updated_at: string;
}

export interface EquipmentType {
  id: string;
  category_id: string;
  sku_code: string;
  name: string;
  manufacturer: string;
  model: string;
  tracking_mode: EquipmentTrackingMode;
  requires_kit_serial: boolean;
  requires_ut_id: boolean;
  requires_router_serial: boolean;
  description: string;
  is_active: boolean;
  created_by: string | null;
  created_at: string;
  updated_at: string;
  category?: EquipmentCategory | null;
}

export interface EquipmentItem {
  id: string;
  asset_id: string;
  equipment_type_id: string;
  category_id: string;
  equipment_name: string;
  manufacturer: string;
  model: string;
  tracking_mode: EquipmentTrackingMode;
  kit_serial_number: string | null;
  ut_id: string | null;
  router_serial_number: string | null;
  condition: EquipmentCondition;
  current_location: string;
  date_received: string;
  quantity: number;
  available_quantity: number;
  reserved_quantity: number;
  released_quantity: number;
  installed_quantity: number;
  pending_return_quantity: number;
  under_maintenance_quantity: number;
  faulty_quantity: number;
  status: EquipmentStatus;
  notes: string;
  deployment_location?: string | null;
  current_custodian_type?: string | null;
  current_custodian_name?: string | null;
  current_custodian_employee_id?: string | null;
  active_request_id?: string | null;
  active_gate_pass_id?: string | null;
  parent_batch_item_id?: string | null;
  parent_asset_id?: string | null;
  created_by: string | null;
  updated_by: string | null;
  created_at: string;
  updated_at: string;
  category?: EquipmentCategory | null;
  equipment_type?: EquipmentType | null;
}

export interface StockMovement {
  id: string;
  equipment_item_id: string;
  asset_id: string;
  movement_type: StockMovementType;
  quantity_delta: number;
  quantity_after: number;
  previous_status: EquipmentStatus | null;
  new_status: EquipmentStatus;
  previous_location: string | null;
  new_location: string;
  previous_condition: EquipmentCondition | null;
  new_condition: EquipmentCondition;
  performed_by: string | null;
  performed_by_email: string;
  performed_by_role: string;
  reason: string;
  created_at: string;
}

export interface RequestableAvailabilityItem {
  equipment_type_id: string;
  sku_code: string;
  equipment_name: string;
  manufacturer: string;
  model: string;
  tracking_mode: EquipmentTrackingMode;
  description: string;
  category_id: string;
  category_code: string;
  category_name: string;
  available_quantity: number;
  available_records: number;
  available_locations: string[];
}

export interface InventoryOverview {
  mode: 'oversight' | 'availability';
  migrationRequired: boolean;
  totalEquipment: number;
  availableEquipment: number;
  reservedEquipment: number;
  releasedEquipment: number;
  installedEquipment: number;
  pendingReturnEquipment: number;
  underMaintenanceEquipment: number;
  faultyEquipment: number;
  totalRecords: number;
  totalCategories: number;
  totalEquipmentTypes: number;
  recentMovements: StockMovement[];
}

export interface ValidatedImportRow {
  rowNumber: number;
  valid: boolean;
  errors: string[];
  normalized: {
    equipment_type_id: string | null;
    sku_code: string;
    equipment_name: string;
    tracking_mode: EquipmentTrackingMode | null;
    condition: EquipmentCondition;
    current_location: string;
    date_received: string;
    quantity: number;
    status: EquipmentStatus;
    kit_serial_number: string | null;
    ut_id: string | null;
    router_serial_number: string | null;
    notes: string;
  };
}

export interface BulkImportValidationResult {
  fileName: string;
  totalRows: number;
  validCount: number;
  invalidCount: number;
  canCommit: boolean;
  rows: ValidatedImportRow[];
}

export interface PublicSystemConfig {
  configured: boolean;
  privilegedConfigured: boolean;
  missingKeys: string[];
  supabaseUrl: string | null;
  supabaseAnonKey: string | null;
  hasAnyAdmin: boolean | null;
}

export interface DashboardSummary {
  totalEmployees: number;
  activeEmployees: number;
  deactivatedEmployees: number;
  totalDepartments: number;
  activeDepartments?: number;
  requestEligibleDepartments: number;
  roleBreakdown: Array<{ role: TcemsRole; count: number }>;
  departmentBreakdown: Array<{
    id: string;
    code: string;
    name: string;
    count: number;
    can_request_equipment: boolean;
    is_active: boolean;
  }>;
  recentAuditLogs: AuditLog[];
}

export interface EquipmentRequestLine {
  id: string;
  request_id: string;
  approval_revision?: number;
  equipment_type_id: string;
  sku_code: string;
  equipment_name: string;
  manufacturer: string;
  model: string;
  tracking_mode: EquipmentTrackingMode;
  requested_quantity: number;
  allocated_quantity: number;
  created_at: string;
}

export interface EquipmentRequestAllocation {
  id: string;
  request_id: string;
  request_line_id: string;
  approval_revision?: number;
  equipment_item_id: string;
  asset_id: string;
  equipment_name: string;
  tracking_mode: EquipmentTrackingMode;
  allocated_quantity: number;
  kit_serial_number: string | null;
  ut_id: string | null;
  router_serial_number: string | null;
  verified_condition: EquipmentCondition;
  warehouse_location: string;
  stock_record_verified: boolean;
  allocation_status: 'Reserved' | 'Released' | 'Released Back' | 'Returned';
  released_outstanding_qty?: number;
  installed_active_qty?: number;
  pending_return_released_qty?: number;
  pending_return_installed_qty?: number;
  discrepancy_pending_qty?: number;
  returned_total_qty?: number;
  allocated_by: string | null;
  allocated_at: string;
  released_at: string | null;
}

export interface RequestApprovalHistoryEntry {
  id: string;
  request_id: string;
  approval_revision?: number;
  action: string;
  from_status: EquipmentRequestStatus | null;
  to_status: EquipmentRequestStatus;
  actor_id: string | null;
  actor_employee_code: string;
  actor_name: string;
  actor_designation: string;
  actor_role: string;
  notes: string;
  created_at: string;
}

export interface ApproverReadiness {
  request_id: string;
  status: EquipmentRequestStatus;
  required_role: TcemsRole | null;
  requester_holds_required_role: boolean;
  alternate_approver_count: number;
  alternate_approver_available: boolean;
  deadlock_warning: string | null;
}

export interface GatePassVerification {
  id: string;
  gate_pass_id: string;
  request_id: string;
  collector_name: string;
  collector_id_number: string;
  vehicle_registration: string;
  verified_total_units: number;
  physical_count_verified: boolean;
  serial_verification_completed: boolean;
  collector_confirmed: boolean;
  security_confirmed: boolean;
  verified_allocations: Array<{
    allocation_id: string;
    verified_quantity: number;
    physical_verified: boolean;
    serial_verified: boolean;
  }>;
  verification_notes: string;
  security_officer_id: string;
  security_officer_code: string;
  security_officer_name: string;
  security_officer_designation: string;
  exited_at: string;
}

export interface DigitalGatePass {
  id: string;
  gate_pass_number: string;
  request_id: string;
  request_ref: string;
  approval_revision: number;
  status: GatePassStatus;
  qr_verification_token: string;
  requester_id: string;
  requester_name: string;
  requester_employee_code: string;
  department_name: string;
  department_code: string;
  client_or_recipient: string;
  delivery_site: string;
  account_or_contract_ref: string;
  commercial_status: RequestCommercialStatus;
  purpose: RequestPurpose;
  expected_return_date: string | null;
  stock_verified_by_name: string;
  stock_verified_by_designation: string;
  stock_verified_at: string;
  finance_approved_by_name: string;
  finance_approved_by_designation: string;
  finance_approved_at: string;
  md_approved_by_name: string;
  md_approved_by_designation: string;
  md_approved_at: string;
  issued_at: string;
  used_at: string | null;
  used_by: string | null;
  voided_at: string | null;
  void_reason: string | null;
  allocations?: EquipmentRequestAllocation[];
  verification?: GatePassVerification | null;
}

export interface EquipmentRequest {
  id: string;
  request_ref: string;
  status: EquipmentRequestStatus;
  requester_id: string;
  requester_employee_code: string;
  requester_name: string;
  requester_email: string;
  requester_phone: string;
  requester_role: string;
  department_id: string;
  department_code: string;
  department_name: string;
  client_or_recipient: string;
  delivery_site: string;
  account_or_contract_ref: string;
  commercial_status: RequestCommercialStatus;
  purpose: RequestPurpose;
  expected_return_date: string | null;
  additional_notes: string;
  approval_revision: number;
  submitted_at: string | null;
  stock_verified_by: string | null;
  stock_verified_by_code: string | null;
  stock_verified_by_name: string | null;
  stock_verified_by_designation: string | null;
  stock_verified_at: string | null;
  stock_verification_notes: string;
  finance_approved_by: string | null;
  finance_approved_by_code: string | null;
  finance_approved_by_name: string | null;
  finance_approved_by_designation: string | null;
  finance_approved_at: string | null;
  finance_approval_notes: string;
  md_approved_by: string | null;
  md_approved_by_code: string | null;
  md_approved_by_name: string | null;
  md_approved_by_designation: string | null;
  md_approved_at: string | null;
  md_approval_notes: string;
  security_verified_by: string | null;
  security_verified_by_code: string | null;
  security_verified_by_name: string | null;
  security_verified_by_designation: string | null;
  released_at: string | null;
  rejected_by: string | null;
  rejected_by_name: string | null;
  rejected_by_designation: string | null;
  rejected_at: string | null;
  rejection_reason: string | null;
  cancelled_by: string | null;
  cancelled_by_name: string | null;
  cancelled_at: string | null;
  cancellation_reason: string | null;
  created_at: string;
  updated_at: string;
  lines?: EquipmentRequestLine[];
  historical_lines?: EquipmentRequestLine[];
  allocations?: EquipmentRequestAllocation[];
  history?: RequestApprovalHistoryEntry[];
  gate_pass?: DigitalGatePass | null;
  approver_readiness?: ApproverReadiness | null;
}

export interface RequestWorkflowSummary {
  migrationRequired: boolean;
  totalVisibleRequests: number;
  draftCount: number;
  pendingStockCount: number;
  pendingFinanceCount: number;
  pendingMdCount: number;
  awaitingSecurityCount: number;
  releasedCount: number;
  rejectedCount: number;
  cancelledCount: number;
  myActionRequiredCount: number;
}

export interface TcemsNotification {
  id: string;
  recipient_id: string;
  type: NotificationType;
  title: string;
  message: string;
  request_id: string | null;
  gate_pass_id: string | null;
  return_id?: string | null;
  installation_id?: string | null;
  is_read: boolean;
  read_at: string | null;
  created_at: string;
}

export interface NotificationIntegrationStatus {
  inApp: {
    enabled: boolean;
    persistent: boolean;
    channel: 'supabase_notifications';
  };
  email: {
    configured: boolean;
    transport: 'smtp' | 'api' | 'unconfigured';
    provider: string;
    requiredEnvVars: string[];
    statusMessage: string;
    configuredKeys: {
      smtpHost: boolean;
      smtpFrom: boolean;
      smtpAuth: boolean;
      emailApiKey: boolean;
    };
  };
  slack: {
    configured: boolean;
    transport: 'webhook' | 'bot' | 'unconfigured';
    provider: string;
    requiredEnvVars: string[];
    statusMessage: string;
    configuredKeys: {
      webhookUrl: boolean;
      botToken: boolean;
      channelId: boolean;
    };
  };
}

// ============================================================================
// Phase 3: Equipment Returns, Installation Close-out, Custody & Overdue
// ============================================================================

export interface EligibleReleasedAllocation {
  allocation_id: string;
  request_id: string;
  request_ref: string;
  gate_pass_id: string;
  gate_pass_number: string;
  requester_id: string;
  requester_name: string;
  requester_employee_code: string;
  requester_email: string;
  requester_phone: string;
  department_id: string;
  department_code: string;
  department_name: string;
  client_or_recipient: string;
  delivery_site: string;
  commercial_status: RequestCommercialStatus;
  purpose: RequestPurpose;
  expected_return_date: string | null;
  released_at: string | null;
  equipment_item_id: string;
  asset_id: string;
  equipment_name: string;
  tracking_mode: EquipmentTrackingMode;
  kit_serial_number: string | null;
  ut_id: string | null;
  router_serial_number: string | null;
  verified_condition: EquipmentCondition;
  warehouse_location: string;
  allocation_status: 'Released' | 'Returned';
  allocated_quantity: number;
  released_outstanding_qty: number;
  installed_active_qty: number;
  pending_return_released_qty: number;
  pending_return_installed_qty: number;
  discrepancy_pending_qty?: number;
  returned_total_qty: number;
  total_returnable_qty: number;
  deployment_location: string | null;
  is_permanent_deployment: boolean;
  is_return_expected: boolean;
  is_overdue: boolean;
}

export interface EquipmentReturnItem {
  id: string;
  return_id: string;
  allocation_id: string;
  equipment_item_id: string;
  asset_id: string;
  equipment_name: string;
  tracking_mode: EquipmentTrackingMode;
  kit_serial_number: string | null;
  ut_id: string | null;
  router_serial_number: string | null;
  source_state: 'Released' | 'Installed';
  initiated_quantity: number;
  reported_condition: EquipmentCondition;
  item_remarks: string;
  security_received_quantity: number | null;
  security_serial_verified: boolean;
  security_item_notes: string;
  stock_confirmed_quantity: number | null;
  classified_available_qty: number;
  classified_maintenance_qty: number;
  classified_faulty_qty: number;
  actual_condition: EquipmentCondition | null;
  storage_location: string | null;
  available_condition?: EquipmentCondition | null;
  available_storage_location?: string | null;
  maintenance_condition?: EquipmentCondition | null;
  maintenance_storage_location?: string | null;
  faulty_condition?: EquipmentCondition | null;
  faulty_storage_location?: string | null;
  discrepancy_notes: string;
  stock_inspection_notes: string;
  created_at: string;
}

export interface ReturnSecurityVerification {
  id: string;
  return_id: string;
  return_ref: string;
  returner_name: string;
  returner_id_number: string;
  vehicle_registration: string;
  verified_total_units: number;
  physical_count_verified: boolean;
  serial_verification_completed: boolean;
  security_confirmed: boolean;
  verified_items: Array<{
    return_item_id: string;
    received_quantity: number;
    physical_verified: boolean;
    serial_verified: boolean;
  }>;
  inspection_remarks: string;
  has_quantity_discrepancy: boolean;
  security_officer_id: string;
  security_officer_code: string;
  security_officer_name: string;
  security_officer_designation: string;
  entered_at: string;
}

export const RETURN_DISCREPANCY_DISPOSITIONS = [
  'Recovered to Available',
  'Recovered to Maintenance',
  'Recovered to Faulty',
] as const;
export type ReturnDiscrepancyDisposition = (typeof RETURN_DISCREPANCY_DISPOSITIONS)[number];

export interface ReturnDiscrepancy {
  id: string;
  discrepancy_ref: string;
  return_id: string;
  return_ref?: string;
  return_item_id?: string;
  allocation_id?: string;
  equipment_item_id?: string;
  request_id?: string;
  request_ref?: string;
  asset_id?: string;
  equipment_name?: string;
  tracking_mode?: EquipmentTrackingMode;
  source_state: 'Released' | 'Installed';
  security_received_quantity: number;
  stock_confirmed_quantity: number;
  discrepancy_quantity: number;
  status: 'Open' | 'Resolved';
  reported_by?: string;
  reported_by_code?: string;
  reported_by_name: string;
  discrepancy_reason: string;
  responsible_party: string;
  resolved_by?: string | null;
  resolved_by_code?: string | null;
  resolved_by_name?: string | null;
  resolved_at?: string | null;
  resolution_disposition?: ReturnDiscrepancyDisposition | null;
  resolution_notes?: string;
  resolved_available_qty?: number;
  resolved_maintenance_qty?: number;
  resolved_faulty_qty?: number;
  resolved_written_off_qty?: number;
  actual_condition?: EquipmentCondition | null;
  storage_location?: string | null;
  created_at: string;
  updated_at?: string;
}

export interface EquipmentReturn {
  id: string;
  return_ref: string;
  status: EquipmentReturnStatus;
  request_id: string;
  request_ref: string;
  gate_pass_id: string;
  gate_pass_number: string;
  original_requester_id: string;
  original_requester_name: string;
  original_requester_code: string;
  department_id: string;
  department_code: string;
  department_name: string;
  client_or_recipient: string;
  deployment_site: string;
  initiated_by: string;
  initiated_by_code: string;
  initiated_by_name: string;
  initiated_by_role: string;
  initiated_at: string;
  return_reason: string;
  returner_name: string;
  returner_contact: string;
  remarks: string;
  has_discrepancy: boolean;
  discrepancy_summary: string;
  security_verified_by: string | null;
  security_verified_by_code: string | null;
  security_verified_by_name: string | null;
  security_verified_by_designation: string | null;
  security_verified_at: string | null;
  stock_confirmed_by: string | null;
  stock_confirmed_by_code: string | null;
  stock_confirmed_by_name: string | null;
  stock_confirmed_by_designation: string | null;
  stock_confirmed_at: string | null;
  completed_at: string | null;
  cancelled_by?: string | null;
  cancelled_by_code?: string | null;
  cancelled_by_name?: string | null;
  cancelled_at?: string | null;
  cancellation_reason?: string | null;
  created_at: string;
  updated_at: string;
  items?: EquipmentReturnItem[];
  security_verification?: ReturnSecurityVerification | null;
  discrepancies?: ReturnDiscrepancy[];
}

export interface EquipmentInstallationItem {
  id: string;
  installation_id: string;
  allocation_id: string;
  equipment_item_id: string;
  asset_id: string;
  equipment_name: string;
  tracking_mode: EquipmentTrackingMode;
  kit_serial_number: string | null;
  ut_id: string | null;
  router_serial_number: string | null;
  installed_quantity: number;
  item_notes: string;
  created_at: string;
}

export interface EquipmentInstallationEvent {
  id: string;
  installation_id?: string;
  event_type: 'INSTALLATION_RECORDED' | 'ACTIVATION_CONFIRMED';
  outcome: InstallationOutcome;
  activation_date: string | null;
  actor_id?: string;
  actor_employee_code: string;
  actor_name: string;
  actor_designation?: string;
  notes: string;
  created_at: string;
}

export interface EquipmentInstallation {
  id: string;
  installation_ref: string;
  request_id: string;
  request_ref: string;
  gate_pass_id: string;
  gate_pass_number: string;
  client_or_recipient: string;
  actual_installation_location: string;
  installation_date: string;
  activation_date: string | null;
  outcome: InstallationOutcome;
  initial_outcome?: InstallationOutcome;
  technical_remarks: string;
  installer_id: string;
  installer_employee_code: string;
  installer_name: string;
  installer_designation: string;
  installer_confirmed: boolean;
  activation_confirmed_by?: string | null;
  activation_confirmed_by_code?: string | null;
  activation_confirmed_by_name?: string | null;
  activation_confirmed_by_designation?: string | null;
  activation_confirmed_at?: string | null;
  activation_remarks?: string;
  installed_at: string;
  created_at: string;
  items?: EquipmentInstallationItem[];
  events?: EquipmentInstallationEvent[];
}

export interface FaultyMaintenanceSummaryItem {
  id: string;
  asset_id: string;
  parent_batch_item_id?: string | null;
  equipment_name: string;
  manufacturer: string;
  model: string;
  tracking_mode: EquipmentTrackingMode;
  kit_serial_number: string | null;
  ut_id: string | null;
  router_serial_number: string | null;
  condition: EquipmentCondition;
  status: EquipmentStatus;
  current_location: string;
  quantity: number;
  faulty_quantity: number;
  under_maintenance_quantity: number;
  updated_at: string;
}

export interface OutstandingEquipmentOverview {
  migrationRequired?: boolean;
  allocations: EligibleReleasedAllocation[];
  faultyAndMaintenanceItems: FaultyMaintenanceSummaryItem[];
  openDiscrepancies?: ReturnDiscrepancy[];
  openDiscrepanciesCount?: number;
  returnsAwaitingSecurityCount: number;
  returnsAwaitingStockCount: number;
}

export interface ExtendedEquipmentPassport {
  item: EquipmentItem;
  movements: StockMovement[];
  custody?: {
    custodian_type: string;
    custodian_name: string | null;
    warehouse_storage_location: string;
    intended_destination?: string | null;
    deployment_location: string | null;
    current_deployment_location?: string | null;
    active_request_ref: string | null;
    active_gate_pass_number: string | null;
    active_field_custodies?: Array<{
      allocation_id: string;
      request_id: string;
      request_ref: string;
      gate_pass_number: string | null;
      client_or_recipient: string;
      delivery_site: string;
      deployment_location: string | null;
      custodian_name: string;
      allocation_status: string;
      reserved_qty: number;
      released_outstanding_qty: number;
      installed_active_qty: number;
      pending_return_qty: number;
      discrepancy_pending_qty: number;
    }>;
  };
  allocations?: Array<{
    allocation_id: string;
    request_id: string;
    request_ref: string;
    approval_revision: number;
    allocation_status: string;
    allocated_quantity: number;
    released_outstanding_qty: number;
    installed_active_qty: number;
    pending_return_qty: number;
    discrepancy_pending_qty?: number;
    returned_total_qty: number;
    requester_name: string;
    requester_employee_code: string;
    department_code: string;
    client_or_recipient: string;
    delivery_site: string;
    purpose: RequestPurpose;
    commercial_status: RequestCommercialStatus;
    expected_return_date: string | null;
    gate_pass_id: string | null;
    gate_pass_number: string | null;
    gate_pass_status: GatePassStatus | null;
    allocated_at: string;
    released_at: string | null;
  }>;
  installations?: Array<{
    installation_id: string;
    installation_ref: string;
    request_ref: string;
    gate_pass_number: string;
    client_or_recipient: string;
    actual_installation_location: string;
    installation_date: string;
    activation_date: string | null;
    outcome: InstallationOutcome;
    initial_outcome?: InstallationOutcome;
    technical_remarks: string;
    installer_name: string;
    installer_employee_code: string;
    activation_confirmed_by_name?: string | null;
    activation_confirmed_at?: string | null;
    activation_remarks?: string;
    installed_quantity: number;
    item_notes: string;
    installed_at: string;
    events?: EquipmentInstallationEvent[];
  }>;
  returns?: Array<{
    return_id: string;
    return_ref: string;
    status: EquipmentReturnStatus;
    request_ref: string;
    gate_pass_number: string;
    client_or_recipient: string;
    deployment_site: string;
    source_state: 'Released' | 'Installed';
    initiated_quantity: number;
    security_received_quantity: number | null;
    stock_confirmed_quantity: number | null;
    classified_available_qty: number;
    classified_maintenance_qty: number;
    classified_faulty_qty: number;
    reported_condition: EquipmentCondition;
    actual_condition: EquipmentCondition | null;
    storage_location: string | null;
    available_condition?: EquipmentCondition | null;
    available_storage_location?: string | null;
    maintenance_condition?: EquipmentCondition | null;
    maintenance_storage_location?: string | null;
    faulty_condition?: EquipmentCondition | null;
    faulty_storage_location?: string | null;
    return_reason: string;
    returner_name: string;
    initiated_by_name: string;
    security_verified_by_name: string | null;
    stock_confirmed_by_name: string | null;
    cancelled_by_name?: string | null;
    cancelled_at?: string | null;
    cancellation_reason?: string | null;
    has_discrepancy: boolean;
    discrepancy_notes: string;
    initiated_at: string;
    security_verified_at: string | null;
    completed_at: string | null;
  }>;
  discrepancies?: ReturnDiscrepancy[];
  partitioned_batches?: Array<{
    id: string;
    asset_id: string;
    status: EquipmentStatus;
    condition: EquipmentCondition;
    current_location: string;
    quantity: number;
    available_quantity: number;
    under_maintenance_quantity: number;
    faulty_quantity: number;
    created_at: string;
  }>;
}

export type ActiveRoute =
  | 'overview'
  | 'employees'
  | 'departments'
  | 'inventory'
  | 'requests'
  | 'gate-passes'
  | 'returns'
  | 'installations'
  | 'outstanding-equipment'
  | 'reports'
  | 'audit-logs'
  | 'system-settings'
  | 'profile'
  | 'future-maintenance'
  | 'future-procurement';

export interface FutureModuleSpec {
  id: 'future-maintenance' | 'future-procurement';
  title: string;
  phase: string;
  summary: string;
  intendedRoles: TcemsRole[];
  capabilities: string[];
}

// ============================================================================
// Phase 4: Reporting, Analytics & Management Intelligence
// ============================================================================

export const PHASE4_REPORT_KEYS = [
  'inventory_stock',
  'equipment_movement',
  'departmental_usage',
  'requests_approvals',
  'gate_pass_security',
  'returns_discrepancies',
  'installation_activation',
  'outstanding_overdue',
  'faulty_maintenance',
  'employee_activity_audit',
] as const;

export type ReportKey = (typeof PHASE4_REPORT_KEYS)[number];
export type ReportExportFormat = 'xlsx' | 'pdf' | 'csv';

export interface Phase4DashboardData {
  migrationRequired?: boolean;
  role: TcemsRole;
  filters: {
    date_from: string | null;
    date_to: string | null;
    department_id: string | null;
  };
  inventory: {
    scope: 'warehouse' | 'technician_repair' | 'security_gate' | 'requester_catalog';
    total_equipment_units: number | null;
    active_asset_records: number | null;
    serialized_records: number | null;
    quantity_batch_records: number | null;
    available_units: number | null;
    reserved_units: number | null;
    released_units: number | null;
    installed_units: number | null;
    pending_return_units: number | null;
    under_maintenance_units: number | null;
    faulty_units: number | null;
  };
  requests: {
    total_requests: number;
    draft_count: number;
    pending_stock_count: number;
    pending_finance_count: number;
    pending_md_count: number;
    awaiting_security_count: number;
    released_count: number;
    approved_count: number;
    rejected_count: number;
    cancelled_count: number;
    awaiting_management_action_count: number;
    my_action_required_count: number;
  };
  request_stages_chart: Array<{ stage: string; count: number }>;
  returns: {
    total_returns: number;
    completed_count: number;
    completed_clean_count: number;
    completed_with_discrepancy_count: number;
    pending_count: number;
    awaiting_security_count: number;
    awaiting_stock_count: number;
    cancelled_count: number;
    total_returned_units: number;
    open_discrepancies_count: number;
  };
  outstanding: {
    open_allocations_count: number;
    outstanding_units: number;
    released_uninstalled_units: number;
    installed_active_units: number;
    pending_return_units: number;
    discrepancy_held_units: number;
    overdue_allocations_count: number;
    overdue_units: number;
  };
  installations: {
    total_installations: number | null;
    completed_activated_count: number | null;
    pending_activation_count: number | null;
    partially_commissioned_count: number | null;
    total_installed_units: number | null;
    activation_rate_pct: number | null;
    avg_activation_days: number | null;
  };
  department_usage: Array<{
    department_id: string;
    department_code: string;
    department_name: string;
    is_active: boolean;
    total_requests: number;
    released_requests: number;
    active_field_units: number;
    installed_active_units: number;
    returned_units: number;
    overdue_units: number;
  }>;
  recent_movements: Array<{
    id: string;
    equipment_item_id: string;
    asset_id: string;
    equipment_name: string;
    movement_type: StockMovementType;
    quantity_delta: number;
    quantity_after: number;
    previous_status: EquipmentStatus | null;
    new_status: EquipmentStatus;
    new_location: string;
    performed_by_email: string;
    performed_by_role: string;
    reason: string;
    created_at: string;
  }>;
  monthly_movements_chart: Array<{
    month: string;
    month_key: string;
    total_events: number;
    intake_events: number;
    release_events: number;
    return_events: number;
  }>;
  awaiting_action_requests: Array<{
    id: string;
    request_ref: string;
    status: EquipmentRequestStatus;
    requester_name: string;
    department_code: string;
    department_name: string;
    client_or_recipient: string;
    purpose: RequestPurpose;
    submitted_at: string;
    requested_units: number;
  }>;
}

export interface Phase4IntelligenceData {
  migrationRequired?: boolean;
  filters: {
    date_from: string | null;
    date_to: string | null;
    department_id: string | null;
  };
  most_requested_equipment: Array<{
    equipment_type_id: string;
    sku_code: string;
    equipment_name: string;
    category_name: string;
    tracking_mode: EquipmentTrackingMode;
    request_count: number;
    requested_unit_quantity: number;
    allocated_unit_quantity: number;
  }>;
  demand_by_department: Array<{
    department_id: string;
    department_code: string;
    department_name: string;
    request_count: number;
    released_request_count: number;
    requested_unit_quantity: number;
    allocated_unit_quantity: number;
    outstanding_unit_quantity: number;
    returned_unit_quantity: number;
  }>;
  monthly_movements: Array<{
    month_key: string;
    month: string;
    movement_events: number;
    distinct_asset_records: number;
    stock_received_units: number;
    released_events: number;
    installed_events: number;
    returned_to_stock_events: number;
  }>;
  approval_turnaround: {
    measured_requests_count: number;
    released_requests_count: number;
    avg_submission_to_stock_hours: number | null;
    avg_stock_to_finance_hours: number | null;
    avg_finance_to_md_hours: number | null;
    avg_md_to_release_hours: number | null;
    avg_end_to_end_hours: number | null;
  };
  return_compliance: {
    total_returnable_requests: number;
    returned_on_time_count: number;
    returned_late_count: number;
    currently_overdue_count: number;
    within_return_window_count: number;
    compliance_rate_pct: number;
  };
  installation_performance: {
    total_installations: number;
    completed_activated_count: number;
    pending_activation_count: number;
    partially_commissioned_count: number;
    total_installed_units: number;
    total_installed_asset_records: number;
    activation_completion_rate_pct: number;
    avg_days_release_to_install: number | null;
    avg_days_install_to_activation: number | null;
  };
  overdue_equipment: {
    open_allocations_count: number;
    distinct_outstanding_assets: number;
    total_outstanding_units: number;
    overdue_allocations_count: number;
    overdue_units: number;
    overdue_by_department: Array<{
      department_code: string;
      department_name: string;
      overdue_allocations: number;
      overdue_units: number;
    }>;
  };
  discrepancy_trends: {
    total_discrepancies: number;
    open_count: number;
    resolved_count: number;
    open_discrepancy_units: number;
    total_discrepancy_units: number;
    recovered_available_units: number;
    recovered_maintenance_units: number;
    recovered_faulty_units: number;
    monthly_trend: Array<{
      month_key: string;
      month: string;
      discrepancy_records: number;
      discrepancy_units: number;
      resolved_records: number;
    }>;
  };
}

export interface ReportFilterState {
  date_from?: string;
  date_to?: string;
  department_id?: string;
  category_id?: string;
  status?: string;
  tracking_mode?: string;
  movement_type?: string;
  purpose?: string;
  outcome?: string;
  role?: string;
  action?: string;
  event_type?: string;
  record_ref?: string;
  search?: string;
  overdue_only?: boolean;
  discrepancy_only?: boolean;
  include_empty?: boolean;
  sort_by?: string;
  sort_dir?: 'asc' | 'desc';
  page?: number;
  page_size?: number;
}

export interface Phase4ReportResponse {
  migrationRequired?: boolean;
  report_key: ReportKey;
  title: string;
  generated_at: string;
  generated_by: {
    id: string;
    employee_code: string;
    full_name: string;
    role: TcemsRole;
  };
  pagination: {
    page: number;
    page_size: number;
    total_count: number;
    total_pages: number;
  };
  summary: Record<string, number | string | null>;
  rows: Array<Record<string, unknown>>;
}

export interface AuditLogSearchItem extends AuditLog {
  actor_name?: string;
  actor_employee_code?: string | null;
  department_name?: string | null;
  event_type?: string;
  record_ref?: string | null;
}

// ============================================================================
// System Administration, Corporate Branding & Notification Delivery Tracking
// ============================================================================

export type SystemDateFormat = 'YYYY-MM-DD' | 'DD/MM/YYYY' | 'MMM D, YYYY';

export interface NotificationEventPreference {
  in_app: boolean;
  email: boolean;
  slack: boolean;
}

export interface SystemBranding {
  company_name: string;
  company_short_name: string;
  company_email: string;
  company_phone: string;
  company_address: string;
  company_website: string;
  company_logo_url: string;
  include_logo_in_documents: boolean;
  document_header_subtitle: string;
  document_footer_text: string;
  system_timezone: string;
  date_format: SystemDateFormat;
}

export interface SystemSettings extends SystemBranding {
  id: number;
  email_notifications_enabled: boolean;
  slack_notifications_enabled: boolean;
  overdue_reminder_frequency_hours: number;
  overdue_escalation_days: number;
  notification_event_preferences: Record<string, NotificationEventPreference>;
  updated_by: string | null;
  updated_by_email: string | null;
  created_at?: string;
  updated_at?: string;
}

export type NotificationDeliveryStatus =
  | 'pending'
  | 'retrying'
  | 'delivered'
  | 'failed'
  | 'not_configured'
  | 'skipped_disabled';

export interface NotificationDeliveryLog {
  id: string;
  dedupe_key: string;
  event_type: string;
  channel: 'email' | 'slack';
  record_ref: string;
  gate_pass_number: string | null;
  title: string;
  summary: string;
  recipient_summary: string;
  payload: Record<string, unknown>;
  status: NotificationDeliveryStatus;
  attempts: number;
  max_attempts: number;
  next_retry_at: string | null;
  last_error: string | null;
  provider_message_id: string | null;
  delivered_at: string | null;
  created_at: string;
  updated_at: string;
}

export interface NotificationDeliverySummary {
  migrationRequired?: boolean;
  deliveries: NotificationDeliveryLog[];
  counts: {
    delivered: number;
    retrying: number;
    failed: number;
    not_configured: number;
    skipped_disabled: number;
  };
  integrationStatus: NotificationIntegrationStatus;
}

export interface TestCleanupPreview {
  eligible_non_admin_employees: number;
  equipment_items_count: number;
  stock_movements_count: number;
  equipment_requests_count: number;
  digital_gate_passes_count: number;
  equipment_returns_count: number;
  equipment_installations_count: number;
  return_discrepancies_count: number;
  notifications_count: number;
  notification_deliveries_count: number;
  preserved_administrators: number;
  preserved_departments: number;
  preserved_audit_logs: number;
  required_confirmation_phrase: string;
}

export interface TestCleanupResult {
  executed_by: string;
  executed_at: string;
  deleted_non_admin_employees: number;
  deleted_equipment_items: number;
  deleted_requests: number;
  deleted_returns: number;
  deleted_installations: number;
  preserved_administrators: number;
  preserved_departments: number;
  preserved_audit_logs: number;
}


