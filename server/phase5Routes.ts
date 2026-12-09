import type { Express, NextFunction, Request, Response } from 'express';
import type { SupabaseClient } from '@supabase/supabase-js';
import type {
  AuditActionType,
  Employee,
  NotificationDeliveryLog,
  SystemBranding,
  TcemsRole,
} from '../src/types/tcems.ts';
import {
  dispatchConfiguredExternalNotifications,
  getNotificationIntegrationStatus,
  processPendingNotificationRetries,
} from './notifications.ts';

const UUID_REGEX = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const EMAIL_REGEX = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

export const DEFAULT_SYSTEM_BRANDING: SystemBranding = {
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

export interface AuthenticatedPhase5Request extends Request {
  employee?: Employee;
  accessToken?: string;
  userClient?: SupabaseClient;
}

interface Phase5RouteDeps {
  requireActiveEmployee: (req: AuthenticatedPhase5Request, res: Response, next: NextFunction) => void;
  requireRole: (roles: TcemsRole[]) => (req: AuthenticatedPhase5Request, res: Response, next: NextFunction) => void;
  getAdminClient: () => SupabaseClient | null;
  getAnonClient: () => SupabaseClient | null;
  writeAuditLog: (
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
  ) => Promise<void>;
  getClientIp: (req: Request) => string;
}

function isMissingPhase5Schema(error: { code?: string; message?: string } | null | undefined): boolean {
  if (!error) return false;
  return (
    error.code === '42P01' ||
    error.code === '42883' ||
    error.code === 'PGRST202' ||
    error.code === 'PGRST205' ||
    Boolean(error.message?.includes('does not exist')) ||
    Boolean(error.message?.includes('Could not find the function'))
  );
}

export async function fetchSystemBrandingSafe(
  client: SupabaseClient | null | undefined
): Promise<SystemBranding> {
  if (!client) return DEFAULT_SYSTEM_BRANDING;
  try {
    const { data, error } = await client.rpc('get_system_branding_phase5');
    if (error || !data || typeof data !== 'object') {
      return DEFAULT_SYSTEM_BRANDING;
    }
    return {
      ...DEFAULT_SYSTEM_BRANDING,
      ...(data as Partial<SystemBranding>),
    };
  } catch {
    return DEFAULT_SYSTEM_BRANDING;
  }
}

export function registerPhase5Routes(app: Express, deps: Phase5RouteDeps) {
  const {
    requireActiveEmployee,
    requireRole,
    getAdminClient,
    getAnonClient,
    writeAuditLog,
    getClientIp,
  } = deps;

  // 1. Corporate Branding & Timezone Configuration (safe read for login screen, header, and documents)
  app.get('/api/system/branding', async (req: AuthenticatedPhase5Request, res: Response) => {
    const adminClient = getAdminClient();
    const anonClient = getAnonClient();
    const client = adminClient ?? anonClient;

    if (!client) {
      res.json({ branding: DEFAULT_SYSTEM_BRANDING, migrationRequired: false });
      return;
    }

    const { data, error } = await client.rpc('get_system_branding_phase5');
    if (error) {
      if (isMissingPhase5Schema(error)) {
        res.json({ branding: DEFAULT_SYSTEM_BRANDING, migrationRequired: true });
        return;
      }
      res.json({ branding: DEFAULT_SYSTEM_BRANDING, migrationRequired: false });
      return;
    }

    res.json({
      branding: {
        ...DEFAULT_SYSTEM_BRANDING,
        ...(typeof data === 'object' && data ? (data as Partial<SystemBranding>) : {}),
      },
      migrationRequired: false,
    });
  });

  // 2. Administrator System Settings Console Read
  app.get(
    '/api/admin/settings',
    requireActiveEmployee,
    requireRole(['Administrator']),
    async (req: AuthenticatedPhase5Request, res: Response) => {
      const integrationStatus = getNotificationIntegrationStatus();
      const { data, error } = await req.userClient!.rpc('get_system_settings_phase5');
      if (error) {
        if (isMissingPhase5Schema(error)) {
          res.json({
            migrationRequired: true,
            settings: {
              id: 1,
              ...DEFAULT_SYSTEM_BRANDING,
              email_notifications_enabled: true,
              slack_notifications_enabled: true,
              overdue_reminder_frequency_hours: 24,
              overdue_escalation_days: 7,
              notification_event_preferences: {},
              updated_by: null,
              updated_by_email: null,
            },
            integrationStatus,
          });
          return;
        }
        res.status(400).json({ error: error.message || 'Unable to load system settings.' });
        return;
      }

      res.json({
        migrationRequired: false,
        settings: data,
        integrationStatus,
      });
    }
  );

  // 3. Administrator System Settings Update (audited via DB RPC with auth.uid())
  app.patch(
    '/api/admin/settings',
    requireActiveEmployee,
    requireRole(['Administrator']),
    async (req: AuthenticatedPhase5Request, res: Response) => {
      const updates = req.body;
      if (!updates || typeof updates !== 'object' || Array.isArray(updates)) {
        res.status(400).json({ error: 'Valid settings update payload is required.' });
        return;
      }

      const { data, error } = await req.userClient!.rpc('update_system_settings_phase5', {
        p_updates: updates,
      });

      if (error) {
        if (isMissingPhase5Schema(error)) {
          res.status(503).json({
            error: 'Run Migration 009 (009_phase5_notifications_settings_hardening.sql) before saving system settings.',
          });
          return;
        }
        res.status(400).json({ error: error.message || 'Unable to update system settings.' });
        return;
      }

      res.json({
        settings: data,
        integrationStatus: getNotificationIntegrationStatus(),
      });
    }
  );

  // 4. Notification Delivery Logs & Diagnostics (Administrator only)
  app.get(
    '/api/admin/notifications/deliveries',
    requireActiveEmployee,
    requireRole(['Administrator']),
    async (_req: AuthenticatedPhase5Request, res: Response) => {
      const integrationStatus = getNotificationIntegrationStatus();
      const adminClient = getAdminClient();

      if (!adminClient) {
        res.json({
          migrationRequired: false,
          deliveries: [],
          counts: {
            delivered: 0,
            retrying: 0,
            failed: 0,
            not_configured: 0,
            skipped_disabled: 0,
          },
          integrationStatus,
        });
        return;
      }

      const { data, error } = await adminClient
        .from('notification_deliveries')
        .select('*')
        .order('created_at', { ascending: false })
        .limit(100);

      if (error) {
        if (isMissingPhase5Schema(error)) {
          res.json({
            migrationRequired: true,
            deliveries: [],
            counts: {
              delivered: 0,
              retrying: 0,
              failed: 0,
              not_configured: 0,
              skipped_disabled: 0,
            },
            integrationStatus,
          });
          return;
        }
        res.status(500).json({ error: 'Unable to load notification delivery logs.' });
        return;
      }

      const deliveries = (data || []) as NotificationDeliveryLog[];
      const counts = {
        delivered: deliveries.filter((d) => d.status === 'delivered').length,
        retrying: deliveries.filter((d) => d.status === 'retrying').length,
        failed: deliveries.filter((d) => d.status === 'failed').length,
        not_configured: deliveries.filter((d) => d.status === 'not_configured').length,
        skipped_disabled: deliveries.filter((d) => d.status === 'skipped_disabled').length,
      };

      res.json({
        migrationRequired: false,
        deliveries,
        counts,
        integrationStatus,
      });
    }
  );

  // 5. Real External Notification Test Trigger (Administrator only, never fakes success)
  app.post(
    '/api/admin/notifications/test',
    requireActiveEmployee,
    requireRole(['Administrator']),
    async (req: AuthenticatedPhase5Request, res: Response) => {
      const actor = req.employee!;
      const adminClient = getAdminClient();
      const recipientEmail =
        typeof req.body?.recipient_email === 'string' && req.body.recipient_email.trim()
          ? req.body.recipient_email.trim()
          : actor.email;

      if (!EMAIL_REGEX.test(recipientEmail)) {
        res.status(400).json({ error: 'Enter a valid recipient email address for the test alert.' });
        return;
      }

      const results = await dispatchConfiguredExternalNotifications(
        {
          eventType: 'NOTIFICATION_TEST_SENT',
          requestRef: 'ADMIN-TEST',
          title: 'TCEMS External Notification Verification Test',
          summary: `Administrator ${actor.full_name} (${actor.employee_code}) triggered a live channel connectivity verification from System Settings.`,
          recipientEmails: [recipientEmail],
          dedupeKey: `ADMIN-TEST:${Date.now()}`,
          forceAllEnabledChannels: true,
          metadata: {
            InitiatedBy: `${actor.full_name} (${actor.employee_code})`,
            Timestamp: new Date().toISOString(),
          },
        },
        adminClient
      );

      let auditRecorded = false;
      if (adminClient) {
        try { await writeAuditLog(adminClient, {
          actor_id: actor.id,
          actor_email: actor.email,
          actor_role: actor.role,
          action: 'NOTIFICATION_TEST_SENT',
          summary: `Triggered external notification connectivity test (Email: ${results[0]?.status}, Slack: ${results[1]?.status}).`,
          new_values: { recipientEmail, results },
          ip_address: getClientIp(req),
        }); auditRecorded = true; } catch { console.error('TCEMS_NOTIFICATION_TEST_AUDIT_FAILED'); }
      }

      res.json({ results, auditRecorded });
    }
  );

  // 6. Manual Retry for Failed / Retrying External Deliveries (Administrator only)
  app.post(
    '/api/admin/notifications/retry',
    requireActiveEmployee,
    requireRole(['Administrator']),
    async (req: AuthenticatedPhase5Request, res: Response) => {
      const adminClient = getAdminClient();
      const actor = req.employee!;
      const deliveryId = typeof req.body?.delivery_id === 'string' ? req.body.delivery_id.trim() : undefined;

      if (deliveryId && !UUID_REGEX.test(deliveryId)) {
        res.status(400).json({ error: 'Invalid delivery identifier.' });
        return;
      }

      if (!adminClient) {
        res.status(503).json({ error: 'Service role configuration is required to retry notification deliveries.' });
        return;
      }

      const outcome = await processPendingNotificationRetries(adminClient, deliveryId);

      let auditRecorded = false;
      try { await writeAuditLog(adminClient, {
        actor_id: actor.id,
        actor_email: actor.email,
        actor_role: actor.role,
        action: 'NOTIFICATION_DELIVERY_RETRIED',
        summary: `Manual notification retry processed ${outcome.processed} record(s) (${outcome.delivered} delivered, ${outcome.failed} failed).`,
        new_values: { deliveryId: deliveryId || 'all_due', ...outcome },
        ip_address: getClientIp(req),
      }); auditRecorded = true; } catch { console.error('TCEMS_NOTIFICATION_RETRY_AUDIT_FAILED'); }

      res.json({ ...outcome, auditRecorded });
    }
  );

  // 7. Authorized Test Data Cleanup Dry-Run Preview (Administrator only; never deletes automatically)
  app.get(
    '/api/admin/cleanup/preview',
    requireActiveEmployee,
    requireRole(['Administrator']),
    async (req: AuthenticatedPhase5Request, res: Response) => {
      const { data, error } = await req.userClient!.rpc('admin_preview_test_data_cleanup_phase5');
      if (error) {
        if (isMissingPhase5Schema(error)) {
          res.status(503).json({
            error: 'Run Migration 009 (009_phase5_notifications_settings_hardening.sql) before running cleanup previews.',
          });
          return;
        }
        res.status(400).json({ error: error.message || 'Unable to generate cleanup preview.' });
        return;
      }

      res.json({ preview: data });
    }
  );

  // 8. Authorized Test Data Cleanup Execution (Administrator only; requires DELETE_TEST_DATA_CONFIRMED)
  app.post(
    '/api/admin/cleanup/execute',
    requireActiveEmployee,
    requireRole(['Administrator']),
    async (req: AuthenticatedPhase5Request, res: Response) => {
      const confirmationPhrase =
        typeof req.body?.confirmation_phrase === 'string' ? req.body.confirmation_phrase.trim() : '';

      if (confirmationPhrase !== 'DELETE_TEST_DATA_CONFIRMED') {
        res.status(400).json({
          error: 'Explicit confirmation phrase DELETE_TEST_DATA_CONFIRMED is required.',
        });
        return;
      }

      const { data, error } = await req.userClient!.rpc('admin_execute_test_data_cleanup_phase5', {
        p_confirmation_phrase: confirmationPhrase,
      });

      if (error) {
        if (isMissingPhase5Schema(error)) {
          res.status(503).json({
            error: 'Run Migration 009 (009_phase5_notifications_settings_hardening.sql) before executing test data cleanup.',
          });
          return;
        }
        res.status(400).json({ error: error.message || 'Unable to execute authorized test data cleanup.' });
        return;
      }

      res.json({ result: data });
    }
  );
}
