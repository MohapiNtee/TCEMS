import 'dotenv/config';
import path from 'node:path';
import { createHash, randomUUID } from 'node:crypto';
import express, { type NextFunction, type Request, type Response } from 'express';
import { createClient, type SupabaseClient } from '@supabase/supabase-js';
import { createServer as createViteServer } from 'vite';
import {
  EQUIPMENT_CONDITIONS,
  EQUIPMENT_STATUSES,
  EQUIPMENT_TRACKING_MODES,
  MANUAL_OPERATIONAL_STATUSES,
  TCEMS_ROLES,
  type AuditActionType,
  type Employee,
  type TcemsRole,
} from './src/types/tcems.ts';
import { generateImportTemplateBuffer, validateBulkInventoryRows } from './server/inventoryImport.ts';
import { registerPhase2bRoutes } from './server/phase2bRoutes.ts';
import { registerPhase3Routes } from './server/phase3Routes.ts';
import { registerPhase4Routes } from './server/phase4Routes.ts';
import { registerPhase5Routes } from './server/phase5Routes.ts';
import { registerNotificationRetryClient } from './server/notifications.ts';
import { startOverdueScheduler } from './server/overdueScheduler.ts';
import { clientIp, securityHeaders, trustedProxyAddresses } from './server/httpSecurity.ts';
import { enforcePersistentAuthLimit, recordSecurityAudit, internalFilePath } from './server/finalSecurity.ts';
import { validateDeployment } from './server/deploymentConfig.ts';

const PORT = Number(process.env.PORT) || 3000;
const UUID_REGEX = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const EMAIL_REGEX = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
const DATE_REGEX = /^\d{4}-\d{2}-\d{2}$/;

function sanitizeSearchTerm(raw: string): string {
  return raw.replace(/[.,()'"\\*%_]/g, '').replace(/\s+/g, ' ').trim();
}

const INVENTORY_CONFIG_ROLES: TcemsRole[] = ['Stock Controller', 'Administrator'];
const INVENTORY_WRITE_ROLES: TcemsRole[] = ['Stock Controller'];
const INVENTORY_OVERSIGHT_ROLES: TcemsRole[] = [
  'Stock Controller',
  'Administrator',
  'Finance Manager',
  'Managing Director',
];
const PASSPORT_READER_ROLES: TcemsRole[] = [
  ...INVENTORY_OVERSIGHT_ROLES,
  'Technician',
  'Security Officer',
];

interface AuthenticatedRequest extends Request {
  employee?: Employee;
  accessToken?: string;
  userClient?: SupabaseClient;
}

function getSupabaseEnv() {
  const url = (process.env.SUPABASE_URL || process.env.VITE_SUPABASE_URL || '').trim();
  const anonKey = (
    process.env.SUPABASE_ANON_KEY ||
    process.env.VITE_SUPABASE_ANON_KEY ||
    process.env.SUPABASE_PUBLISHABLE_KEY ||
    process.env.VITE_SUPABASE_PUBLISHABLE_KEY ||
    ''
  ).trim();
  const serviceRoleKey = (process.env.SUPABASE_SERVICE_ROLE_KEY || '').trim();

  const missingKeys: string[] = [];
  if (!url) missingKeys.push('SUPABASE_URL');
  if (!anonKey) missingKeys.push('SUPABASE_ANON_KEY');

  return {
    url,
    anonKey,
    serviceRoleKey,
    configured: missingKeys.length === 0,
    privilegedConfigured: missingKeys.length === 0 && Boolean(serviceRoleKey),
    missingKeys,
  };
}

let cachedClients: {
  url: string;
  anonKey: string;
  serviceRoleKey: string;
  anonClient: SupabaseClient;
  adminClient: SupabaseClient | null;
} | null = null;

function getSupabaseClients() {
  const env = getSupabaseEnv();
  if (!env.configured) return null;

  if (
    cachedClients &&
    cachedClients.url === env.url &&
    cachedClients.anonKey === env.anonKey &&
    cachedClients.serviceRoleKey === env.serviceRoleKey
  ) {
    return cachedClients;
  }

  const anonClient = createClient(env.url, env.anonKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });

  const adminClient = env.serviceRoleKey
    ? createClient(env.url, env.serviceRoleKey, {
        auth: { autoRefreshToken: false, persistSession: false },
      })
    : null;

  cachedClients = {
    url: env.url,
    anonKey: env.anonKey,
    serviceRoleKey: env.serviceRoleKey,
    anonClient,
    adminClient,
  };

  return cachedClients;
}

function createUserClient(url: string, anonKey: string, token: string): SupabaseClient {
  return createClient(url, anonKey, {
    global: {
      headers: {
        Authorization: `Bearer ${token}`,
      },
    },
    auth: { autoRefreshToken: false, persistSession: false },
  });
}

const getClientIp = clientIp;

async function writeAuditLog(
  adminClient: SupabaseClient,
  payload: {
    actor_id: string | null;
    actor_email: string;
    actor_role: string;
    target_employee_id?: string | null;
    target_email?: string | null;
    target_department_id?: string | null;
    action: AuditActionType;
    summary: string;
    previous_values?: Record<string, unknown> | null;
    new_values?: Record<string, unknown> | null;
    ip_address?: string;
  }
) {
  await recordSecurityAudit(payload.action, () => adminClient.from('audit_logs').insert({
    actor_id: payload.actor_id,
    actor_email: payload.actor_email,
    actor_role: payload.actor_role,
    target_employee_id: payload.target_employee_id ?? null,
    target_email: payload.target_email ?? null,
    target_department_id: payload.target_department_id ?? null,
    action: payload.action,
    summary: payload.summary,
    previous_values: payload.previous_values ?? null,
    new_values: payload.new_values ?? null,
    ip_address: payload.ip_address ?? null,
  }).abortSignal(AbortSignal.timeout(8000)));
}

async function requireActiveEmployee(req: AuthenticatedRequest, res: Response, next: NextFunction) {
  const clients = getSupabaseClients();
  if (!clients) {
    res.status(503).json({
      error: 'Supabase URL and publishable key are not configured yet.',
      code: 'SUPABASE_NOT_CONFIGURED',
    });
    return;
  }

  const authHeader = req.headers.authorization;
  if (!authHeader || !authHeader.startsWith('Bearer ')) {
    res.status(401).json({ error: 'Authentication required.' });
    return;
  }

  const token = authHeader.slice('Bearer '.length).trim();
  if (!token) {
    res.status(401).json({ error: 'Authentication token is missing.' });
    return;
  }

  const { data: userData, error: userError } = await clients.anonClient.auth.getUser(token);
  if (userError || !userData.user) {
    res.status(401).json({ error: 'Invalid or expired session. Please sign in again.' });
    return;
  }

  const userClient = createUserClient(clients.url, clients.anonKey, token);
  const lookupClient = clients.adminClient ?? userClient;

  const { data: employee, error: empError } = await lookupClient
    .from('employees')
    .select('*, department:departments(*)')
    .eq('id', userData.user.id)
    .maybeSingle();

  if (empError || !employee) {
    res.status(403).json({
      error: clients.adminClient
        ? 'No T-Connect employee profile is linked to this account. Contact an Administrator.'
        : 'Access unavailable: no active T-Connect employee profile found for this account.',
      code: 'PROFILE_NOT_FOUND',
    });
    return;
  }

  if (employee.status !== 'active') {
    if (clients.adminClient) {
      try { await writeAuditLog(clients.adminClient, {
        actor_id: employee.id,
        actor_email: employee.email,
        actor_role: employee.role,
        target_employee_id: employee.id,
        target_email: employee.email,
        action: 'LOGIN_BLOCKED_DEACTIVATED',
        summary: `Blocked API/session access attempt for deactivated account ${employee.email}.`,
        ip_address: clientIp(req),
      }); } catch {
        // Deny access even when the audit store is unavailable.
        console.error('TCEMS_DEACTIVATED_ACCESS_AUDIT_FAILED');
      }
    }

    res.status(403).json({
      error: 'This account has been deactivated. Contact your T-Connect Administrator.',
      code: 'ACCOUNT_DEACTIVATED',
    });
    return;
  }

  req.employee = employee as Employee;
  req.accessToken = token;
  req.userClient = userClient;
  next();
}

function requirePrivilegedServiceRole(_req: AuthenticatedRequest, res: Response, next: NextFunction) {
  const clients = getSupabaseClients();
  if (!clients?.adminClient) {
    res.status(503).json({
      error: 'Privileged account-management operations are disabled until SUPABASE_SERVICE_ROLE_KEY is configured on the server.',
      code: 'SERVICE_ROLE_REQUIRED',
    });
    return;
  }
  next();
}

function requireRole(allowedRoles: TcemsRole[]) {
  return (req: AuthenticatedRequest, res: Response, next: NextFunction) => {
    if (!req.employee) {
      res.status(401).json({ error: 'Authentication required.' });
      return;
    }
    if (!allowedRoles.includes(req.employee.role)) {
      res.status(403).json({
        error: `Access denied. Required role: ${allowedRoles.join(' or ')}.`,
      });
      return;
    }
    next();
  };
}

function isValidRole(role: unknown): role is TcemsRole {
  return typeof role === 'string' && (TCEMS_ROLES as readonly string[]).includes(role);
}

async function startServer() {
  const app = express();
  const production = process.env.NODE_ENV === 'production';
  const host = validateDeployment(process.env, getSupabaseEnv(), production);
  if (production) {
    const admin = getSupabaseClients()?.adminClient;
    if (!admin) throw new Error('Server database credentials required');
    const { data, error } = await admin.rpc('auth_security_ready_phase7').abortSignal(AbortSignal.timeout(8000));
    if (error || data !== true) throw new Error('Security database readiness failed; verify migration 014 and server credentials');
  }
  app.disable('x-powered-by');
  app.set('trust proxy', trustedProxyAddresses(process.env.TCEMS_TRUSTED_PROXY_IPS));
  app.use(securityHeaders(production, getSupabaseEnv().url));
  app.use((req, res, next) => {
    if (internalFilePath(req.originalUrl)) {
      res.setHeader('Cache-Control', 'no-store');
      res.status(404).json({ error: 'Not found.' });
      return;
    }
    next();
  });
  app.use(express.json({ limit: '5mb' }));

  registerNotificationRetryClient(getSupabaseClients()?.adminClient ?? null);

  // Health check
  app.get('/api/health', (_req, res) => {
    res.json({ ok: true, service: 'tcems-operations' });
  });

  // Public Supabase runtime config check (never exposes service_role key)
  app.get('/api/system/public-config', async (_req, res) => {
    const env = getSupabaseEnv();
    res.json({
      configured: env.configured,
      privilegedConfigured: env.privilegedConfigured,
      missingKeys: env.missingKeys,
      supabaseUrl: env.configured ? env.url : null,
      supabaseAnonKey: env.configured ? env.anonKey : null,
      hasAnyAdmin: null,
    });
  });

  // Migration SQL is an offline administrator artifact, never a web resource.
  app.all('/api/system/migration-sql', (_req, res) => {
    res.status(404).json({ error: 'Not found.' });
  });

  // Password sign-in admission. Supabase native Auth limits remain independent.
  app.post('/api/auth/login', async (req: Request, res: Response) => {
    res.setHeader('Cache-Control', 'no-store');
    const email = typeof req.body?.email === 'string' ? req.body.email.trim().toLowerCase() : '';
    const password = typeof req.body?.password === 'string' ? req.body.password : '';
    const generic = 'Unable to sign in. Check your credentials or try again later.';
    const unavailable = () => res.status(503).json({ error: 'Service temporarily unavailable. Please try again later or contact your system administrator.' });
    const blocked = (seconds: number) => {
      res.setHeader('Retry-After', String(seconds));
      return res.status(429).json({ retrySeconds: seconds });
    };
    if (!EMAIL_REGEX.test(email) || email.length > 254 || !password || password.length > 4096) { res.status(400).json({ error: generic }); return; }
    const clients = getSupabaseClients();
    if (!clients?.adminClient) { unavailable(); return; }
    const admin = clients.adminClient;
    const hash = (v: string) => createHash('sha256').update(v).digest('hex');
    const subject = hash(email), lease = randomUUID();
    try {
      const admission = await admin.rpc('begin_login_phase16', { p_subject: subject, p_ip: hash(clientIp(req)), p_lease: lease }).abortSignal(AbortSignal.timeout(8000));
      if (admission.error || !Number.isInteger(admission.data) || admission.data < -1 || admission.data > 900) throw new Error('Admission failed');
      if (admission.data === -1) { res.status(409).json({ error: 'A sign-in attempt is in progress. Please try again shortly.' }); return; }
      if (admission.data > 0) { blocked(admission.data); return; }
      // Never use the shared server client for password sign-in: it would retain user state.
      const auth = createClient(clients.url, clients.anonKey, {
        auth: { autoRefreshToken: false, persistSession: false, detectSessionInUrl: false },
        global: { fetch: (input, init) => fetch(input, { ...init, signal: AbortSignal.timeout(10000) }) },
      });
      let session = null;
      let result = 'unavailable';
      let providerLimited = false;
      try {
        const response = await auth.auth.signInWithPassword({ email, password });
        session = response.data.session;
        if (!response.error && session) result = 'success';
        else if (response.error?.code === 'invalid_credentials') result = 'failure';
        else if (response.error?.status === 429) providerLimited = true;
        else if (response.error?.status && response.error.status >= 400 && response.error.status < 500) result = 'failure';
      } catch { /* unavailable; do not expose provider details */ }
      const finish = await admin.rpc('finish_login_phase16', { p_subject: subject, p_lease: lease, p_result: result }).abortSignal(AbortSignal.timeout(8000));
      if (finish.error || !Number.isInteger(finish.data) || finish.data < 0 || finish.data > 900) throw new Error('Completion failed');
      if (finish.data > 0) { blocked(finish.data); return; }
      if (result === 'success' && session) { res.json({ access_token: session.access_token, refresh_token: session.refresh_token }); return; }
      if (providerLimited) { res.status(429).json({ error: 'Too many sign-in attempts. Please try again later.' }); return; }
      if (result === 'failure') { res.status(401).json({ error: generic }); return; }
      unavailable();
    } catch { unavailable(); }
  });

  // Current authenticated active employee session
  app.get('/api/auth/me', requireActiveEmployee, async (req: AuthenticatedRequest, res: Response) => {
    const clients = getSupabaseClients()!;
    const dbClient = clients.adminClient ?? req.userClient!;
    const employee = req.employee!;

    await dbClient
      .from('employees')
      .update({ last_sign_in_at: new Date().toISOString() })
      .eq('id', employee.id);

    res.json({
      employee,
      permissions: {
        canRegisterEmployees: employee.role === 'Administrator' && Boolean(clients.adminClient),
        canManageDepartments: employee.role === 'Administrator',
        canManageAccountStatus: employee.role === 'Administrator' && Boolean(clients.adminClient),
        canViewAuditLogs: employee.role === 'Administrator' || employee.role === 'Security Officer',
        canViewAllEmployees:
          employee.role === 'Administrator' ||
          employee.role === 'Managing Director' ||
          employee.role === 'Security Officer',
        canRequestEquipment: true,
        canManageInventoryConfig: INVENTORY_CONFIG_ROLES.includes(employee.role),
        canManageInventoryStock: INVENTORY_WRITE_ROLES.includes(employee.role),
        canViewInventoryOversight: INVENTORY_OVERSIGHT_ROLES.includes(employee.role),
      },
    });
  });

  // Admission and audit for the UI recovery request. Never look up account existence.
  // The browser still calls Supabase Auth; its own limits must also be configured.
  app.post('/api/auth/audit-password-reset', async (req: Request, res: Response) => {
    const email = typeof req.body?.email === 'string' ? req.body.email.trim().toLowerCase() : '';
    if (!email || email.length > 254 || !EMAIL_REGEX.test(email)) {
      res.status(400).json({ error: 'Please enter a valid corporate email address.' });
      return;
    }
    const clients = getSupabaseClients();
    if (!await enforcePersistentAuthLimit(clients?.adminClient ?? null, req, res, 'recovery', email)) return;
    if (!clients?.adminClient) { res.status(503).json({ error: 'Password recovery is temporarily unavailable.' }); return; }
    try {
      await writeAuditLog(clients.adminClient, {
        actor_id: null, actor_email: 'anonymous', actor_role: 'Anonymous',
        target_email: email, action: 'PASSWORD_RESET_REQUESTED',
        summary: 'Unauthenticated recovery request admitted; delivery and account existence not verified.',
        ip_address: clientIp(req),
      });
      res.json({ ok: true });
    } catch {
      res.status(503).json({ error: 'Password recovery is temporarily unavailable.' });
    }
  });

  // An authenticated client report is not proof that Auth changed a password.
  app.post('/api/auth/audit-password-updated', requireActiveEmployee, async (req: AuthenticatedRequest, res: Response) => {
    const clients = getSupabaseClients();
    const actor = req.employee!;
    if (!await enforcePersistentAuthLimit(clients?.adminClient ?? null, req, res, 'password-report', actor.id)) return;
    if (!clients?.adminClient) { res.status(503).json({ error: 'Security audit temporarily unavailable.' }); return; }
    try {
      await writeAuditLog(clients.adminClient, {
        actor_id: actor.id, actor_email: actor.email, actor_role: actor.role,
        target_employee_id: actor.id, target_email: actor.email, action: 'PASSWORD_UPDATED',
        summary: 'Authenticated employee reported a password update; verify against Supabase Auth logs.',
        ip_address: clientIp(req),
      });
      res.json({ ok: true });
    } catch {
      res.status(503).json({ error: 'Security audit temporarily unavailable.' });
    }
  });

  // Role-based dashboard summary (real database counts via RLS-scoped userClient or adminClient)
  app.get('/api/dashboard/summary', requireActiveEmployee, async (req: AuthenticatedRequest, res: Response) => {
    if (req.employee!.role === 'Requester') {
      res.status(403).json({ error: 'You do not have permission to access this resource.' });
      return;
    }
    const clients = getSupabaseClients()!;
    const dbClient = clients.adminClient ?? req.userClient!;
    const actor = req.employee!;
    const isOversight =
      actor.role === 'Administrator' ||
      actor.role === 'Managing Director' ||
      actor.role === 'Security Officer';

    const employeeSourceTable = isOversight ? 'employees' : 'employee_directory';
    const [{ data: employeesData, error: empErr }, { data: departmentsData, error: deptErr }] = await Promise.all([
      dbClient.from(employeeSourceTable).select('id, role, status, department_id'),
      dbClient.from('departments').select('id, code, name, can_request_equipment, is_active').order('name'),
    ]);

    if (empErr || deptErr) {
      res.status(500).json({ error: 'Failed to load organizational metrics.' });
      return;
    }

    const employees = employeesData || [];
    const departments = departmentsData || [];

    const visibleEmployees =
      actor.role === 'Administrator' || actor.role === 'Managing Director' || actor.role === 'Security Officer'
        ? employees
        : employees.filter((e) => e.status === 'active');

    const roleCounts = new Map<TcemsRole, number>();
    for (const r of TCEMS_ROLES) roleCounts.set(r, 0);
    for (const emp of visibleEmployees) {
      if (isValidRole(emp.role)) {
        roleCounts.set(emp.role, (roleCounts.get(emp.role) ?? 0) + 1);
      }
    }

    const deptCounts = new Map<string, number>();
    for (const emp of visibleEmployees) {
      deptCounts.set(emp.department_id, (deptCounts.get(emp.department_id) ?? 0) + 1);
    }

    let recentAuditLogs: unknown[] = [];
    if (actor.role === 'Administrator' || actor.role === 'Security Officer') {
      const { data: logs } = await dbClient
        .from('audit_logs')
        .select('*')
        .order('created_at', { ascending: false })
        .limit(8);
      recentAuditLogs = logs || [];
    }

    res.json({
      totalEmployees: visibleEmployees.length,
      activeEmployees: employees.filter((e) => e.status === 'active').length,
      deactivatedEmployees:
        actor.role === 'Administrator' || actor.role === 'Managing Director' || actor.role === 'Security Officer'
          ? employees.filter((e) => e.status === 'deactivated').length
          : 0,
      totalDepartments: departments.length,
      activeDepartments: departments.filter((d) => d.is_active).length,
      requestEligibleDepartments: departments.filter((d) => d.is_active && d.can_request_equipment).length,
      roleBreakdown: TCEMS_ROLES.map((role) => ({ role, count: roleCounts.get(role) ?? 0 })),
      departmentBreakdown: departments.map((dept) => ({
        id: dept.id,
        code: dept.code,
        name: dept.name,
        count: deptCounts.get(dept.id) ?? 0,
        can_request_equipment: dept.can_request_equipment,
        is_active: dept.is_active,
      })),
      recentAuditLogs,
    });
  });

  // List departments
  app.get('/api/departments', requireActiveEmployee, async (req: AuthenticatedRequest, res: Response) => {
    if (req.employee!.role === 'Requester') {
      res.status(403).json({ error: 'You do not have permission to access this resource.' });
      return;
    }
    const clients = getSupabaseClients()!;
    const dbClient = clients.adminClient ?? req.userClient!;
    const actor = req.employee!;
    const isOversight =
      actor.role === 'Administrator' ||
      actor.role === 'Managing Director' ||
      actor.role === 'Security Officer';

    const employeeSourceTable = isOversight ? 'employees' : 'employee_directory';
    const [{ data: departments, error: deptErr }, { data: employees, error: empErr }] = await Promise.all([
      dbClient.from('departments').select('*').order('name', { ascending: true }),
      dbClient.from(employeeSourceTable).select('department_id, status'),
    ]);

    if (deptErr || empErr) {
      res.status(500).json({ error: 'Unable to load departments.' });
      return;
    }

    const activeCounts = new Map<string, number>();
    const assignedCounts = new Map<string, number>();
    for (const emp of employees || []) {
      assignedCounts.set(emp.department_id, (assignedCounts.get(emp.department_id) ?? 0) + 1);
      if (emp.status === 'active') {
        activeCounts.set(emp.department_id, (activeCounts.get(emp.department_id) ?? 0) + 1);
      }
    }

    res.json({
      departments: (departments || []).map((d) => ({
        ...d,
        employee_count: activeCounts.get(d.id) ?? 0,
        assigned_employee_count: assignedCounts.get(d.id) ?? 0,
      })),
    });
  });

  // Create department (Administrator only; executed via userClient so DB trigger logs actor automatically)
  app.post(
    '/api/departments',
    requireActiveEmployee,
    requireRole(['Administrator']),
    async (req: AuthenticatedRequest, res: Response) => {
      const userClient = req.userClient!;

      const code = typeof req.body?.code === 'string' ? req.body.code.trim().toUpperCase() : '';
      const name = typeof req.body?.name === 'string' ? req.body.name.trim() : '';
      const costCenter = typeof req.body?.cost_center === 'string' ? req.body.cost_center.trim().toUpperCase() : '';
      const description = typeof req.body?.description === 'string' ? req.body.description.trim() : '';

      if (!code || code.length < 2 || code.length > 16) {
        res.status(400).json({ error: 'Department code must be 2 to 16 characters.' });
        return;
      }
      if (!name || name.length < 2 || name.length > 80) {
        res.status(400).json({ error: 'Department name must be 2 to 80 characters.' });
        return;
      }
      if (!costCenter || costCenter.length < 2 || costCenter.length > 24) {
        res.status(400).json({ error: 'Cost center is required (2 to 24 characters).' });
        return;
      }

      const { data: created, error } = await userClient
        .from('departments')
        .insert({
          code,
          name,
          cost_center: costCenter,
          description,
          can_request_equipment: true,
          is_active: true,
        })
        .select('*')
        .single();

      if (error || !created) {
        res.status(400).json({ error: error?.message || 'Could not create department.' });
        return;
      }

      res.status(201).json({ department: { ...created, employee_count: 0, assigned_employee_count: 0 } });
    }
  );

  // Update department (Administrator only; executed via userClient so DB trigger logs actor automatically)
  app.patch(
    '/api/departments/:id',
    requireActiveEmployee,
    requireRole(['Administrator']),
    async (req: AuthenticatedRequest, res: Response) => {
      const userClient = req.userClient!;
      const id = String(req.params.id || '');
      if (!UUID_REGEX.test(id)) {
        res.status(400).json({ error: 'Invalid department identifier.' });
        return;
      }

      const { data: existing, error: fetchErr } = await userClient
        .from('departments')
        .select('*')
        .eq('id', id)
        .maybeSingle();

      if (fetchErr || !existing) {
        res.status(404).json({ error: 'Department not found.' });
        return;
      }

      const updates: Record<string, unknown> = { can_request_equipment: true };
      if (typeof req.body?.name === 'string' && req.body.name.trim().length >= 2) {
        updates.name = req.body.name.trim().slice(0, 80);
      }
      if (typeof req.body?.code === 'string' && req.body.code.trim().length >= 2) {
        updates.code = req.body.code.trim().toUpperCase().slice(0, 16);
      }
      if (typeof req.body?.cost_center === 'string' && req.body.cost_center.trim().length >= 2) {
        updates.cost_center = req.body.cost_center.trim().toUpperCase().slice(0, 24);
      }
      if (typeof req.body?.description === 'string') {
        updates.description = req.body.description.trim().slice(0, 300);
      }
      if (typeof req.body?.is_active === 'boolean') {
        if (existing.is_active && req.body.is_active === false) {
          const { count: assignedCount, error: countErr } = await userClient
            .from('employees')
            .select('id', { count: 'exact', head: true })
            .eq('department_id', id);

          if (countErr) {
            res.status(500).json({ error: 'Unable to verify assigned employees before deactivation.' });
            return;
          }
          if ((assignedCount ?? 0) > 0) {
            res.status(409).json({
              error: `Cannot deactivate department "${existing.name}" because ${assignedCount} assigned employee${assignedCount === 1 ? ' is' : 's are'} still linked to it. Reassign all employees first.`,
            });
            return;
          }
        }
        updates.is_active = req.body.is_active;
      }

      const { data: updated, error: updateErr } = await userClient
        .from('departments')
        .update(updates)
        .eq('id', id)
        .select('*')
        .single();

      if (updateErr || !updated) {
        res.status(400).json({ error: updateErr?.message || 'Unable to update department.' });
        return;
      }

      res.json({ department: updated });
    }
  );

  // Deactivate or reactivate department (Administrator only; enforces zero assigned employees & audit logging)
  app.post(
    '/api/departments/:id/status',
    requireActiveEmployee,
    requireRole(['Administrator']),
    async (req: AuthenticatedRequest, res: Response) => {
      const userClient = req.userClient!;
      const id = String(req.params.id || '');
      const nextIsActive = req.body?.is_active;

      if (!UUID_REGEX.test(id)) {
        res.status(400).json({ error: 'Invalid department identifier.' });
        return;
      }
      if (typeof nextIsActive !== 'boolean') {
        res.status(400).json({ error: 'is_active must be a boolean value.' });
        return;
      }

      const { data: existing, error: fetchErr } = await userClient
        .from('departments')
        .select('*')
        .eq('id', id)
        .maybeSingle();

      if (fetchErr || !existing) {
        res.status(404).json({ error: 'Department not found.' });
        return;
      }

      if (existing.is_active === nextIsActive) {
        res.json({ department: existing });
        return;
      }

      if (existing.is_active && nextIsActive === false) {
        const { count: assignedCount, error: countErr } = await userClient
          .from('employees')
          .select('id', { count: 'exact', head: true })
          .eq('department_id', id);

        if (countErr) {
          res.status(500).json({ error: 'Unable to verify assigned employees before deactivation.' });
          return;
        }
        if ((assignedCount ?? 0) > 0) {
          res.status(409).json({
            error: `Cannot deactivate department "${existing.name}" because ${assignedCount} assigned employee${assignedCount === 1 ? ' is' : 's are'} still linked to it. Reassign all employees first.`,
          });
          return;
        }
      }

      const { data: updated, error: updateErr } = await userClient
        .from('departments')
        .update({ is_active: nextIsActive, can_request_equipment: true })
        .eq('id', id)
        .select('*')
        .single();

      if (updateErr || !updated) {
        res.status(400).json({ error: updateErr?.message || 'Unable to update department status.' });
        return;
      }

      res.json({ department: updated });
    }
  );

  // List employees (strictly scoped by least-privilege role rules)
  app.get('/api/employees', requireActiveEmployee, async (req: AuthenticatedRequest, res: Response) => {
    if (req.employee!.role === 'Requester') {
      res.status(403).json({ error: 'You do not have permission to access this resource.' });
      return;
    }
    const clients = getSupabaseClients()!;
    const dbClient = clients.adminClient ?? req.userClient!;
    const actor = req.employee!;

    const isOversight =
      actor.role === 'Administrator' ||
      actor.role === 'Managing Director' ||
      actor.role === 'Security Officer';

    if (isOversight) {
      const { data, error } = await dbClient
        .from('employees')
        .select('*, department:departments(*)')
        .order('created_at', { ascending: false });

      if (error) {
        res.status(500).json({ error: 'Unable to fetch employee directory.' });
        return;
      }
      res.json({ employees: data || [] });
      return;
    }

    // Least-privilege directory for standard roles: non-sensitive peer columns only
    const [{ data: directoryRows, error: dirErr }, { data: departmentsData, error: deptErr }] = await Promise.all([
      req.userClient!.from('employee_directory').select('*').order('full_name', { ascending: true }),
      req.userClient!.from('departments').select('*'),
    ]);

    if (dirErr || deptErr) {
      res.status(500).json({ error: 'Unable to fetch employee directory.' });
      return;
    }

    const deptById = new Map((departmentsData || []).map((d) => [d.id, d]));
    const sanitized = (directoryRows || []).map((row) => ({
      ...row,
      email: row.id === actor.id ? actor.email : '',
      phone: null,
      created_by: null,
      deactivated_at: null,
      deactivated_by: null,
      last_sign_in_at: row.id === actor.id ? actor.last_sign_in_at : null,
      created_at: '',
      updated_at: '',
      department: deptById.get(row.department_id) || null,
    }));

    res.json({ employees: sanitized });
  });

  // Administrator-controlled employee registration (requires SUPABASE_SERVICE_ROLE_KEY)
  app.post(
    '/api/employees',
    requireActiveEmployee,
    requireRole(['Administrator']),
    requirePrivilegedServiceRole,
    async (req: AuthenticatedRequest, res: Response) => {
      const adminClient = getSupabaseClients()!.adminClient!;
      const actor = req.employee!;

      const fullName = typeof req.body?.full_name === 'string' ? req.body.full_name.trim() : '';
      const email = typeof req.body?.email === 'string' ? req.body.email.trim().toLowerCase() : '';
      const employeeCode = typeof req.body?.employee_code === 'string' ? req.body.employee_code.trim().toUpperCase() : '';
      const jobTitle = typeof req.body?.job_title === 'string' ? req.body.job_title.trim() : '';
      const role = req.body?.role;
      const departmentId = typeof req.body?.department_id === 'string' ? req.body.department_id.trim() : '';
      const phone = typeof req.body?.phone === 'string' ? req.body.phone.trim() : '';
      const provisionMode = req.body?.provision_mode === 'invite' ? 'invite' : 'password';
      const initialPassword = typeof req.body?.initial_password === 'string' ? req.body.initial_password : '';

      if (!fullName || fullName.length < 2 || fullName.length > 100) {
        res.status(400).json({ error: 'Full name must be between 2 and 100 characters.' });
        return;
      }
      if (!EMAIL_REGEX.test(email)) {
        res.status(400).json({ error: 'Valid corporate email address is required.' });
        return;
      }
      if (!employeeCode || employeeCode.length < 3 || employeeCode.length > 24) {
        res.status(400).json({ error: 'Employee code must be between 3 and 24 characters.' });
        return;
      }
      if (!jobTitle || jobTitle.length < 2 || jobTitle.length > 80) {
        res.status(400).json({ error: 'Job title is required.' });
        return;
      }
      if (!isValidRole(role)) {
        res.status(400).json({ error: 'Invalid TCEMS role selected.' });
        return;
      }
      if (!UUID_REGEX.test(departmentId)) {
        res.status(400).json({ error: 'Valid department assignment is required.' });
        return;
      }
      if (provisionMode === 'password' && initialPassword.length < 12) {
        res.status(400).json({ error: 'Initial password must be at least 12 characters.' });
        return;
      }

      // Verify department exists and is active
      const { data: department, error: deptError } = await adminClient
        .from('departments')
        .select('id, name, code, is_active')
        .eq('id', departmentId)
        .maybeSingle();

      if (deptError || !department) {
        res.status(400).json({ error: 'Selected department does not exist.' });
        return;
      }
      if (!department.is_active) {
        res.status(400).json({ error: `Department "${department.name}" is inactive. Select an active department.` });
        return;
      }

      // Create Supabase Auth user via Admin API
      let createdAuthUserId = '';
      if (provisionMode === 'invite') {
        const redirectTo = process.env.APP_URL || undefined;
        const { data: inviteData, error: inviteError } = await adminClient.auth.admin.inviteUserByEmail(email, {
          redirectTo,
          data: { full_name: fullName },
        });
        if (inviteError || !inviteData.user) {
          res.status(400).json({ error: inviteError?.message || 'Failed to invite user via Supabase Auth.' });
          return;
        }
        createdAuthUserId = inviteData.user.id;
      } else {
        const { data: userData, error: createError } = await adminClient.auth.admin.createUser({
          email,
          password: initialPassword,
          email_confirm: true,
          user_metadata: { full_name: fullName },
        });
        if (createError || !userData.user) {
          res.status(400).json({ error: createError?.message || 'Failed to provision Supabase Auth account.' });
          return;
        }
        createdAuthUserId = userData.user.id;
      }

      const userClient = req.userClient!;
      const { data: createdEmployee, error: insertError } = await userClient
        .from('employees')
        .insert({
          id: createdAuthUserId,
          employee_code: employeeCode,
          email,
          full_name: fullName,
          job_title: jobTitle,
          role,
          department_id: department.id,
          status: 'active',
          phone,
          created_by: actor.id,
        })
        .select('*, department:departments(*)')
        .single();

      if (insertError || !createdEmployee) {
        await adminClient.auth.admin.deleteUser(createdAuthUserId);
        res.status(400).json({ error: insertError?.message || 'Failed to create employee record.' });
        return;
      }

      res.status(201).json({ employee: createdEmployee });
    }
  );

  // Update employee profile, role, or department (Administrator only; DB trigger records audit trail)
  app.patch(
    '/api/employees/:id',
    requireActiveEmployee,
    requireRole(['Administrator']),
    requirePrivilegedServiceRole,
    async (req: AuthenticatedRequest, res: Response) => {
      const userClient = req.userClient!;
      const targetId = String(req.params.id || '');
      if (!UUID_REGEX.test(targetId)) {
        res.status(400).json({ error: 'Invalid employee identifier.' });
        return;
      }

      const { data: existing, error: fetchErr } = await userClient
        .from('employees')
        .select('*, department:departments(*)')
        .eq('id', targetId)
        .maybeSingle();

      if (fetchErr || !existing) {
        res.status(404).json({ error: 'Employee record not found.' });
        return;
      }

      const updates: Record<string, unknown> = {};
      if (typeof req.body?.full_name === 'string' && req.body.full_name.trim().length >= 2) {
        updates.full_name = req.body.full_name.trim().slice(0, 100);
      }
      if (typeof req.body?.job_title === 'string' && req.body.job_title.trim().length >= 2) {
        updates.job_title = req.body.job_title.trim().slice(0, 80);
      }
      if (typeof req.body?.phone === 'string') {
        updates.phone = req.body.phone.trim().slice(0, 32);
      }

      if (typeof req.body?.department_id === 'string' && req.body.department_id !== existing.department_id) {
        if (!UUID_REGEX.test(req.body.department_id)) {
          res.status(400).json({ error: 'Invalid department identifier.' });
          return;
        }
        const { data: dept } = await userClient
          .from('departments')
          .select('id, name, is_active')
          .eq('id', req.body.department_id)
          .maybeSingle();
        if (!dept) {
          res.status(400).json({ error: 'Selected department does not exist.' });
          return;
        }
        if (!dept.is_active) {
          res.status(400).json({ error: `Department "${dept.name}" is inactive. Select an active department.` });
          return;
        }
        updates.department_id = dept.id;
      }

      if (req.body?.role !== undefined && req.body.role !== existing.role) {
        if (!isValidRole(req.body.role)) {
          res.status(400).json({ error: 'Invalid TCEMS role specified.' });
          return;
        }
        if (existing.role === 'Administrator' && req.body.role !== 'Administrator') {
          const { count } = await userClient
            .from('employees')
            .select('id', { count: 'exact', head: true })
            .eq('role', 'Administrator')
            .eq('status', 'active');
          if ((count ?? 0) <= 1 && existing.status === 'active') {
            res.status(400).json({ error: 'Cannot demote the last active Administrator account.' });
            return;
          }
        }
        updates.role = req.body.role;
      }

      if (Object.keys(updates).length === 0) {
        res.json({ employee: existing });
        return;
      }

      const { data: updated, error: updateErr } = await userClient
        .from('employees')
        .update(updates)
        .eq('id', targetId)
        .select('*, department:departments(*)')
        .single();

      if (updateErr || !updated) {
        res.status(400).json({ error: updateErr?.message || 'Failed to update employee.' });
        return;
      }

      res.json({ employee: updated });
    }
  );

  // Activate or deactivate employee account (Administrator only; DB trigger records audit trail)
  app.post(
    '/api/employees/:id/status',
    requireActiveEmployee,
    requireRole(['Administrator']),
    requirePrivilegedServiceRole,
    async (req: AuthenticatedRequest, res: Response) => {
      const adminClient = getSupabaseClients()!.adminClient!;
      const userClient = req.userClient!;
      const actor = req.employee!;
      const targetId = String(req.params.id || '');
      const nextStatus = req.body?.status;

      if (!UUID_REGEX.test(targetId)) {
        res.status(400).json({ error: 'Invalid employee identifier.' });
        return;
      }
      if (nextStatus !== 'active' && nextStatus !== 'deactivated') {
        res.status(400).json({ error: 'Status must be active or deactivated.' });
        return;
      }
      if (targetId === actor.id && nextStatus === 'deactivated') {
        res.status(400).json({ error: 'Administrators cannot deactivate their own active session.' });
        return;
      }

      const { data: existing, error: fetchErr } = await userClient
        .from('employees')
        .select('*, department:departments(*)')
        .eq('id', targetId)
        .maybeSingle();

      if (fetchErr || !existing) {
        res.status(404).json({ error: 'Employee not found.' });
        return;
      }

      if (existing.status === nextStatus) {
        res.json({ employee: existing });
        return;
      }

      if (existing.role === 'Administrator' && nextStatus === 'deactivated') {
        const { count } = await userClient
          .from('employees')
          .select('id', { count: 'exact', head: true })
          .eq('role', 'Administrator')
          .eq('status', 'active');
        if ((count ?? 0) <= 1) {
          res.status(400).json({ error: 'Cannot deactivate the last active Administrator account.' });
          return;
        }
      }

      const updatePayload =
        nextStatus === 'deactivated'
          ? {
              status: 'deactivated',
              deactivated_at: new Date().toISOString(),
              deactivated_by: actor.id,
            }
          : {
              status: 'active',
              deactivated_at: null,
              deactivated_by: null,
            };

      const { data: updated, error: updateErr } = await userClient
        .from('employees')
        .update(updatePayload)
        .eq('id', targetId)
        .select('*, department:departments(*)')
        .single();

      if (updateErr || !updated) {
        res.status(400).json({ error: updateErr?.message || 'Unable to change account status.' });
        return;
      }

      // Enforce ban/unban at Supabase Auth layer as defense in depth
      try {
        await adminClient.auth.admin.updateUserById(targetId, {
          ban_duration: nextStatus === 'deactivated' ? '876000h' : 'none',
        });
      } catch (banErr) {
        console.warn('Supabase Auth ban update warning:', banErr);
      }

      res.json({ employee: updated });
    }
  );

  // Audit Logs (Administrator & Security Officer only; uses Phase 4 RPC with fallback to Phase 1 query)
  app.get(
    '/api/audit-logs',
    requireActiveEmployee,
    requireRole(['Administrator', 'Security Officer']),
    async (req: AuthenticatedRequest, res: Response) => {
      const clients = getSupabaseClients()!;
      const actionFilter = typeof req.query.action === 'string' ? req.query.action.trim() : '';
      const roleFilter = typeof req.query.role === 'string' ? req.query.role.trim() : '';
      const deptFilter = typeof req.query.department_id === 'string' ? req.query.department_id.trim() : '';
      const eventTypeFilter = typeof req.query.event_type === 'string' ? req.query.event_type.trim() : '';
      const employeeFilter = typeof req.query.employee === 'string' ? req.query.employee.trim().slice(0, 80) : '';
      const recordRefFilter = typeof req.query.record_ref === 'string' ? req.query.record_ref.trim().slice(0, 64) : '';
      const dateFrom = typeof req.query.date_from === 'string' && DATE_REGEX.test(req.query.date_from.trim()) ? req.query.date_from.trim() : '';
      const dateTo = typeof req.query.date_to === 'string' && DATE_REGEX.test(req.query.date_to.trim()) ? req.query.date_to.trim() : '';
      const search = typeof req.query.search === 'string' ? req.query.search.trim().slice(0, 80) : '';
      const limit = Math.min(Math.max(Number(req.query.limit) || 150, 1), 500);

      if (dateFrom && dateTo && dateFrom > dateTo) {
        res.status(400).json({ error: 'Start date cannot be after end date.' });
        return;
      }

      if (deptFilter && deptFilter !== 'ALL' && !UUID_REGEX.test(deptFilter)) {
        res.status(400).json({ error: 'Invalid department filter identifier.' });
        return;
      }

      const { data: rpcData, error: rpcError } = await req.userClient!.rpc('search_audit_logs_phase4', {
        p_filters: {
          action: actionFilter && actionFilter !== 'ALL' ? actionFilter : undefined,
          role: roleFilter && roleFilter !== 'ALL' ? roleFilter : undefined,
          department_id: deptFilter && deptFilter !== 'ALL' ? deptFilter : undefined,
          event_type: eventTypeFilter && eventTypeFilter !== 'ALL' ? eventTypeFilter : undefined,
          employee: employeeFilter || undefined,
          record_ref: recordRefFilter || undefined,
          date_from: dateFrom || undefined,
          date_to: dateTo || undefined,
          search: search || undefined,
          limit,
        },
      });

      if (!rpcError && rpcData) {
        const logs = Array.isArray((rpcData as { logs?: unknown[] }).logs)
          ? (rpcData as { logs: unknown[] }).logs
          : [];
        res.json({ logs });
        return;
      }

      // Graceful fallback when Migration 007 has not been applied yet
      const dbClient = clients.adminClient ?? req.userClient!;
      let query = dbClient
        .from('audit_logs')
        .select('*')
        .order('created_at', { ascending: false })
        .limit(limit);

      if (actionFilter && actionFilter !== 'ALL') {
        query = query.eq('action', actionFilter);
      }
      if (roleFilter && roleFilter !== 'ALL') {
        query = query.eq('actor_role', roleFilter);
      }
      if (deptFilter && deptFilter !== 'ALL') {
        query = query.eq('target_department_id', deptFilter);
      }
      if (dateFrom) {
        query = query.gte('created_at', `${dateFrom}T00:00:00.000Z`);
      }
      if (dateTo) {
        query = query.lte('created_at', `${dateTo}T23:59:59.999Z`);
      }

      const combinedSearch = [search, employeeFilter, recordRefFilter].filter(Boolean).join(' ').trim();
      if (combinedSearch) {
        const escaped = sanitizeSearchTerm(combinedSearch);
        if (escaped) {
          query = query.or(`actor_email.ilike.%${escaped}%,target_email.ilike.%${escaped}%,summary.ilike.%${escaped}%`);
        }
      }

      const { data, error } = await query;
      if (error) {
        res.status(500).json({ error: 'Unable to retrieve audit logs.' });
        return;
      }

      res.json({ logs: data || [] });
    }
  );

  // ============================================================================
  // Phase 2A Inventory Management API
  // ============================================================================

  // Real database inventory dashboard overview (role-scoped)
  app.get('/api/inventory/overview', requireActiveEmployee, async (req: AuthenticatedRequest, res: Response) => {
    const userClient = req.userClient!;
    const actor = req.employee!;
    const isOversight = INVENTORY_OVERSIGHT_ROLES.includes(actor.role);

    if (isOversight) {
      const [
        { data: itemsData, error: itemErr },
        { count: categoryCount, error: catErr },
        { count: typeCount, error: typeErr },
        { data: movementsData, error: movErr },
      ] = await Promise.all([
        userClient
          .from('equipment_items')
          .select(
            'status, quantity, available_quantity, reserved_quantity, released_quantity, installed_quantity, pending_return_quantity, under_maintenance_quantity, faulty_quantity'
          ),
        userClient.from('equipment_categories').select('id', { count: 'exact', head: true }),
        userClient.from('equipment_types').select('id', { count: 'exact', head: true }),
        userClient.from('stock_movements').select('*').order('created_at', { ascending: false }).limit(10),
      ]);

      const anyError = itemErr || catErr || typeErr || movErr;
      if (anyError) {
        if (anyError.code === '42P01' || anyError.message?.includes('does not exist')) {
          res.json({
            mode: 'oversight',
            migrationRequired: true,
            totalEquipment: 0,
            availableEquipment: 0,
            reservedEquipment: 0,
            releasedEquipment: 0,
            installedEquipment: 0,
            pendingReturnEquipment: 0,
            underMaintenanceEquipment: 0,
            faultyEquipment: 0,
            totalRecords: 0,
            totalCategories: 0,
            totalEquipmentTypes: 0,
            recentMovements: [],
          });
          return;
        }
        res.status(500).json({ error: 'Unable to load inventory overview.' });
        return;
      }

      const items = itemsData || [];
      let totalEquipment = 0;
      let availableEquipment = 0;
      let reservedEquipment = 0;
      let releasedEquipment = 0;
      let installedEquipment = 0;
      let pendingReturnEquipment = 0;
      let underMaintenanceEquipment = 0;
      let faultyEquipment = 0;

      for (const row of items) {
        totalEquipment += Number(row.quantity) || 0;
        availableEquipment += Number(row.available_quantity) || 0;
        reservedEquipment += Number(row.reserved_quantity) || 0;
        releasedEquipment += Number(row.released_quantity) || 0;
        installedEquipment += Number(row.installed_quantity) || 0;
        pendingReturnEquipment += Number(row.pending_return_quantity) || 0;
        underMaintenanceEquipment += Number(row.under_maintenance_quantity) || 0;
        faultyEquipment += Number(row.faulty_quantity) || 0;
      }

      res.json({
        mode: 'oversight',
        migrationRequired: false,
        totalEquipment,
        availableEquipment,
        reservedEquipment,
        releasedEquipment,
        installedEquipment,
        pendingReturnEquipment,
        underMaintenanceEquipment,
        faultyEquipment,
        totalRecords: items.length,
        totalCategories: categoryCount ?? 0,
        totalEquipmentTypes: typeCount ?? 0,
        recentMovements: movementsData || [],
      });
      return;
    }

    // Standard active employees: least-privilege requestable availability metrics only
    const [{ data: availRows, error: availErr }, { count: catCount }] = await Promise.all([
      userClient.from('requestable_equipment_availability').select('available_quantity'),
      userClient.from('equipment_categories').select('id', { count: 'exact', head: true }).eq('is_active', true),
    ]);

    if (availErr) {
      if (availErr.code === '42P01' || availErr.message?.includes('does not exist')) {
        res.json({
          mode: 'availability',
          migrationRequired: true,
          totalEquipment: 0,
          availableEquipment: 0,
          reservedEquipment: 0,
          releasedEquipment: 0,
          installedEquipment: 0,
          pendingReturnEquipment: 0,
          underMaintenanceEquipment: 0,
          faultyEquipment: 0,
          totalRecords: 0,
          totalCategories: 0,
          totalEquipmentTypes: 0,
          recentMovements: [],
        });
        return;
      }
      res.status(500).json({ error: 'Unable to load requestable equipment availability.' });
      return;
    }

    const availableTotal = (availRows || []).reduce((sum, r) => sum + (Number(r.available_quantity) || 0), 0);
    res.json({
      mode: 'availability',
      migrationRequired: false,
      totalEquipment: availableTotal,
      availableEquipment: availableTotal,
      reservedEquipment: 0,
      releasedEquipment: 0,
      installedEquipment: 0,
      pendingReturnEquipment: 0,
      underMaintenanceEquipment: 0,
      faultyEquipment: 0,
      totalRecords: (availRows || []).length,
      totalCategories: catCount ?? 0,
      totalEquipmentTypes: (availRows || []).length,
      recentMovements: [],
    });
  });

  // Equipment Categories
  app.get('/api/inventory/categories', requireActiveEmployee, async (req: AuthenticatedRequest, res: Response) => {
    const userClient = req.userClient!;
    const { data, error } = await userClient
      .from('equipment_categories')
      .select('*')
      .order('name', { ascending: true });

    if (error) {
      if (error.code === '42P01') {
        res.json({ categories: [] });
        return;
      }
      res.status(500).json({ error: 'Unable to load equipment categories.' });
      return;
    }

    res.json({ categories: data || [] });
  });

  app.post(
    '/api/inventory/categories',
    requireActiveEmployee,
    requireRole(INVENTORY_CONFIG_ROLES),
    async (req: AuthenticatedRequest, res: Response) => {
      const userClient = req.userClient!;
      const code = typeof req.body?.code === 'string' ? req.body.code.trim().toUpperCase() : '';
      const name = typeof req.body?.name === 'string' ? req.body.name.trim() : '';
      const description = typeof req.body?.description === 'string' ? req.body.description.trim().slice(0, 300) : '';

      if (code.length < 2 || code.length > 20) {
        res.status(400).json({ error: 'Category code must be 2 to 20 characters.' });
        return;
      }
      if (name.length < 2 || name.length > 80) {
        res.status(400).json({ error: 'Category name must be 2 to 80 characters.' });
        return;
      }

      const { data: created, error } = await userClient
        .from('equipment_categories')
        .insert({ code, name, description, is_active: true })
        .select('*')
        .single();

      if (error || !created) {
        res.status(error?.code === '23505' ? 409 : 400).json({
          error: error?.code === '23505' ? 'A category with that code or name already exists.' : error?.message || 'Unable to create category.',
        });
        return;
      }

      res.status(201).json({ category: created });
    }
  );

  app.patch(
    '/api/inventory/categories/:id',
    requireActiveEmployee,
    requireRole(INVENTORY_CONFIG_ROLES),
    async (req: AuthenticatedRequest, res: Response) => {
      const userClient = req.userClient!;
      const id = String(req.params.id || '');
      if (!UUID_REGEX.test(id)) {
        res.status(400).json({ error: 'Invalid category identifier.' });
        return;
      }

      const updates: Record<string, unknown> = {};
      if (typeof req.body?.code === 'string' && req.body.code.trim().length >= 2) {
        updates.code = req.body.code.trim().toUpperCase().slice(0, 20);
      }
      if (typeof req.body?.name === 'string' && req.body.name.trim().length >= 2) {
        updates.name = req.body.name.trim().slice(0, 80);
      }
      if (typeof req.body?.description === 'string') {
        updates.description = req.body.description.trim().slice(0, 300);
      }
      if (typeof req.body?.is_active === 'boolean') {
        updates.is_active = req.body.is_active;
      }

      const { data: updated, error } = await userClient
        .from('equipment_categories')
        .update(updates)
        .eq('id', id)
        .select('*')
        .single();

      if (error || !updated) {
        res.status(error?.code === '23505' ? 409 : 400).json({
          error: error?.message || 'Unable to update equipment category.',
        });
        return;
      }

      res.json({ category: updated });
    }
  );

  // Equipment Types
  app.get('/api/inventory/types', requireActiveEmployee, async (req: AuthenticatedRequest, res: Response) => {
    const userClient = req.userClient!;
    const { data, error } = await userClient
      .from('equipment_types')
      .select('*, category:equipment_categories(*)')
      .order('name', { ascending: true });

    if (error) {
      if (error.code === '42P01') {
        res.json({ types: [] });
        return;
      }
      res.status(500).json({ error: 'Unable to load equipment types.' });
      return;
    }

    res.json({ types: data || [] });
  });

  app.post(
    '/api/inventory/types',
    requireActiveEmployee,
    requireRole(INVENTORY_CONFIG_ROLES),
    async (req: AuthenticatedRequest, res: Response) => {
      const userClient = req.userClient!;
      const categoryId = typeof req.body?.category_id === 'string' ? req.body.category_id.trim() : '';
      const skuCode = typeof req.body?.sku_code === 'string' ? req.body.sku_code.trim().toUpperCase() : '';
      const name = typeof req.body?.name === 'string' ? req.body.name.trim() : '';
      const manufacturer = typeof req.body?.manufacturer === 'string' ? req.body.manufacturer.trim() : '';
      const model = typeof req.body?.model === 'string' ? req.body.model.trim() : '';
      const trackingMode = req.body?.tracking_mode;
      const requiresKitSerial = Boolean(req.body?.requires_kit_serial);
      const requiresUtId = Boolean(req.body?.requires_ut_id);
      const requiresRouterSerial = Boolean(req.body?.requires_router_serial);
      const description = typeof req.body?.description === 'string' ? req.body.description.trim().slice(0, 300) : '';

      if (!UUID_REGEX.test(categoryId)) {
        res.status(400).json({ error: 'Valid equipment category is required.' });
        return;
      }
      if (skuCode.length < 2 || skuCode.length > 32) {
        res.status(400).json({ error: 'SKU code must be 2 to 32 characters.' });
        return;
      }
      if (name.length < 2 || name.length > 100) {
        res.status(400).json({ error: 'Equipment name must be 2 to 100 characters.' });
        return;
      }
      if (manufacturer.length < 2 || manufacturer.length > 80) {
        res.status(400).json({ error: 'Manufacturer is required (2 to 80 characters).' });
        return;
      }
      if (model.length < 1 || model.length > 80) {
        res.status(400).json({ error: 'Model is required.' });
        return;
      }
      if (!EQUIPMENT_TRACKING_MODES.includes(trackingMode)) {
        res.status(400).json({ error: 'Tracking mode must be serialized or quantity.' });
        return;
      }
      if (trackingMode === 'serialized' && !requiresKitSerial && !requiresUtId && !requiresRouterSerial) {
        res.status(400).json({
          error: 'Serialized equipment types must require at least one identifier (Kit Serial Number, UT ID, or Router Serial Number).',
        });
        return;
      }

      const { data: cat } = await userClient
        .from('equipment_categories')
        .select('id, is_active')
        .eq('id', categoryId)
        .maybeSingle();

      if (!cat || !cat.is_active) {
        res.status(400).json({ error: 'Selected equipment category does not exist or is inactive.' });
        return;
      }

      const { data: created, error } = await userClient
        .from('equipment_types')
        .insert({
          category_id: categoryId,
          sku_code: skuCode,
          name,
          manufacturer,
          model,
          tracking_mode: trackingMode,
          requires_kit_serial: trackingMode === 'serialized' ? requiresKitSerial : false,
          requires_ut_id: trackingMode === 'serialized' ? requiresUtId : false,
          requires_router_serial: trackingMode === 'serialized' ? requiresRouterSerial : false,
          description,
          is_active: true,
        })
        .select('*, category:equipment_categories(*)')
        .single();

      if (error || !created) {
        res.status(error?.code === '23505' ? 409 : 400).json({
          error: error?.code === '23505' ? 'An equipment type with that SKU or name/manufacturer/model already exists.' : error?.message || 'Unable to register equipment type.',
        });
        return;
      }

      res.status(201).json({ type: created });
    }
  );

  app.patch(
    '/api/inventory/types/:id',
    requireActiveEmployee,
    requireRole(INVENTORY_CONFIG_ROLES),
    async (req: AuthenticatedRequest, res: Response) => {
      const userClient = req.userClient!;
      const id = String(req.params.id || '');
      if (!UUID_REGEX.test(id)) {
        res.status(400).json({ error: 'Invalid equipment type identifier.' });
        return;
      }

      const updates: Record<string, unknown> = {};
      if (typeof req.body?.category_id === 'string' && UUID_REGEX.test(req.body.category_id)) {
        updates.category_id = req.body.category_id;
      }
      if (typeof req.body?.name === 'string' && req.body.name.trim().length >= 2) {
        updates.name = req.body.name.trim().slice(0, 100);
      }
      if (typeof req.body?.manufacturer === 'string' && req.body.manufacturer.trim().length >= 2) {
        updates.manufacturer = req.body.manufacturer.trim().slice(0, 80);
      }
      if (typeof req.body?.model === 'string' && req.body.model.trim().length >= 1) {
        updates.model = req.body.model.trim().slice(0, 80);
      }
      if (typeof req.body?.tracking_mode === 'string' && EQUIPMENT_TRACKING_MODES.includes(req.body.tracking_mode as (typeof EQUIPMENT_TRACKING_MODES)[number])) {
        updates.tracking_mode = req.body.tracking_mode;
      }
      if (typeof req.body?.requires_kit_serial === 'boolean') {
        updates.requires_kit_serial = req.body.requires_kit_serial;
      }
      if (typeof req.body?.requires_ut_id === 'boolean') {
        updates.requires_ut_id = req.body.requires_ut_id;
      }
      if (typeof req.body?.requires_router_serial === 'boolean') {
        updates.requires_router_serial = req.body.requires_router_serial;
      }
      if (typeof req.body?.description === 'string') {
        updates.description = req.body.description.trim().slice(0, 300);
      }
      if (typeof req.body?.is_active === 'boolean') {
        updates.is_active = req.body.is_active;
      }

      const { data: updated, error } = await userClient
        .from('equipment_types')
        .update(updates)
        .eq('id', id)
        .select('*, category:equipment_categories(*)')
        .single();

      if (error || !updated) {
        res.status(400).json({ error: error?.message || 'Unable to update equipment type.' });
        return;
      }

      res.json({ type: updated });
    }
  );

  // Full Inventory Items List (Oversight Roles Only)
  app.get(
    '/api/inventory/items',
    requireActiveEmployee,
    requireRole(INVENTORY_OVERSIGHT_ROLES),
    async (req: AuthenticatedRequest, res: Response) => {
      const userClient = req.userClient!;
      const search = typeof req.query.search === 'string' ? req.query.search.trim().slice(0, 80) : '';
      const statusFilter = typeof req.query.status === 'string' ? req.query.status.trim() : '';
      const categoryFilter = typeof req.query.category_id === 'string' ? req.query.category_id.trim() : '';
      const modeFilter = typeof req.query.tracking_mode === 'string' ? req.query.tracking_mode.trim() : '';

      let query = userClient
        .from('equipment_items')
        .select('*, category:equipment_categories(*), equipment_type:equipment_types(*)')
        .order('created_at', { ascending: false });

      if (statusFilter && statusFilter !== 'ALL' && (EQUIPMENT_STATUSES as readonly string[]).includes(statusFilter)) {
        query = query.eq('status', statusFilter);
      }
      if (categoryFilter && categoryFilter !== 'ALL' && UUID_REGEX.test(categoryFilter)) {
        query = query.eq('category_id', categoryFilter);
      }
      if (modeFilter && modeFilter !== 'ALL' && (EQUIPMENT_TRACKING_MODES as readonly string[]).includes(modeFilter)) {
        query = query.eq('tracking_mode', modeFilter);
      }
      if (search) {
        const escaped = sanitizeSearchTerm(search);
        if (escaped) {
          query = query.or(
            `asset_id.ilike.%${escaped}%,equipment_name.ilike.%${escaped}%,manufacturer.ilike.%${escaped}%,model.ilike.%${escaped}%,kit_serial_number.ilike.%${escaped}%,ut_id.ilike.%${escaped}%,router_serial_number.ilike.%${escaped}%,current_location.ilike.%${escaped}%`
          );
        }
      }

      const { data, error } = await query;
      if (error) {
        if (error.code === '42P01') {
          res.json({ items: [] });
          return;
        }
        res.status(500).json({ error: 'Unable to retrieve inventory items.' });
        return;
      }

      res.json({ items: data || [] });
    }
  );

  // Requestable Equipment Availability (All Active Employees - Least Privilege)
  app.get('/api/inventory/availability', requireActiveEmployee, async (req: AuthenticatedRequest, res: Response) => {
    const userClient = req.userClient!;
    const search = typeof req.query.search === 'string' ? req.query.search.trim().slice(0, 80) : '';
    const categoryFilter = typeof req.query.category_id === 'string' ? req.query.category_id.trim() : '';

    let query = userClient
      .from('requestable_equipment_availability')
      .select('*')
      .order('equipment_name', { ascending: true });

    if (categoryFilter && categoryFilter !== 'ALL' && UUID_REGEX.test(categoryFilter)) {
      query = query.eq('category_id', categoryFilter);
    }
    if (search) {
      const escaped = sanitizeSearchTerm(search);
      if (escaped) {
        query = query.or(
          `equipment_name.ilike.%${escaped}%,sku_code.ilike.%${escaped}%,manufacturer.ilike.%${escaped}%,model.ilike.%${escaped}%,category_name.ilike.%${escaped}%`
        );
      }
    }

    const { data, error } = await query;
    if (error) {
      if (error.code === '42P01') {
        res.json({ availability: [] });
        return;
      }
      res.status(500).json({ error: 'Unable to retrieve equipment availability.' });
      return;
    }

    res.json({ availability: data || [] });
  });

  // Digital Equipment Passport (Asset details, live custody, movement history, gate passes, installations & returns)
  app.get(
    '/api/inventory/items/:id/passport',
    requireActiveEmployee,
    requireRole(PASSPORT_READER_ROLES),
    async (req: AuthenticatedRequest, res: Response) => {
      const userClient = req.userClient!;
      const actor = req.employee!;
      const id = String(req.params.id || '');
      if (!UUID_REGEX.test(id)) {
        res.status(400).json({ error: 'Invalid equipment identifier.' });
        return;
      }

      const { data: passportData, error: rpcErr } = await userClient.rpc('get_equipment_passport_details', {
        p_item_id: id,
      });

      if (!rpcErr && passportData && passportData.item) {
        res.json(passportData);
        return;
      }

      const missingRpc =
        rpcErr &&
        (rpcErr.code === '42883' ||
          rpcErr.code === 'PGRST202' ||
          rpcErr.message?.includes('does not exist') ||
          rpcErr.message?.includes('Could not find the function'));

      if (!missingRpc && rpcErr) {
        const isNotFound = rpcErr.message?.includes('not found');
        res.status(isNotFound ? 404 : 403).json({ error: rpcErr.message || 'Unable to load Digital Equipment Passport.' });
        return;
      }

      if (!INVENTORY_OVERSIGHT_ROLES.includes(actor.role)) {
        res.status(403).json({ error: 'Apply migration 005 to enable extended operational passport access.' });
        return;
      }

      const [{ data: item, error: itemErr }, { data: movements, error: movErr }] = await Promise.all([
        userClient
          .from('equipment_items')
          .select('*, category:equipment_categories(*), equipment_type:equipment_types(*)')
          .eq('id', id)
          .maybeSingle(),
        userClient
          .from('stock_movements')
          .select('*')
          .eq('equipment_item_id', id)
          .order('created_at', { ascending: false }),
      ]);

      if (itemErr || !item) {
        res.status(404).json({ error: 'Equipment asset not found.' });
        return;
      }
      if (movErr) {
        res.status(500).json({ error: 'Unable to load equipment movement history.' });
        return;
      }

      res.json({ item, movements: movements || [] });
    }
  );

  // Receive new stock (Stock Controller only, atomic transaction via DB RPC)
  app.post(
    '/api/inventory/items/receive',
    requireActiveEmployee,
    requireRole(INVENTORY_WRITE_ROLES),
    async (req: AuthenticatedRequest, res: Response) => {
      const userClient = req.userClient!;
      const equipmentTypeId = typeof req.body?.equipment_type_id === 'string' ? req.body.equipment_type_id.trim() : '';
      const condition = req.body?.condition;
      const status = req.body?.status;
      const currentLocation = typeof req.body?.current_location === 'string' ? req.body.current_location.trim() : '';
      const dateReceived = typeof req.body?.date_received === 'string' ? req.body.date_received.trim() : new Date().toISOString().slice(0, 10);
      const quantity = Number(req.body?.quantity ?? 1);
      const kitSerial = typeof req.body?.kit_serial_number === 'string' ? req.body.kit_serial_number.trim() : '';
      const utId = typeof req.body?.ut_id === 'string' ? req.body.ut_id.trim() : '';
      const routerSerial = typeof req.body?.router_serial_number === 'string' ? req.body.router_serial_number.trim() : '';
      const notes = typeof req.body?.notes === 'string' ? req.body.notes.trim().slice(0, 500) : '';

      if (!UUID_REGEX.test(equipmentTypeId)) {
        res.status(400).json({ error: 'Valid equipment type is required.' });
        return;
      }
      if (!EQUIPMENT_CONDITIONS.includes(condition)) {
        res.status(400).json({ error: 'Invalid equipment condition.' });
        return;
      }
      if (!MANUAL_OPERATIONAL_STATUSES.includes(status)) {
        res.status(400).json({
          error: 'Manual stock receipt allows only Available, Under Maintenance, or Faulty. Workflow statuses (Reserved, Released, Installed, Pending Return) require authorized request workflows.',
        });
        return;
      }
      if (currentLocation.length < 2 || currentLocation.length > 120) {
        res.status(400).json({ error: 'Current location is required (2 to 120 characters).' });
        return;
      }
      if (!DATE_REGEX.test(dateReceived)) {
        res.status(400).json({ error: 'Valid date received (YYYY-MM-DD) is required.' });
        return;
      }
      if (!Number.isInteger(quantity) || quantity < 1) {
        res.status(400).json({ error: 'Quantity must be a positive integer.' });
        return;
      }

      const { data: created, error } = await userClient.rpc('receive_equipment_stock', {
        p_equipment_type_id: equipmentTypeId,
        p_condition: condition,
        p_current_location: currentLocation,
        p_date_received: dateReceived,
        p_quantity: quantity,
        p_status: status,
        p_kit_serial_number: kitSerial || null,
        p_ut_id: utId || null,
        p_router_serial_number: routerSerial || null,
        p_notes: notes,
      });

      if (error || !created) {
        const isDuplicate = error?.code === '23505' || error?.message?.toLowerCase().includes('duplicate');
        res.status(isDuplicate ? 409 : 400).json({
          error: isDuplicate
            ? 'Duplicate serial identifier detected (Kit Serial, UT ID, or Router Serial already exists in inventory).'
            : error?.message || 'Unable to receive equipment stock.',
        });
        return;
      }

      res.status(201).json({ item: created });
    }
  );

  // Increase existing quantity-based stock (Stock Controller only, atomic RPC)
  app.post(
    '/api/inventory/items/:id/increase',
    requireActiveEmployee,
    requireRole(INVENTORY_WRITE_ROLES),
    async (req: AuthenticatedRequest, res: Response) => {
      const userClient = req.userClient!;
      const id = String(req.params.id || '');
      const addedQuantity = Number(req.body?.added_quantity);
      const currentLocation = typeof req.body?.current_location === 'string' ? req.body.current_location.trim() : '';
      const reason = typeof req.body?.reason === 'string' ? req.body.reason.trim().slice(0, 240) : '';

      if (!UUID_REGEX.test(id)) {
        res.status(400).json({ error: 'Invalid equipment identifier.' });
        return;
      }
      if (!Number.isInteger(addedQuantity) || addedQuantity <= 0) {
        res.status(400).json({ error: 'Added quantity must be a positive integer.' });
        return;
      }

      const { data: updated, error } = await userClient.rpc('increase_equipment_stock', {
        p_item_id: id,
        p_added_quantity: addedQuantity,
        p_location: currentLocation || null,
        p_reason: reason,
      });

      if (error || !updated) {
        res.status(400).json({ error: error?.message || 'Unable to increase stock quantity.' });
        return;
      }

      res.json({ item: updated });
    }
  );

  // Partial operational quantity adjustment for quantity-based batches (Stock Controller only, atomic RPC)
  app.post(
    '/api/inventory/items/:id/adjust-quantity',
    requireActiveEmployee,
    requireRole(INVENTORY_WRITE_ROLES),
    async (req: AuthenticatedRequest, res: Response) => {
      const userClient = req.userClient!;
      const id = String(req.params.id || '');
      const fromStatus = req.body?.from_status;
      const toStatus = req.body?.to_status;
      const qty = Number(req.body?.quantity);
      const currentLocation = typeof req.body?.current_location === 'string' ? req.body.current_location.trim() : '';
      const reason = typeof req.body?.reason === 'string' ? req.body.reason.trim().slice(0, 240) : '';

      if (!UUID_REGEX.test(id)) {
        res.status(400).json({ error: 'Invalid equipment identifier.' });
        return;
      }
      if (!MANUAL_OPERATIONAL_STATUSES.includes(fromStatus) || !MANUAL_OPERATIONAL_STATUSES.includes(toStatus)) {
        res.status(400).json({
          error: 'Partial operational quantity adjustment only permits Available, Under Maintenance, and Faulty statuses.',
        });
        return;
      }
      if (!Number.isInteger(qty) || qty <= 0) {
        res.status(400).json({ error: 'Adjustment quantity must be a positive integer.' });
        return;
      }

      const { data: updated, error } = await userClient.rpc('adjust_quantity_batch_breakdown', {
        p_item_id: id,
        p_from_status: fromStatus,
        p_to_status: toStatus,
        p_quantity: qty,
        p_location: currentLocation || null,
        p_reason: reason,
      });

      if (error || !updated) {
        res.status(400).json({ error: error?.message || 'Unable to adjust quantity batch breakdown.' });
        return;
      }

      res.json({ item: updated });
    }
  );

  // Update equipment status, condition, location, or notes (Stock Controller only, atomic RPC)
  app.patch(
    '/api/inventory/items/:id',
    requireActiveEmployee,
    requireRole(INVENTORY_WRITE_ROLES),
    async (req: AuthenticatedRequest, res: Response) => {
      const userClient = req.userClient!;
      const id = String(req.params.id || '');
      if (!UUID_REGEX.test(id)) {
        res.status(400).json({ error: 'Invalid equipment identifier.' });
        return;
      }

      const status = req.body?.status;
      const condition = req.body?.condition;
      const currentLocation = typeof req.body?.current_location === 'string' ? req.body.current_location.trim() : undefined;
      const notes = typeof req.body?.notes === 'string' ? req.body.notes.trim().slice(0, 500) : undefined;
      const reason = typeof req.body?.reason === 'string' ? req.body.reason.trim().slice(0, 240) : '';

      if (status !== undefined && !MANUAL_OPERATIONAL_STATUSES.includes(status)) {
        res.status(400).json({
          error: 'Manual transitions to Reserved, Released, Installed, or Pending Return are prohibited outside authorized request, approval, and return workflows.',
        });
        return;
      }
      if (condition !== undefined && !EQUIPMENT_CONDITIONS.includes(condition)) {
        res.status(400).json({ error: 'Invalid equipment condition.' });
        return;
      }

      const { data: updated, error } = await userClient.rpc('update_equipment_item_state', {
        p_item_id: id,
        p_status: status ?? null,
        p_condition: condition ?? null,
        p_current_location: currentLocation ?? null,
        p_notes: notes ?? null,
        p_reason: reason,
      });

      if (error || !updated) {
        const isConflict = error?.message?.includes('Duplicate allocation blocked') || error?.message?.includes('prohibited outside authorized');
        res.status(isConflict ? 409 : 400).json({ error: error?.message || 'Unable to update equipment record.' });
        return;
      }

      res.json({ item: updated });
    }
  );

  // Download Bulk Import Template (CSV or Excel)
  app.get('/api/inventory/import/template', requireActiveEmployee, async (req: AuthenticatedRequest, res: Response) => {
    const userClient = req.userClient!;
    const format = req.query.format === 'xlsx' ? 'xlsx' : 'csv';
    const { data: types } = await userClient
      .from('equipment_types')
      .select('sku_code, name, tracking_mode')
      .eq('is_active', true)
      .limit(10);

    try {
      const file = await generateImportTemplateBuffer(format, types || []);
      res.setHeader('Content-Type', file.contentType);
      res.setHeader('Content-Disposition', `attachment; filename="${file.fileName}"`);
      res.send(file.body);
    } catch {
      res.status(500).json({ error: 'Unable to generate import template.' });
    }
  });

  // Validate Bulk Inventory Spreadsheet (.csv or .xlsx) before saving
  app.post(
    '/api/inventory/import/validate',
    requireActiveEmployee,
    requireRole(INVENTORY_WRITE_ROLES),
    async (req: AuthenticatedRequest, res: Response) => {
      const fileName = typeof req.body?.fileName === 'string' ? req.body.fileName.trim() : '';
      const fileBase64 = typeof req.body?.fileBase64 === 'string' ? req.body.fileBase64.trim() : '';
      if (!fileName || !fileBase64) {
        res.status(400).json({ error: 'Spreadsheet fileName and contents are required.' });
        return;
      }

      try {
        const result = await validateBulkInventoryRows(req.userClient!, fileName, fileBase64);
        res.json(result);
      } catch (err) {
        res.status(400).json({ error: err instanceof Error ? err.message : 'Unable to parse spreadsheet.' });
      }
    }
  );

  // Commit Bulk Inventory Import atomically (Stock Controller only)
  app.post(
    '/api/inventory/import/commit',
    requireActiveEmployee,
    requireRole(INVENTORY_WRITE_ROLES),
    async (req: AuthenticatedRequest, res: Response) => {
      const fileName = typeof req.body?.fileName === 'string' ? req.body.fileName.trim() : '';
      const fileBase64 = typeof req.body?.fileBase64 === 'string' ? req.body.fileBase64.trim() : '';
      if (!fileName || !fileBase64) {
        res.status(400).json({ error: 'Spreadsheet fileName and contents are required.' });
        return;
      }

      try {
        const validation = await validateBulkInventoryRows(req.userClient!, fileName, fileBase64);
        if (!validation.canCommit) {
          res.status(400).json({
            error: `Import validation failed with ${validation.invalidCount} invalid row(s). Fix all errors before saving.`,
            validation,
          });
          return;
        }

        const payload = validation.rows.map((r) => ({
          equipment_type_id: r.normalized.equipment_type_id,
          condition: r.normalized.condition,
          current_location: r.normalized.current_location,
          date_received: r.normalized.date_received,
          quantity: r.normalized.quantity,
          status: r.normalized.status,
          kit_serial_number: r.normalized.kit_serial_number,
          ut_id: r.normalized.ut_id,
          router_serial_number: r.normalized.router_serial_number,
          notes: r.normalized.notes,
        }));

        const { data: committed, error } = await req.userClient!.rpc('bulk_import_inventory', {
          p_file_name: fileName,
          p_items: payload,
        });

        if (error || !committed) {
          res.status(400).json({ error: error?.message || 'Atomic bulk import failed.' });
          return;
        }

        res.status(201).json(committed);
      } catch (err) {
        res.status(400).json({ error: err instanceof Error ? err.message : 'Unable to commit bulk import.' });
      }
    }
  );

  // Equipment Requests, Sequential Approvals, Digital Gate Passes & Notifications
  registerPhase2bRoutes(app, {
    requireActiveEmployee,
    requireRole,
  });

  // Equipment Returns, Installation Close-out, Custody & Overdue Tracking
  registerPhase3Routes(app, {
    requireActiveEmployee,
    requireRole,
  });

  // Management Dashboard, Management Intelligence, Reports Centre & Exports
  registerPhase4Routes(app, {
    requireActiveEmployee,
  });

  // Corporate Branding, System Settings, Delivery Diagnostics & Authorized Cleanup
  registerPhase5Routes(app, {
    requireActiveEmployee,
    requireRole,
    getAdminClient: () => getSupabaseClients()?.adminClient ?? null,
    getAnonClient: () => getSupabaseClients()?.anonClient ?? null,
    writeAuditLog,
    getClientIp,
  });

  // Unmatched API paths must not fall through to the SPA.
  app.use('/api', (_req, res) => { res.status(404).json({ error: 'Not found.' }); });

  // Vite middleware in dev, static dist in production
  if (!production) {
    const vite = await createViteServer({
      server: { middlewareMode: true },
      appType: 'spa',
    });
    app.use(vite.middlewares);
  } else {
    const distDir = path.resolve(process.cwd(), 'dist');
    app.use(express.static(distDir));
    app.get('*', (_req, res) => {
      res.sendFile(path.join(distDir, 'index.html'));
    });
  }

  // Development tooling is not intended to be exposed to the network.
  app.use((err: unknown, _req: Request, res: Response, next: NextFunction) => {
    if (res.headersSent) { next(err); return; }
    const status = typeof err === 'object' && err !== null && 'status' in err ? Number(err.status) : 500;
    const safeStatus = Number.isInteger(status) && status >= 400 && status < 500 ? status : 500;
    if (safeStatus === 500) console.error('TCEMS_HTTP_REQUEST_FAILED');
    res.status(safeStatus).json({ error: safeStatus === 500 ? 'Internal server error.' : 'Invalid request.' });
  });

  app.listen(PORT, host, () => {
    startOverdueScheduler(getSupabaseClients()?.adminClient ?? null);
    console.log(`T-Connect Equipment Management System (TCEMS) server listening on http://localhost:${PORT}`);
  });
}

startServer().catch((err) => {
  console.error('Failed to start TCEMS server:', err instanceof Error ? err.message : 'Startup failed');
  process.exit(1);
});
