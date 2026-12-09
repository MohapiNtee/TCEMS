import type {
  AuditLogSearchItem,
  BulkImportValidationResult,
  DashboardSummary,
  Department,
  DigitalGatePass,
  EligibleReleasedAllocation,
  Employee,
  EquipmentCategory,
  EquipmentCondition,
  EquipmentInstallation,
  EquipmentItem,
  EquipmentRequest,
  EquipmentRequestStatus,
  EquipmentReturn,
  EquipmentReturnStatus,
  EquipmentStatus,
  EquipmentTrackingMode,
  EquipmentType,
  ExtendedEquipmentPassport,
  InstallationOutcome,
  InventoryOverview,
  NotificationDeliverySummary,
  NotificationIntegrationStatus,
  OutstandingEquipmentOverview,
  Phase4DashboardData,
  Phase4IntelligenceData,
  Phase4ReportResponse,
  PublicSystemConfig,
  ReportExportFormat,
  ReportFilterState,
  ReportKey,
  RequestCommercialStatus,
  RequestPurpose,
  RequestWorkflowSummary,
  RequestableAvailabilityItem,
  ReturnDiscrepancy,
  ReturnDiscrepancyDisposition,
  SystemBranding,
  SystemSettings,
  TcemsNotification,
  TcemsRole,
  TestCleanupPreview,
  TestCleanupResult,
} from '../types/tcems';

async function requestJson<T>(url: string, options: RequestInit = {}, token?: string): Promise<T> {
  const headers = new Headers(options.headers);
  headers.set('Accept', 'application/json');
  if (options.body && !headers.has('Content-Type')) {
    headers.set('Content-Type', 'application/json');
  }
  if (token) {
    headers.set('Authorization', `Bearer ${token}`);
  }

  const res = await fetch(url, { ...options, headers });
  const text = await res.text();
  let parsed: Record<string, unknown> = {};
  if (text) {
    try {
      parsed = JSON.parse(text) as Record<string, unknown>;
    } catch {
      parsed = { error: text };
    }
  }

  if (!res.ok) {
    const message = typeof parsed.error === 'string' ? parsed.error : `Request failed (${res.status})`;
    const err = new Error(message) as Error & { code?: string; status?: number };
    err.code = typeof parsed.code === 'string' ? parsed.code : undefined;
    err.status = res.status;
    throw err;
  }

  return parsed as T;
}

export const tcemsApi = {
  getPublicConfig(): Promise<PublicSystemConfig> {
    return requestJson<PublicSystemConfig>('/api/system/public-config');
  },

  async getMigrationSql(file?: string): Promise<string> {
    const qs = file ? `?file=${encodeURIComponent(file)}` : '';
    const res = await fetch(`/api/system/migration-sql${qs}`);
    if (!res.ok) {
      throw new Error('Unable to load SQL migration.');
    }
    return res.text();
  },

  async downloadImportTemplate(token: string, format: 'csv' | 'xlsx'): Promise<Blob> {
    const res = await fetch(`/api/inventory/import/template?format=${encodeURIComponent(format)}`, {
      headers: {
        Authorization: `Bearer ${token}`,
      },
    });
    if (!res.ok) {
      const text = await res.text().catch(() => '');
      throw new Error(text || `Unable to download ${format.toUpperCase()} template.`);
    }
    return res.blob();
  },

  getCurrentEmployee(token: string): Promise<{
    employee: Employee;
    permissions: {
      canRegisterEmployees: boolean;
      canManageDepartments: boolean;
      canManageAccountStatus: boolean;
      canViewAuditLogs: boolean;
      canViewAllEmployees: boolean;
      canRequestEquipment: boolean;
      canManageInventoryConfig?: boolean;
      canManageInventoryStock?: boolean;
      canViewInventoryOversight?: boolean;
    };
  }> {
    return requestJson('/api/auth/me', {}, token);
  },

  auditPasswordResetRequest(email: string): Promise<{ ok: boolean }> {
    return requestJson('/api/auth/audit-password-reset', {
      method: 'POST',
      body: JSON.stringify({ email }),
    });
  },

  auditPasswordUpdated(token: string): Promise<{ ok: boolean }> {
    return requestJson('/api/auth/audit-password-updated', { method: 'POST' }, token);
  },

  getDashboardSummary(token: string): Promise<DashboardSummary> {
    return requestJson('/api/dashboard/summary', {}, token);
  },

  getDepartments(token: string): Promise<{ departments: Department[] }> {
    return requestJson('/api/departments', {}, token);
  },

  createDepartment(
    token: string,
    payload: { code: string; name: string; cost_center: string; description: string }
  ): Promise<{ department: Department }> {
    return requestJson(
      '/api/departments',
      {
        method: 'POST',
        body: JSON.stringify(payload),
      },
      token
    );
  },

  updateDepartment(
    token: string,
    id: string,
    payload: { code?: string; name?: string; cost_center?: string; description?: string; is_active?: boolean }
  ): Promise<{ department: Department }> {
    return requestJson(
      `/api/departments/${encodeURIComponent(id)}`,
      {
        method: 'PATCH',
        body: JSON.stringify(payload),
      },
      token
    );
  },

  setDepartmentStatus(
    token: string,
    id: string,
    is_active: boolean
  ): Promise<{ department: Department }> {
    return requestJson(
      `/api/departments/${encodeURIComponent(id)}/status`,
      {
        method: 'POST',
        body: JSON.stringify({ is_active }),
      },
      token
    );
  },

  getEmployees(token: string): Promise<{ employees: Employee[] }> {
    return requestJson('/api/employees', {}, token);
  },

  registerEmployee(
    token: string,
    payload: {
      full_name: string;
      email: string;
      employee_code: string;
      job_title: string;
      role: TcemsRole;
      department_id: string;
      phone?: string;
      provision_mode: 'password' | 'invite';
      initial_password?: string;
    }
  ): Promise<{ employee: Employee }> {
    return requestJson(
      '/api/employees',
      {
        method: 'POST',
        body: JSON.stringify(payload),
      },
      token
    );
  },

  updateEmployee(
    token: string,
    id: string,
    payload: {
      full_name?: string;
      job_title?: string;
      role?: TcemsRole;
      department_id?: string;
      phone?: string;
    }
  ): Promise<{ employee: Employee }> {
    return requestJson(
      `/api/employees/${encodeURIComponent(id)}`,
      {
        method: 'PATCH',
        body: JSON.stringify(payload),
      },
      token
    );
  },

  setEmployeeStatus(
    token: string,
    id: string,
    status: 'active' | 'deactivated'
  ): Promise<{ employee: Employee }> {
    return requestJson(
      `/api/employees/${encodeURIComponent(id)}/status`,
      {
        method: 'POST',
        body: JSON.stringify({ status }),
      },
      token
    );
  },

  getAuditLogs(
    token: string,
    params: {
      action?: string;
      role?: string;
      department_id?: string;
      event_type?: string;
      employee?: string;
      record_ref?: string;
      date_from?: string;
      date_to?: string;
      search?: string;
      limit?: number;
    } = {}
  ): Promise<{ logs: AuditLogSearchItem[] }> {
    const sp = new URLSearchParams();
    if (params.action && params.action !== 'ALL') sp.set('action', params.action);
    if (params.role && params.role !== 'ALL') sp.set('role', params.role);
    if (params.department_id && params.department_id !== 'ALL') sp.set('department_id', params.department_id);
    if (params.event_type && params.event_type !== 'ALL') sp.set('event_type', params.event_type);
    if (params.employee) sp.set('employee', params.employee);
    if (params.record_ref) sp.set('record_ref', params.record_ref);
    if (params.date_from) sp.set('date_from', params.date_from);
    if (params.date_to) sp.set('date_to', params.date_to);
    if (params.search) sp.set('search', params.search);
    if (params.limit) sp.set('limit', String(params.limit));
    const qs = sp.toString();
    return requestJson(`/api/audit-logs${qs ? `?${qs}` : ''}`, {}, token);
  },

  // Phase 2A Inventory Management API
  getInventoryOverview(token: string): Promise<InventoryOverview> {
    return requestJson('/api/inventory/overview', {}, token);
  },

  getInventoryCategories(token: string): Promise<{ categories: EquipmentCategory[] }> {
    return requestJson('/api/inventory/categories', {}, token);
  },

  createInventoryCategory(
    token: string,
    payload: { code: string; name: string; description: string }
  ): Promise<{ category: EquipmentCategory }> {
    return requestJson(
      '/api/inventory/categories',
      { method: 'POST', body: JSON.stringify(payload) },
      token
    );
  },

  updateInventoryCategory(
    token: string,
    id: string,
    payload: { code?: string; name?: string; description?: string; is_active?: boolean }
  ): Promise<{ category: EquipmentCategory }> {
    return requestJson(
      `/api/inventory/categories/${encodeURIComponent(id)}`,
      { method: 'PATCH', body: JSON.stringify(payload) },
      token
    );
  },

  getInventoryTypes(token: string): Promise<{ types: EquipmentType[] }> {
    return requestJson('/api/inventory/types', {}, token);
  },

  createInventoryType(
    token: string,
    payload: {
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
    }
  ): Promise<{ type: EquipmentType }> {
    return requestJson(
      '/api/inventory/types',
      { method: 'POST', body: JSON.stringify(payload) },
      token
    );
  },

  updateInventoryType(
    token: string,
    id: string,
    payload: {
      category_id?: string;
      name?: string;
      manufacturer?: string;
      model?: string;
      tracking_mode?: EquipmentTrackingMode;
      requires_kit_serial?: boolean;
      requires_ut_id?: boolean;
      requires_router_serial?: boolean;
      description?: string;
      is_active?: boolean;
    }
  ): Promise<{ type: EquipmentType }> {
    return requestJson(
      `/api/inventory/types/${encodeURIComponent(id)}`,
      { method: 'PATCH', body: JSON.stringify(payload) },
      token
    );
  },

  getInventoryItems(
    token: string,
    params: {
      search?: string;
      status?: string;
      category_id?: string;
      tracking_mode?: string;
    } = {}
  ): Promise<{ items: EquipmentItem[] }> {
    const sp = new URLSearchParams();
    if (params.search) sp.set('search', params.search);
    if (params.status && params.status !== 'ALL') sp.set('status', params.status);
    if (params.category_id && params.category_id !== 'ALL') sp.set('category_id', params.category_id);
    if (params.tracking_mode && params.tracking_mode !== 'ALL') sp.set('tracking_mode', params.tracking_mode);
    const qs = sp.toString();
    return requestJson(`/api/inventory/items${qs ? `?${qs}` : ''}`, {}, token);
  },

  getRequestableAvailability(
    token: string,
    params: { search?: string; category_id?: string } = {}
  ): Promise<{ availability: RequestableAvailabilityItem[] }> {
    const sp = new URLSearchParams();
    if (params.search) sp.set('search', params.search);
    if (params.category_id && params.category_id !== 'ALL') sp.set('category_id', params.category_id);
    const qs = sp.toString();
    return requestJson(`/api/inventory/availability${qs ? `?${qs}` : ''}`, {}, token);
  },

  getEquipmentPassport(
    token: string,
    id: string
  ): Promise<ExtendedEquipmentPassport> {
    return requestJson(`/api/inventory/items/${encodeURIComponent(id)}/passport`, {}, token);
  },

  receiveEquipmentStock(
    token: string,
    payload: {
      equipment_type_id: string;
      condition: EquipmentCondition;
      current_location: string;
      date_received: string;
      quantity: number;
      status: EquipmentStatus;
      kit_serial_number?: string;
      ut_id?: string;
      router_serial_number?: string;
      notes?: string;
    }
  ): Promise<{ item: EquipmentItem }> {
    return requestJson(
      '/api/inventory/items/receive',
      { method: 'POST', body: JSON.stringify(payload) },
      token
    );
  },

  increaseEquipmentStock(
    token: string,
    id: string,
    payload: { added_quantity: number; current_location?: string; reason?: string }
  ): Promise<{ item: EquipmentItem }> {
    return requestJson(
      `/api/inventory/items/${encodeURIComponent(id)}/increase`,
      { method: 'POST', body: JSON.stringify(payload) },
      token
    );
  },

  adjustQuantityBatchBreakdown(
    token: string,
    id: string,
    payload: {
      from_status: EquipmentStatus;
      to_status: EquipmentStatus;
      quantity: number;
      current_location?: string;
      reason?: string;
    }
  ): Promise<{ item: EquipmentItem }> {
    return requestJson(
      `/api/inventory/items/${encodeURIComponent(id)}/adjust-quantity`,
      { method: 'POST', body: JSON.stringify(payload) },
      token
    );
  },

  updateEquipmentItem(
    token: string,
    id: string,
    payload: {
      status?: EquipmentStatus;
      condition?: EquipmentCondition;
      current_location?: string;
      notes?: string;
      reason?: string;
    }
  ): Promise<{ item: EquipmentItem }> {
    return requestJson(
      `/api/inventory/items/${encodeURIComponent(id)}`,
      { method: 'PATCH', body: JSON.stringify(payload) },
      token
    );
  },

  validateBulkImport(
    token: string,
    payload: { fileName: string; fileBase64: string }
  ): Promise<BulkImportValidationResult> {
    return requestJson(
      '/api/inventory/import/validate',
      { method: 'POST', body: JSON.stringify(payload) },
      token
    );
  },

  commitBulkImport(
    token: string,
    payload: { fileName: string; fileBase64: string }
  ): Promise<{ imported_count: number; asset_ids: string[] }> {
    return requestJson(
      '/api/inventory/import/commit',
      { method: 'POST', body: JSON.stringify(payload) },
      token
    );
  },

  // ============================================================================
  // Phase 2B Equipment Requests, Sequential Approvals & Digital Gate Pass API
  // ============================================================================

  getRequestsSummary(token: string): Promise<RequestWorkflowSummary> {
    return requestJson('/api/requests/summary', {}, token);
  },

  getEquipmentRequests(
    token: string,
    params: { status?: EquipmentRequestStatus | 'ALL'; scope?: 'all' | 'mine' | 'queue'; search?: string } = {}
  ): Promise<{ requests: EquipmentRequest[]; migrationRequired?: boolean }> {
    const sp = new URLSearchParams();
    if (params.status && params.status !== 'ALL') sp.set('status', params.status);
    if (params.scope) sp.set('scope', params.scope);
    if (params.search) sp.set('search', params.search);
    const qs = sp.toString();
    return requestJson(`/api/requests${qs ? `?${qs}` : ''}`, {}, token);
  },

  getEquipmentRequestDetail(token: string, id: string): Promise<{ request: EquipmentRequest }> {
    return requestJson(`/api/requests/${encodeURIComponent(id)}`, {}, token);
  },

  createEquipmentRequest(
    token: string,
    payload: {
      client_or_recipient: string;
      delivery_site: string;
      account_or_contract_ref: string;
      commercial_status: RequestCommercialStatus;
      purpose: RequestPurpose;
      expected_return_date: string | null;
      additional_notes: string;
      lines: Array<{ equipment_type_id: string; requested_quantity: number }>;
      submit: boolean;
    }
  ): Promise<{ request: EquipmentRequest }> {
    return requestJson(
      '/api/requests',
      { method: 'POST', body: JSON.stringify(payload) },
      token
    );
  },

  updateEquipmentRequestDraft(
    token: string,
    id: string,
    payload: {
      client_or_recipient: string;
      delivery_site: string;
      account_or_contract_ref: string;
      commercial_status: RequestCommercialStatus;
      purpose: RequestPurpose;
      expected_return_date: string | null;
      additional_notes: string;
      lines: Array<{ equipment_type_id: string; requested_quantity: number }>;
      submit: boolean;
    }
  ): Promise<{ request: EquipmentRequest }> {
    return requestJson(
      `/api/requests/${encodeURIComponent(id)}`,
      { method: 'PATCH', body: JSON.stringify(payload) },
      token
    );
  },

  reopenEquipmentRequest(
    token: string,
    id: string,
    reason: string
  ): Promise<{ request: EquipmentRequest }> {
    return requestJson(
      `/api/requests/${encodeURIComponent(id)}/reopen`,
      { method: 'POST', body: JSON.stringify({ reason }) },
      token
    );
  },

  getAvailableStockForRequest(
    token: string,
    requestId: string
  ): Promise<{ items: EquipmentItem[] }> {
    return requestJson(`/api/requests/${encodeURIComponent(requestId)}/available-stock`, {}, token);
  },

  stockVerifyRequest(
    token: string,
    requestId: string,
    payload: {
      allocations: Array<{
        request_line_id: string;
        equipment_item_id: string;
        allocated_quantity: number;
        stock_record_verified: boolean;
      }>;
      notes: string;
    }
  ): Promise<{ request: EquipmentRequest }> {
    return requestJson(
      `/api/requests/${encodeURIComponent(requestId)}/stock-verify`,
      { method: 'POST', body: JSON.stringify(payload) },
      token
    );
  },

  financeApproveRequest(
    token: string,
    requestId: string,
    notes: string
  ): Promise<{ request: EquipmentRequest }> {
    return requestJson(
      `/api/requests/${encodeURIComponent(requestId)}/finance-approve`,
      { method: 'POST', body: JSON.stringify({ notes }) },
      token
    );
  },

  mdApproveRequest(
    token: string,
    requestId: string,
    notes: string
  ): Promise<{ request: EquipmentRequest; gate_pass: DigitalGatePass }> {
    return requestJson(
      `/api/requests/${encodeURIComponent(requestId)}/md-approve`,
      { method: 'POST', body: JSON.stringify({ notes }) },
      token
    );
  },

  rejectRequest(
    token: string,
    requestId: string,
    reason: string
  ): Promise<{ request: EquipmentRequest }> {
    return requestJson(
      `/api/requests/${encodeURIComponent(requestId)}/reject`,
      { method: 'POST', body: JSON.stringify({ reason }) },
      token
    );
  },

  cancelRequest(
    token: string,
    requestId: string,
    reason: string
  ): Promise<{ request: EquipmentRequest }> {
    return requestJson(
      `/api/requests/${encodeURIComponent(requestId)}/cancel`,
      { method: 'POST', body: JSON.stringify({ reason }) },
      token
    );
  },

  getGatePasses(
    token: string,
    params: { status?: 'ALL' | 'Active' | 'Used' | 'Voided'; search?: string } = {}
  ): Promise<{ gatePasses: DigitalGatePass[]; migrationRequired?: boolean }> {
    const sp = new URLSearchParams();
    if (params.status && params.status !== 'ALL') sp.set('status', params.status);
    if (params.search) sp.set('search', params.search);
    const qs = sp.toString();
    return requestJson(`/api/gate-passes${qs ? `?${qs}` : ''}`, {}, token);
  },

  lookupGatePassByQrToken(
    token: string,
    qrToken: string
  ): Promise<{ gatePass: DigitalGatePass }> {
    return requestJson(
      `/api/gate-passes/verify-lookup?token=${encodeURIComponent(qrToken)}`,
      {},
      token
    );
  },

  verifyGatePassExit(
    token: string,
    gatePassId: string,
    payload: {
      collector_name: string;
      collector_id_number: string;
      vehicle_registration: string;
      verified_allocations: Array<{
        allocation_id: string;
        verified_quantity: number;
        physical_verified: boolean;
        serial_verified: boolean;
      }>;
      collector_confirmed: boolean;
      security_confirmed: boolean;
      notes: string;
    }
  ): Promise<{ request: EquipmentRequest; gate_pass: DigitalGatePass }> {
    return requestJson(
      `/api/gate-passes/${encodeURIComponent(gatePassId)}/verify-exit`,
      { method: 'POST', body: JSON.stringify(payload) },
      token
    );
  },

  getNotifications(token: string): Promise<{
    notifications: TcemsNotification[];
    unreadCount: number;
    integrations: NotificationIntegrationStatus | null;
    migrationRequired?: boolean;
  }> {
    return requestJson('/api/notifications', {}, token);
  },

  markNotificationRead(token: string, id: string): Promise<{ notification: TcemsNotification }> {
    return requestJson(
      `/api/notifications/${encodeURIComponent(id)}/read`,
      { method: 'POST' },
      token
    );
  },

  markAllNotificationsRead(token: string): Promise<{ ok: boolean }> {
    return requestJson('/api/notifications/read-all', { method: 'POST' }, token);
  },

  // ============================================================================
  // Phase 3 Equipment Returns, Installation Close-out & Outstanding Equipment
  // ============================================================================

  getEligibleReturnAllocations(
    token: string
  ): Promise<{ allocations: EligibleReleasedAllocation[]; migrationRequired?: boolean }> {
    return requestJson('/api/returns/eligible', {}, token);
  },

  getEquipmentReturns(
    token: string,
    params: { status?: EquipmentReturnStatus | 'ALL'; scope?: 'all' | 'mine' | 'queue'; search?: string } = {}
  ): Promise<{ returns: EquipmentReturn[]; migrationRequired?: boolean }> {
    const sp = new URLSearchParams();
    if (params.status && params.status !== 'ALL') sp.set('status', params.status);
    if (params.scope) sp.set('scope', params.scope);
    if (params.search) sp.set('search', params.search);
    const qs = sp.toString();
    return requestJson(`/api/returns${qs ? `?${qs}` : ''}`, {}, token);
  },

  getEquipmentReturnDetail(token: string, id: string): Promise<{ returnRecord: EquipmentReturn }> {
    return requestJson(`/api/returns/${encodeURIComponent(id)}`, {}, token);
  },

  initiateEquipmentReturn(
    token: string,
    payload: {
      request_id: string;
      return_reason: string;
      returner_name: string;
      returner_contact: string;
      remarks: string;
      items: Array<{
        allocation_id: string;
        source_state: 'Released' | 'Installed';
        returned_quantity: number;
        reported_condition: EquipmentCondition;
        item_remarks: string;
      }>;
    }
  ): Promise<{ returnRecord: EquipmentReturn }> {
    return requestJson(
      '/api/returns',
      { method: 'POST', body: JSON.stringify(payload) },
      token
    );
  },

  verifyEquipmentReturnSecurity(
    token: string,
    returnId: string,
    payload: {
      returner_name: string;
      returner_id_number: string;
      vehicle_registration: string;
      verified_items: Array<{
        return_item_id: string;
        received_quantity: number;
        physical_verified: boolean;
        serial_verified: boolean;
        item_notes?: string;
      }>;
      security_confirmed: boolean;
      inspection_remarks: string;
    }
  ): Promise<{ returnRecord: EquipmentReturn }> {
    return requestJson(
      `/api/returns/${encodeURIComponent(returnId)}/security-verify`,
      { method: 'POST', body: JSON.stringify(payload) },
      token
    );
  },

  confirmEquipmentReturnReceipt(
    token: string,
    returnId: string,
    payload: {
      confirmed_items: Array<{
        return_item_id: string;
        available_qty: number;
        under_maintenance_qty: number;
        faulty_qty: number;
        actual_condition?: EquipmentCondition;
        storage_location?: string;
        available_condition?: EquipmentCondition;
        available_location?: string;
        maintenance_condition?: EquipmentCondition;
        maintenance_location?: string;
        faulty_condition?: EquipmentCondition;
        faulty_location?: string;
        discrepancy_notes?: string;
        inspection_notes?: string;
      }>;
      inspection_notes: string;
    }
  ): Promise<{ returnRecord: EquipmentReturn }> {
    return requestJson(
      `/api/returns/${encodeURIComponent(returnId)}/stock-confirm`,
      { method: 'POST', body: JSON.stringify(payload) },
      token
    );
  },

  cancelEquipmentReturn(
    token: string,
    returnId: string,
    reason: string
  ): Promise<{ returnRecord: EquipmentReturn }> {
    return requestJson(
      `/api/returns/${encodeURIComponent(returnId)}/cancel`,
      { method: 'POST', body: JSON.stringify({ reason }) },
      token
    );
  },

  resolveReturnDiscrepancy(
    token: string,
    discrepancyId: string,
    payload: {
      disposition: ReturnDiscrepancyDisposition;
      resolution_notes: string;
      actual_condition: EquipmentCondition;
      storage_location: string;
    }
  ): Promise<{ discrepancy: ReturnDiscrepancy }> {
    return requestJson(
      `/api/returns/discrepancies/${encodeURIComponent(discrepancyId)}/resolve`,
      { method: 'POST', body: JSON.stringify(payload) },
      token
    );
  },

  getInstallations(
    token: string,
    params: { outcome?: InstallationOutcome | 'ALL'; scope?: 'all' | 'mine'; search?: string } = {}
  ): Promise<{ installations: EquipmentInstallation[]; migrationRequired?: boolean }> {
    const sp = new URLSearchParams();
    if (params.outcome && params.outcome !== 'ALL') sp.set('outcome', params.outcome);
    if (params.scope) sp.set('scope', params.scope);
    if (params.search) sp.set('search', params.search);
    const qs = sp.toString();
    return requestJson(`/api/installations${qs ? `?${qs}` : ''}`, {}, token);
  },

  getInstallationDetail(token: string, id: string): Promise<{ installation: EquipmentInstallation }> {
    return requestJson(`/api/installations/${encodeURIComponent(id)}`, {}, token);
  },

  recordEquipmentInstallation(
    token: string,
    payload: {
      request_id: string;
      installation_date: string;
      activation_date: string | null;
      actual_installation_location: string;
      outcome: InstallationOutcome;
      technical_remarks: string;
      installer_confirmed: boolean;
      items: Array<{
        allocation_id: string;
        installed_quantity: number;
        item_notes: string;
      }>;
    }
  ): Promise<{ installation: EquipmentInstallation }> {
    return requestJson(
      '/api/installations',
      { method: 'POST', body: JSON.stringify(payload) },
      token
    );
  },

  confirmInstallationActivation(
    token: string,
    installationId: string,
    payload: {
      activation_date: string;
      activation_remarks: string;
    }
  ): Promise<{ installation: EquipmentInstallation }> {
    return requestJson(
      `/api/installations/${encodeURIComponent(installationId)}/confirm-activation`,
      { method: 'POST', body: JSON.stringify(payload) },
      token
    );
  },

  getOutstandingEquipment(
    token: string,
    sync = false
  ): Promise<OutstandingEquipmentOverview> {
    return requestJson(`/api/outstanding-equipment${sync ? '?sync=1' : ''}`, {}, token);
  },

  syncOverdueReturns(
    token: string
  ): Promise<{ newlyAlertedCount: number; migrationRequired?: boolean }> {
    return requestJson('/api/outstanding-equipment/sync-overdue', { method: 'POST' }, token);
  },

  // ============================================================================
  // Phase 4 Reporting, Analytics & Management Intelligence
  // ============================================================================

  getPhase4Dashboard(
    token: string,
    params: { date_from?: string; date_to?: string; department_id?: string } = {}
  ): Promise<Phase4DashboardData> {
    const sp = new URLSearchParams();
    if (params.date_from) sp.set('date_from', params.date_from);
    if (params.date_to) sp.set('date_to', params.date_to);
    if (params.department_id && params.department_id !== 'ALL') {
      sp.set('department_id', params.department_id);
    }
    const qs = sp.toString();
    return requestJson(`/api/phase4/dashboard${qs ? `?${qs}` : ''}`, {}, token);
  },

  getPhase4Intelligence(
    token: string,
    params: { date_from?: string; date_to?: string; department_id?: string } = {}
  ): Promise<Phase4IntelligenceData> {
    const sp = new URLSearchParams();
    if (params.date_from) sp.set('date_from', params.date_from);
    if (params.date_to) sp.set('date_to', params.date_to);
    if (params.department_id && params.department_id !== 'ALL') {
      sp.set('department_id', params.department_id);
    }
    const qs = sp.toString();
    return requestJson(`/api/phase4/intelligence${qs ? `?${qs}` : ''}`, {}, token);
  },

  getPhase4Report(
    token: string,
    reportKey: ReportKey,
    filters: ReportFilterState = {}
  ): Promise<Phase4ReportResponse> {
    const sp = new URLSearchParams();
    Object.entries(filters).forEach(([k, v]) => {
      if (v === undefined || v === null || v === '' || v === 'ALL' || v === false) return;
      sp.set(k, String(v));
    });
    const qs = sp.toString();
    return requestJson(`/api/phase4/reports/${encodeURIComponent(reportKey)}${qs ? `?${qs}` : ''}`, {}, token);
  },

  async exportPhase4Report(
    token: string,
    reportKey: ReportKey,
    format: ReportExportFormat,
    filters: ReportFilterState = {}
  ): Promise<Blob> {
    const sp = new URLSearchParams();
    sp.set('format', format);
    Object.entries(filters).forEach(([k, v]) => {
      if (k === 'page' || k === 'page_size') return;
      if (v === undefined || v === null || v === '' || v === 'ALL' || v === false) return;
      sp.set(k, String(v));
    });
    const res = await fetch(
      `/api/phase4/reports/${encodeURIComponent(reportKey)}/export?${sp.toString()}`,
      {
        headers: {
          Authorization: `Bearer ${token}`,
        },
      }
    );
    if (!res.ok) {
      const text = await res.text().catch(() => '');
      let message = `Unable to export ${format.toUpperCase()} report.`;
      if (text) {
        try {
          const parsed = JSON.parse(text) as { error?: string };
          if (parsed.error) message = parsed.error;
        } catch {
          message = text;
        }
      }
      throw new Error(message);
    }
    return res.blob();
  },

  // ============================================================================
  // Corporate Branding, System Administration, Delivery Logs & Guarded Cleanup
  // ============================================================================

  getSystemBranding(): Promise<{ branding: SystemBranding; migrationRequired?: boolean }> {
    return requestJson('/api/system/branding');
  },

  getAdminSystemSettings(token: string): Promise<{
    migrationRequired?: boolean;
    settings: SystemSettings;
    integrationStatus: NotificationIntegrationStatus;
  }> {
    return requestJson('/api/admin/settings', {}, token);
  },

  updateAdminSystemSettings(
    token: string,
    updates: Partial<SystemSettings>
  ): Promise<{ settings: SystemSettings; integrationStatus: NotificationIntegrationStatus }> {
    return requestJson(
      '/api/admin/settings',
      { method: 'PATCH', body: JSON.stringify(updates) },
      token
    );
  },

  getNotificationDeliveries(token: string): Promise<NotificationDeliverySummary> {
    return requestJson('/api/admin/notifications/deliveries', {}, token);
  },

  sendTestExternalNotification(
    token: string,
    recipientEmail?: string
  ): Promise<{
    auditRecorded: boolean;
    results: Array<{
      channel: 'email' | 'slack';
      attempted: boolean;
      delivered: boolean;
      status: string;
      reason: string;
    }>;
  }> {
    return requestJson(
      '/api/admin/notifications/test',
      {
        method: 'POST',
        body: JSON.stringify({ recipient_email: recipientEmail }),
      },
      token
    );
  },

  retryNotificationDelivery(
    token: string,
    deliveryId?: string
  ): Promise<{ processed: number; delivered: number; failed: number; auditRecorded: boolean }> {
    return requestJson(
      '/api/admin/notifications/retry',
      {
        method: 'POST',
        body: JSON.stringify(deliveryId ? { delivery_id: deliveryId } : {}),
      },
      token
    );
  },

  previewTestDataCleanup(token: string): Promise<{ preview: TestCleanupPreview }> {
    return requestJson('/api/admin/cleanup/preview', {}, token);
  },

  executeTestDataCleanup(
    token: string,
    confirmationPhrase: string
  ): Promise<{ result: TestCleanupResult }> {
    return requestJson(
      '/api/admin/cleanup/execute',
      {
        method: 'POST',
        body: JSON.stringify({ confirmation_phrase: confirmationPhrase }),
      },
      token
    );
  },
};
