import type { Express, NextFunction, Request, Response } from 'express';
import type { SupabaseClient } from '@supabase/supabase-js';
import {
  PHASE4_REPORT_KEYS,
  type Employee,
  type Phase4ReportResponse,
  type ReportExportFormat,
  type ReportFilterState,
  type ReportKey,
  type TcemsRole,
} from '../src/types/tcems.ts';
import {
  generateReportCsv,
  generateReportExcel,
  generateReportPdf,
} from './reportExports.ts';
import { fetchSystemBrandingSafe } from './phase5Routes.ts';

const UUID_REGEX = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const DATE_REGEX = /^\d{4}-\d{2}-\d{2}$/;

const REPORT_ACCESS_BY_KEY: Record<ReportKey, TcemsRole[]> = {
  inventory_stock: ['Administrator', 'Managing Director', 'Finance Manager', 'Stock Controller'],
  equipment_movement: ['Administrator', 'Managing Director', 'Finance Manager', 'Stock Controller'],
  departmental_usage: ['Administrator', 'Managing Director', 'Finance Manager', 'Stock Controller', 'Security Officer'],
  requests_approvals: ['Administrator', 'Managing Director', 'Finance Manager', 'Stock Controller', 'Security Officer', 'Technician', 'Requester'],
  gate_pass_security: ['Administrator', 'Managing Director', 'Finance Manager', 'Stock Controller', 'Security Officer'],
  returns_discrepancies: ['Administrator', 'Managing Director', 'Finance Manager', 'Stock Controller', 'Security Officer', 'Technician', 'Requester'],
  installation_activation: ['Administrator', 'Managing Director', 'Finance Manager', 'Stock Controller', 'Security Officer', 'Technician'],
  outstanding_overdue: ['Administrator', 'Managing Director', 'Finance Manager', 'Stock Controller', 'Security Officer', 'Technician', 'Requester'],
  faulty_maintenance: ['Administrator', 'Managing Director', 'Finance Manager', 'Stock Controller', 'Technician'],
  employee_activity_audit: ['Administrator', 'Security Officer'],
};

const INTELLIGENCE_ROLES: TcemsRole[] = [
  'Administrator',
  'Managing Director',
  'Finance Manager',
  'Stock Controller',
];

export interface AuthenticatedPhase4Request extends Request {
  employee?: Employee;
  accessToken?: string;
  userClient?: SupabaseClient;
}

interface Phase4RouteDeps {
  requireActiveEmployee: (req: AuthenticatedPhase4Request, res: Response, next: NextFunction) => void;
}

function isMissingPhase4Schema(error: { code?: string; message?: string } | null | undefined): boolean {
  if (!error) return false;
  return (
    error.code === '42P01' ||
    error.code === '42883' ||
    error.code === 'PGRST205' ||
    Boolean(error.message?.includes('does not exist')) ||
    Boolean(error.message?.includes('Could not find the function'))
  );
}

function parseOptionalDate(raw: unknown): string | undefined {
  if (typeof raw !== 'string') return undefined;
  const trimmed = raw.trim();
  if (!trimmed) return undefined;
  return DATE_REGEX.test(trimmed) ? trimmed : undefined;
}

function parseOptionalUuid(raw: unknown): string | undefined {
  if (typeof raw !== 'string') return undefined;
  const trimmed = raw.trim();
  if (!trimmed || trimmed === 'ALL') return undefined;
  return UUID_REGEX.test(trimmed) ? trimmed : undefined;
}

function parseOptionalString(raw: unknown, maxLen = 80): string | undefined {
  if (typeof raw !== 'string') return undefined;
  const trimmed = raw.trim().slice(0, maxLen);
  return trimmed || undefined;
}

function parseReportFilters(query: Request['query'], forExport = false): ReportFilterState {
  const pageRaw = Number(query.page);
  const pageSizeRaw = Number(query.page_size);

  return {
    date_from: parseOptionalDate(query.date_from),
    date_to: parseOptionalDate(query.date_to),
    department_id: parseOptionalUuid(query.department_id),
    category_id: parseOptionalUuid(query.category_id),
    status: parseOptionalString(query.status, 48),
    tracking_mode: parseOptionalString(query.tracking_mode, 24),
    movement_type: parseOptionalString(query.movement_type, 48),
    purpose: parseOptionalString(query.purpose, 48),
    outcome: parseOptionalString(query.outcome, 48),
    role: parseOptionalString(query.role, 40),
    action: parseOptionalString(query.action, 64),
    event_type: parseOptionalString(query.event_type, 48),
    record_ref: parseOptionalString(query.record_ref, 48),
    search: parseOptionalString(query.search, 80),
    overdue_only: query.overdue_only === 'true' || query.overdue_only === '1',
    discrepancy_only: query.discrepancy_only === 'true' || query.discrepancy_only === '1',
    include_empty: query.include_empty === 'true' || query.include_empty === '1',
    sort_by: parseOptionalString(query.sort_by, 32) || 'default',
    sort_dir: query.sort_dir === 'asc' ? 'asc' : 'desc',
    page: forExport ? 1 : Number.isFinite(pageRaw) && pageRaw >= 1 ? Math.floor(pageRaw) : 1,
    page_size: forExport
      ? 5000
      : Number.isFinite(pageSizeRaw) && pageSizeRaw >= 1
        ? Math.min(Math.floor(pageSizeRaw), 200)
        : 25,
  };
}

function isReportKey(value: string): value is ReportKey {
  return (PHASE4_REPORT_KEYS as readonly string[]).includes(value);
}

export function registerPhase4Routes(app: Express, deps: Phase4RouteDeps) {
  const { requireActiveEmployee } = deps;

  // 1. Live Role-Scoped Management Dashboard
  app.get('/api/phase4/dashboard', requireActiveEmployee, async (req: AuthenticatedPhase4Request, res: Response) => {
    const dateFrom = parseOptionalDate(req.query.date_from) ?? null;
    const dateTo = parseOptionalDate(req.query.date_to) ?? null;
    const deptId = parseOptionalUuid(req.query.department_id) ?? null;

    if (dateFrom && dateTo && dateFrom > dateTo) {
      res.status(400).json({ error: 'Start date cannot be after end date.' });
      return;
    }

    const { data, error } = await req.userClient!.rpc('get_phase4_management_dashboard', {
      p_date_from: dateFrom,
      p_date_to: dateTo,
      p_department_id: deptId,
    });

    if (error) {
      if (isMissingPhase4Schema(error)) {
        res.json({ migrationRequired: true });
        return;
      }
      res.status(400).json({ error: error.message || 'Unable to load management dashboard analytics.' });
      return;
    }

    res.json({ ...(data as Record<string, unknown>), migrationRequired: false });
  });

  // 2. Management Intelligence Analytics
  app.get('/api/phase4/intelligence', requireActiveEmployee, async (req: AuthenticatedPhase4Request, res: Response) => {
    const actor = req.employee!;
    if (!INTELLIGENCE_ROLES.includes(actor.role)) {
      res.status(403).json({
        error: 'Management Intelligence is restricted to Administrator, Managing Director, Finance Manager, and Stock Controller roles.',
      });
      return;
    }

    const dateFrom = parseOptionalDate(req.query.date_from) ?? null;
    const dateTo = parseOptionalDate(req.query.date_to) ?? null;
    const deptId = parseOptionalUuid(req.query.department_id) ?? null;

    if (dateFrom && dateTo && dateFrom > dateTo) {
      res.status(400).json({ error: 'Start date cannot be after end date.' });
      return;
    }

    const { data, error } = await req.userClient!.rpc('get_phase4_management_intelligence', {
      p_date_from: dateFrom,
      p_date_to: dateTo,
      p_department_id: deptId,
    });

    if (error) {
      if (isMissingPhase4Schema(error)) {
        res.json({ migrationRequired: true });
        return;
      }
      res.status(400).json({ error: error.message || 'Unable to load management intelligence analytics.' });
      return;
    }

    res.json({ ...(data as Record<string, unknown>), migrationRequired: false });
  });

  // 3. Reports Centre Data Query (All 10 reports, server + DB RBAC enforced)
  app.get('/api/phase4/reports/:reportKey', requireActiveEmployee, async (req: AuthenticatedPhase4Request, res: Response) => {
    const reportKey = String(req.params.reportKey || '').trim();
    if (!isReportKey(reportKey)) {
      res.status(404).json({ error: 'Requested report definition does not exist.' });
      return;
    }

    const actor = req.employee!;
    if (!REPORT_ACCESS_BY_KEY[reportKey].includes(actor.role)) {
      res.status(403).json({
        error: `Permission denied: role ${actor.role} cannot access this report.`,
      });
      return;
    }

    const filters = parseReportFilters(req.query, false);
    if (filters.date_from && filters.date_to && filters.date_from > filters.date_to) {
      res.status(400).json({ error: 'Start date cannot be after end date.' });
      return;
    }

    const { data, error } = await req.userClient!.rpc('get_phase4_report_data', {
      p_report_key: reportKey,
      p_filters: filters,
    });

    if (error) {
      if (isMissingPhase4Schema(error)) {
        res.json({
          migrationRequired: true,
          report_key: reportKey,
          title: reportKey,
          generated_at: new Date().toISOString(),
          generated_by: {
            id: actor.id,
            employee_code: actor.employee_code,
            full_name: actor.full_name,
            role: actor.role,
          },
          pagination: { page: 1, page_size: 25, total_count: 0, total_pages: 1 },
          summary: {},
          rows: [],
        });
        return;
      }
      res.status(400).json({ error: error.message || 'Unable to generate report.' });
      return;
    }

    res.json({ ...(data as Record<string, unknown>), migrationRequired: false });
  });

  // 4. Reports Centre Export (.xlsx, .pdf, .csv) respecting exact permissions and active filters
  app.get('/api/phase4/reports/:reportKey/export', requireActiveEmployee, async (req: AuthenticatedPhase4Request, res: Response) => {
    const reportKey = String(req.params.reportKey || '').trim();
    const format = String(req.query.format || 'xlsx').trim().toLowerCase() as ReportExportFormat;

    if (!isReportKey(reportKey)) {
      res.status(404).json({ error: 'Requested report definition does not exist.' });
      return;
    }

    if (!['xlsx', 'pdf', 'csv'].includes(format)) {
      res.status(400).json({ error: 'Unsupported export format. Use xlsx, pdf, or csv.' });
      return;
    }

    const actor = req.employee!;
    if (!REPORT_ACCESS_BY_KEY[reportKey].includes(actor.role)) {
      res.status(403).json({
        error: `Permission denied: role ${actor.role} cannot export this report.`,
      });
      return;
    }

    const filters = parseReportFilters(req.query, true);
    if (filters.date_from && filters.date_to && filters.date_from > filters.date_to) {
      res.status(400).json({ error: 'Start date cannot be after end date.' });
      return;
    }

    const { data, error } = await req.userClient!.rpc('get_phase4_report_data', {
      p_report_key: reportKey,
      p_filters: filters,
    });

    if (error || !data) {
      if (isMissingPhase4Schema(error)) {
        res.status(503).json({ error: 'Run Migration 007 (007_reporting_and_analytics.sql) before exporting operational reports.' });
        return;
      }
      res.status(400).json({ error: error?.message || 'Unable to export report.' });
      return;
    }

    const reportPayload = data as Phase4ReportResponse;
    const branding = await fetchSystemBrandingSafe(req.userClient);
    const dateStamp = new Date().toISOString().slice(0, 10);
    const safeFilename = `tcems_${reportKey}_${dateStamp}.${format}`;

    try {
      if (format === 'csv') {
        const csvBuffer = generateReportCsv(reportPayload, filters, branding);
        res.setHeader('Content-Type', 'text/csv; charset=utf-8');
        res.setHeader('Content-Disposition', `attachment; filename="${safeFilename}"`);
        res.send(csvBuffer);
        return;
      }

      if (format === 'pdf') {
        const pdfBuffer = generateReportPdf(reportPayload, filters, branding);
        res.setHeader('Content-Type', 'application/pdf');
        res.setHeader('Content-Disposition', `attachment; filename="${safeFilename}"`);
        res.send(pdfBuffer);
        return;
      }

      const xlsxBuffer = await generateReportExcel(reportPayload, filters, branding);
      res.setHeader(
        'Content-Type',
        'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'
      );
      res.setHeader('Content-Disposition', `attachment; filename="${safeFilename}"`);
      res.send(xlsxBuffer);
    } catch (err) {
      res.status(500).json({
        error: err instanceof Error ? err.message : 'Unable to serialize report export.',
      });
    }
  });
}
