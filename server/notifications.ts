import nodemailer from 'nodemailer';
import type { SupabaseClient } from '@supabase/supabase-js';
import type {
  NotificationDeliveryLog,
  NotificationIntegrationStatus,
  SystemSettings,
} from '../src/types/tcems.ts';

export interface ExternalNotificationPayload {
  eventType: string;
  requestRef: string;
  gatePassNumber?: string | null;
  title: string;
  summary: string;
  recipientEmails?: string[];
  metadata?: Record<string, string>;
  dedupeKey?: string;
  forceAllEnabledChannels?: boolean;
}

export interface ChannelDispatchResult {
  channel: 'email' | 'slack';
  attempted: boolean;
  delivered: boolean;
  status: 'not_configured' | 'failed' | 'delivered' | 'skipped_disabled';
  reason: string;
  providerMessageId?: string | null;
}

const MAX_ATTEMPTS = 4;
const RETRY_BACKOFF_MINUTES = [2, 10, 30, 60];
const ALLOWED_EMAIL_API_HOSTS = new Set(['api.resend.com', 'api.postmarkapp.com', 'api.sendgrid.com']);
const EMAIL_ADDRESS_REGEX = /^[^\s@<>]+@[^\s@<>]+\.[^\s@<>]+$/;

function sanitizeSingleLine(value: string, maxLen = 240): string {
  return value.replace(/[\r\n\t]+/g, ' ').trim().slice(0, maxLen);
}

function escapeHtml(value: string): string {
  return value
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

function buildDedupeKey(
  payload: ExternalNotificationPayload,
  channel: 'email' | 'slack'
): string {
  if (payload.dedupeKey) {
    return `${payload.dedupeKey}:${channel}`.slice(0, 180);
  }
  const bucket = Math.floor(Date.now() / 120_000); // 2-minute idempotency window
  return `${payload.eventType}:${payload.requestRef}:${channel}:${bucket}`.slice(0, 180);
}

function resolveEmailTransportConfig() {
  const smtpHost = (process.env.TCEMS_SMTP_HOST || '').trim();
  const smtpPort = Number(process.env.TCEMS_SMTP_PORT || 587);
  const smtpSecure = String(process.env.TCEMS_SMTP_SECURE || 'false').trim().toLowerCase() === 'true';
  const smtpUser = (process.env.TCEMS_SMTP_USER || '').trim();
  const smtpPass = (process.env.TCEMS_SMTP_PASS || '').trim();
  const smtpFrom = (process.env.TCEMS_SMTP_FROM || '').trim();
  const emailApiKey = (process.env.TCEMS_EMAIL_API_KEY || '').trim();
  const emailApiUrl = (process.env.TCEMS_EMAIL_API_URL || 'https://api.resend.com/emails').trim();

  if (smtpHost && smtpFrom) {
    return {
      mode: 'smtp' as const,
      smtpHost,
      smtpPort: Number.isFinite(smtpPort) && smtpPort > 0 && smtpPort <= 65535 ? smtpPort : 587,
      smtpSecure,
      smtpUser,
      smtpPass,
      smtpFrom,
    };
  }

  if (emailApiKey && smtpFrom) {
    return {
      mode: 'api' as const,
      emailApiKey,
      emailApiUrl,
      smtpFrom,
    };
  }

  return { mode: 'unconfigured' as const };
}

function resolveSlackTransportConfig() {
  const webhookUrl = (process.env.TCEMS_SLACK_WEBHOOK_URL || '').trim();
  const botToken = (process.env.TCEMS_SLACK_BOT_TOKEN || '').trim();
  const channelId = (process.env.TCEMS_SLACK_CHANNEL_ID || '').trim();

  if (webhookUrl) {
    return { mode: 'webhook' as const, webhookUrl };
  }
  if (botToken && channelId) {
    return { mode: 'bot' as const, botToken, channelId };
  }
  return { mode: 'unconfigured' as const, hasBotWithoutChannel: Boolean(botToken && !channelId) };
}

function formatEmailHtml(payload: ExternalNotificationPayload, companyName: string): string {
  const metadataRows = Object.entries(payload.metadata || {})
    .slice(0, 10)
    .map(
      ([k, v]) =>
        `<tr><td style="padding:6px 10px;border-bottom:1px solid #e2e8f0;color:#475569;font-size:12px;">${escapeHtml(
          k
        )}</td><td style="padding:6px 10px;border-bottom:1px solid #e2e8f0;color:#0f172a;font-weight:600;font-size:12px;">${escapeHtml(
          String(v)
        )}</td></tr>`
    )
    .join('');

  return `
    <div style="font-family:'DM Sans',Arial,sans-serif;max-width:600px;margin:0 auto;border:1px solid #e2e8f0;border-radius:8px;overflow:hidden;background:#ffffff;">
      <div style="background:#0f172a;color:#ffffff;padding:18px 22px;">
        <div style="font-size:11px;letter-spacing:0.08em;text-transform:uppercase;color:#93c5fd;">${escapeHtml(
          companyName
        )} · Equipment Governance</div>
        <div style="font-size:16px;font-weight:700;margin-top:4px;">${escapeHtml(payload.title)}</div>
      </div>
      <div style="padding:20px 22px;color:#1e293b;font-size:14px;line-height:1.55;">
        <p style="margin:0 0 12px 0;">${escapeHtml(payload.summary)}</p>
        <div style="background:#f8fafc;border:1px solid #e2e8f0;border-radius:6px;padding:10px 12px;margin-bottom:14px;font-size:12px;">
          <strong>Reference:</strong> ${escapeHtml(payload.requestRef)}
          ${payload.gatePassNumber ? ` &nbsp;|&nbsp; <strong>Gate Pass:</strong> ${escapeHtml(payload.gatePassNumber)}` : ''}
          &nbsp;|&nbsp; <strong>Event:</strong> ${escapeHtml(payload.eventType)}
        </div>
        ${
          metadataRows
            ? `<table style="width:100%;border-collapse:collapse;margin-bottom:12px;">${metadataRows}</table>`
            : ''
        }
        <p style="margin:16px 0 0 0;color:#64748b;font-size:12px;">This is an automated corporate operational notice from TCEMS. Sign in to the system to review or act on the record.</p>
      </div>
    </div>
  `;
}

class CorporateEmailAdapter {
  readonly channel = 'email' as const;

  isConfigured(): boolean {
    return resolveEmailTransportConfig().mode !== 'unconfigured';
  }

  async send(
    payload: ExternalNotificationPayload,
    companyName = 'T-Connect Equipment Management System'
  ): Promise<ChannelDispatchResult> {
    const cfg = resolveEmailTransportConfig();
    if (cfg.mode === 'unconfigured') {
      return {
        channel: 'email',
        attempted: false,
        delivered: false,
        status: 'not_configured',
        reason:
          'Email credentials (TCEMS_SMTP_HOST + TCEMS_SMTP_FROM or TCEMS_EMAIL_API_KEY + TCEMS_SMTP_FROM) are not configured. In-app notification recorded in PostgreSQL.',
      };
    }

    const recipients = Array.from(
      new Set(
        (payload.recipientEmails || [])
          .map((e) => sanitizeSingleLine(e, 180))
          .filter((e) => EMAIL_ADDRESS_REGEX.test(e))
      )
    );

    if (recipients.length === 0) {
      return {
        channel: 'email',
        attempted: false,
        delivered: false,
        status: 'skipped_disabled',
        reason: 'No valid recipient email addresses were supplied for this event.',
      };
    }

    const subject = sanitizeSingleLine(`[TCEMS · ${payload.requestRef}] ${payload.title}`, 180);
    const textBody = `${payload.title}\n\nReference: ${payload.requestRef}${
      payload.gatePassNumber ? `\nGate Pass: ${payload.gatePassNumber}` : ''
    }\nEvent: ${payload.eventType}\n\n${payload.summary}\n`;
    const htmlBody = formatEmailHtml(payload, companyName);

    if (cfg.mode === 'smtp') {
      try {
        const transporter = nodemailer.createTransport({
          host: cfg.smtpHost,
          port: cfg.smtpPort,
          secure: cfg.smtpSecure,
          auth:
            cfg.smtpUser && cfg.smtpPass
              ? { user: cfg.smtpUser, pass: cfg.smtpPass }
              : undefined,
          connectionTimeout: 8000,
          greetingTimeout: 8000,
          socketTimeout: 10000,
        });

        const info = await transporter.sendMail({
          from: cfg.smtpFrom,
          to: recipients.join(', '),
          subject,
          text: textBody,
          html: htmlBody,
        });

        return {
          channel: 'email',
          attempted: true,
          delivered: true,
          status: 'delivered',
          reason: `Delivered via SMTP (${cfg.smtpHost}:${cfg.smtpPort}) to ${recipients.length} recipient(s).`,
          providerMessageId: info.messageId || null,
        };
      } catch (err) {
        return {
          channel: 'email',
          attempted: true,
          delivered: false,
          status: 'failed',
          reason: err instanceof Error ? err.message : 'SMTP delivery failed.',
        };
      }
    }

    // HTTPS Email Provider API (e.g., Resend) with strict outbound host allowlist
    let parsedUrl: URL;
    try {
      parsedUrl = new URL(cfg.emailApiUrl);
    } catch {
      return {
        channel: 'email',
        attempted: false,
        delivered: false,
        status: 'failed',
        reason: 'Configured TCEMS_EMAIL_API_URL is invalid.',
      };
    }

    if (parsedUrl.protocol !== 'https:' || !ALLOWED_EMAIL_API_HOSTS.has(parsedUrl.hostname)) {
      return {
        channel: 'email',
        attempted: false,
        delivered: false,
        status: 'failed',
        reason:
          'TCEMS_EMAIL_API_URL must point to an allowlisted HTTPS email API provider (api.resend.com, api.postmarkapp.com, or api.sendgrid.com).',
      };
    }

    try {
      const response = await fetch(parsedUrl.toString(), {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${cfg.emailApiKey}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({
          from: cfg.smtpFrom,
          to: recipients,
          subject,
          text: textBody,
          html: htmlBody,
        }),
      });

      if (!response.ok) {
        const errBody = await response.text().catch(() => '');
        return {
          channel: 'email',
          attempted: true,
          delivered: false,
          status: 'failed',
          reason: `Email API returned HTTP ${response.status}${errBody ? `: ${errBody.slice(0, 140)}` : ''}.`,
        };
      }

      const json = (await response.json().catch(() => ({}))) as { id?: string };
      return {
        channel: 'email',
        attempted: true,
        delivered: true,
        status: 'delivered',
        reason: `Delivered via HTTPS email API (${parsedUrl.hostname}) to ${recipients.length} recipient(s).`,
        providerMessageId: json.id || null,
      };
    } catch (err) {
      return {
        channel: 'email',
        attempted: true,
        delivered: false,
        status: 'failed',
        reason: err instanceof Error ? err.message : 'Email API request failed.',
      };
    }
  }
}

class CorporateSlackAdapter {
  readonly channel = 'slack' as const;

  isConfigured(): boolean {
    return resolveSlackTransportConfig().mode !== 'unconfigured';
  }

  async send(payload: ExternalNotificationPayload): Promise<ChannelDispatchResult> {
    const cfg = resolveSlackTransportConfig();
    if (cfg.mode === 'unconfigured') {
      return {
        channel: 'slack',
        attempted: false,
        delivered: false,
        status: 'not_configured',
        reason: cfg.hasBotWithoutChannel
          ? 'TCEMS_SLACK_BOT_TOKEN is set, but TCEMS_SLACK_CHANNEL_ID is missing. In-app notification recorded in PostgreSQL.'
          : 'Slack webhook or bot credentials are not configured. In-app notification recorded in PostgreSQL.',
      };
    }

    const messageText = `*TCEMS · ${sanitizeSingleLine(payload.requestRef, 60)}* — *${sanitizeSingleLine(
      payload.title,
      140
    )}*\n${sanitizeSingleLine(payload.summary, 420)}${
      payload.gatePassNumber ? `\nGate Pass: \`${sanitizeSingleLine(payload.gatePassNumber, 40)}\`` : ''
    }`;

    if (cfg.mode === 'webhook') {
      let parsed: URL;
      try {
        parsed = new URL(cfg.webhookUrl);
      } catch {
        return {
          channel: 'slack',
          attempted: false,
          delivered: false,
          status: 'failed',
          reason: 'Configured TCEMS_SLACK_WEBHOOK_URL is not a valid URL.',
        };
      }

      if (parsed.protocol !== 'https:' || parsed.hostname !== 'hooks.slack.com') {
        return {
          channel: 'slack',
          attempted: false,
          delivered: false,
          status: 'failed',
          reason: 'Slack webhook URL must use https://hooks.slack.com.',
        };
      }

      try {
        const response = await fetch(parsed.toString(), {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ text: messageText }),
        });
        if (!response.ok) {
          return {
            channel: 'slack',
            attempted: true,
            delivered: false,
            status: 'failed',
            reason: `Slack webhook returned HTTP ${response.status}.`,
          };
        }
        return {
          channel: 'slack',
          attempted: true,
          delivered: true,
          status: 'delivered',
          reason: 'Delivered to configured Slack incoming webhook.',
        };
      } catch (err) {
        return {
          channel: 'slack',
          attempted: true,
          delivered: false,
          status: 'failed',
          reason: err instanceof Error ? err.message : 'Slack webhook request failed.',
        };
      }
    }

    // Slack Bot Web API (strict https://slack.com/api/chat.postMessage)
    try {
      const response = await fetch('https://slack.com/api/chat.postMessage', {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${cfg.botToken}`,
          'Content-Type': 'application/json; charset=utf-8',
        },
        body: JSON.stringify({
          channel: cfg.channelId,
          text: messageText,
        }),
      });

      const body = (await response.json().catch(() => ({}))) as {
        ok?: boolean;
        error?: string;
        ts?: string;
      };
      if (!response.ok || !body.ok) {
        return {
          channel: 'slack',
          attempted: true,
          delivered: false,
          status: 'failed',
          reason: `Slack API error: ${body.error || `HTTP ${response.status}`}.`,
        };
      }
      return {
        channel: 'slack',
        attempted: true,
        delivered: true,
        status: 'delivered',
        reason: `Delivered to Slack channel ${cfg.channelId}.`,
        providerMessageId: body.ts || null,
      };
    } catch (err) {
      return {
        channel: 'slack',
        attempted: true,
        delivered: false,
        status: 'failed',
        reason: err instanceof Error ? err.message : 'Slack Bot API request failed.',
      };
    }
  }
}

export const emailNotificationAdapter = new CorporateEmailAdapter();
export const slackNotificationAdapter = new CorporateSlackAdapter();

export function getNotificationIntegrationStatus(): NotificationIntegrationStatus {
  const emailCfg = resolveEmailTransportConfig();
  const slackCfg = resolveSlackTransportConfig();

  const smtpHost = Boolean((process.env.TCEMS_SMTP_HOST || '').trim());
  const smtpFrom = Boolean((process.env.TCEMS_SMTP_FROM || '').trim());
  const smtpAuth = Boolean(
    (process.env.TCEMS_SMTP_USER || '').trim() && (process.env.TCEMS_SMTP_PASS || '').trim()
  );
  const emailApiKey = Boolean((process.env.TCEMS_EMAIL_API_KEY || '').trim());

  const webhookUrl = Boolean((process.env.TCEMS_SLACK_WEBHOOK_URL || '').trim());
  const botToken = Boolean((process.env.TCEMS_SLACK_BOT_TOKEN || '').trim());
  const channelId = Boolean((process.env.TCEMS_SLACK_CHANNEL_ID || '').trim());

  return {
    inApp: {
      enabled: true,
      persistent: true,
      channel: 'supabase_notifications',
    },
    email: {
      configured: emailCfg.mode !== 'unconfigured',
      transport: emailCfg.mode,
      provider:
        emailCfg.mode === 'smtp'
          ? 'Corporate SMTP Relay (Nodemailer)'
          : emailCfg.mode === 'api'
            ? 'HTTPS Email Delivery API'
            : 'Corporate SMTP / Email API',
      requiredEnvVars: ['TCEMS_SMTP_HOST', 'TCEMS_SMTP_FROM', 'TCEMS_EMAIL_API_KEY'],
      statusMessage:
        emailCfg.mode === 'smtp'
          ? `SMTP relay configured (${emailCfg.smtpHost}:${emailCfg.smtpPort}).`
          : emailCfg.mode === 'api'
            ? 'HTTPS Email API configured with server-side key.'
            : 'Not configured. Persistent in-app notifications remain active without simulated external emails.',
      configuredKeys: {
        smtpHost,
        smtpFrom,
        smtpAuth,
        emailApiKey,
      },
    },
    slack: {
      configured: slackCfg.mode !== 'unconfigured',
      transport: slackCfg.mode,
      provider:
        slackCfg.mode === 'webhook'
          ? 'Slack Incoming Webhook'
          : slackCfg.mode === 'bot'
            ? 'Slack Bot Web API'
            : 'Slack Incoming Webhook / Bot API',
      requiredEnvVars: ['TCEMS_SLACK_WEBHOOK_URL', 'TCEMS_SLACK_BOT_TOKEN', 'TCEMS_SLACK_CHANNEL_ID'],
      statusMessage:
        slackCfg.mode === 'webhook'
          ? 'Slack incoming webhook configured via server secret.'
          : slackCfg.mode === 'bot'
            ? 'Slack Bot API and target channel configured via server secrets.'
            : slackCfg.hasBotWithoutChannel
              ? 'Bot token detected, awaiting TCEMS_SLACK_CHANNEL_ID.'
              : 'Not configured. Persistent in-app notifications remain active without simulated Slack messages.',
      configuredKeys: {
        webhookUrl,
        botToken,
        channelId,
      },
    },
  };
}

let cachedAdminClientForRetries: SupabaseClient | null = null;
let retryTimerStarted = false;

export function registerNotificationRetryClient(adminClient: SupabaseClient | null) {
  cachedAdminClientForRetries = adminClient;
  if (adminClient && !retryTimerStarted) {
    retryTimerStarted = true;
    const timer = setInterval(() => {
      if (cachedAdminClientForRetries) {
        void processPendingNotificationRetries(cachedAdminClientForRetries);
      }
    }, 60_000);
    if (typeof timer.unref === 'function') {
      timer.unref();
    }
  }
}

async function loadSystemSettingsSafe(adminClient: SupabaseClient | null): Promise<Partial<SystemSettings> | null> {
  if (!adminClient) return null;
  try {
    const { data, error } = await adminClient
      .from('system_settings')
      .select(
        'company_name,email_notifications_enabled,slack_notifications_enabled,notification_event_preferences'
      )
      .eq('id', 1)
      .maybeSingle();
    if (error || !data) return null;
    return data as Partial<SystemSettings>;
  } catch {
    return null;
  }
}

function isChannelEnabledForEvent(
  settings: Partial<SystemSettings> | null,
  eventType: string,
  channel: 'email' | 'slack',
  forceAllEnabledChannels?: boolean
): boolean {
  if (!settings) return true;
  if (channel === 'email' && settings.email_notifications_enabled === false) return false;
  if (channel === 'slack' && settings.slack_notifications_enabled === false) return false;
  if (forceAllEnabledChannels) return true;
  const prefs = settings.notification_event_preferences;
  if (!prefs || typeof prefs !== 'object') return true;
  const eventPref = prefs[eventType];
  if (!eventPref || typeof eventPref !== 'object') return true;
  return eventPref[channel] !== false;
}

async function recordAndExecuteChannel(
  payload: ExternalNotificationPayload,
  channel: 'email' | 'slack',
  adminClient: SupabaseClient | null,
  settings: Partial<SystemSettings> | null
): Promise<ChannelDispatchResult> {
  const companyName = settings?.company_name || 'T-Connect Equipment Management System';
  const enabled = isChannelEnabledForEvent(
    settings,
    payload.eventType,
    channel,
    payload.forceAllEnabledChannels
  );
  const dedupeKey = buildDedupeKey(payload, channel);

  if (!enabled) {
    const skipped: ChannelDispatchResult = {
      channel,
      attempted: false,
      delivered: false,
      status: 'skipped_disabled',
      reason: `External ${channel} delivery is disabled in System Settings for ${payload.eventType}.`,
    };
    await persistDeliveryRecord(adminClient, payload, channel, dedupeKey, skipped);
    return skipped;
  }

  // Deduplicate if this exact delivery key already succeeded
  if (adminClient) {
    const { data: existing } = await adminClient
      .from('notification_deliveries')
      .select('id,status,last_error,provider_message_id')
      .eq('dedupe_key', dedupeKey)
      .maybeSingle();

    if (existing && existing.status === 'delivered') {
      return {
        channel,
        attempted: false,
        delivered: true,
        status: 'delivered',
        reason: 'Already delivered for this event deduplication key.',
        providerMessageId: existing.provider_message_id,
      };
    }
  }

  const result =
    channel === 'email'
      ? await emailNotificationAdapter.send(payload, companyName)
      : await slackNotificationAdapter.send(payload);

  await persistDeliveryRecord(adminClient, payload, channel, dedupeKey, result);
  return result;
}

async function persistDeliveryRecord(
  adminClient: SupabaseClient | null,
  payload: ExternalNotificationPayload,
  channel: 'email' | 'slack',
  dedupeKey: string,
  result: ChannelDispatchResult
) {
  if (!adminClient) return;
  try {
    const recipientSummary =
      channel === 'email'
        ? (payload.recipientEmails || []).slice(0, 6).join(', ') || 'No recipients'
        : 'Corporate Slack Channel';

    const dbStatus =
      result.status === 'delivered'
        ? 'delivered'
        : result.status === 'not_configured'
          ? 'not_configured'
          : result.status === 'skipped_disabled'
            ? 'skipped_disabled'
            : 'retrying';

    const nextRetryAt =
      dbStatus === 'retrying'
        ? new Date(Date.now() + RETRY_BACKOFF_MINUTES[0] * 60_000).toISOString()
        : null;

    const { error } = await adminClient.from('notification_deliveries').upsert(
      {
        dedupe_key: dedupeKey,
        event_type: payload.eventType,
        channel,
        record_ref: payload.requestRef,
        gate_pass_number: payload.gatePassNumber ?? null,
        title: payload.title,
        summary: payload.summary,
        recipient_summary: recipientSummary.slice(0, 240),
        payload: {
          recipientEmails: payload.recipientEmails || [],
          metadata: payload.metadata || {},
        },
        status: dbStatus,
        attempts: result.attempted ? 1 : 0,
        max_attempts: MAX_ATTEMPTS,
        next_retry_at: nextRetryAt,
        last_error: result.delivered ? null : result.reason,
        provider_message_id: result.providerMessageId ?? null,
        delivered_at: result.delivered ? new Date().toISOString() : null,
        updated_at: new Date().toISOString(),
      },
      { onConflict: 'dedupe_key' }
    );

    if (error && error.code !== '42P01') {
      console.error('Failed to persist notification delivery:', error.message);
    }
  } catch (err) {
    console.error('Notification delivery persistence warning:', err instanceof Error ? err.message : err);
  }
}

export async function dispatchConfiguredExternalNotifications(
  payload: ExternalNotificationPayload,
  adminClient?: SupabaseClient | null
): Promise<ChannelDispatchResult[]> {
  const client = adminClient ?? cachedAdminClientForRetries;
  if (client) {
    registerNotificationRetryClient(client);
  }
  const settings = await loadSystemSettingsSafe(client);
  return Promise.all([
    recordAndExecuteChannel(payload, 'email', client, settings),
    recordAndExecuteChannel(payload, 'slack', client, settings),
  ]);
}

export async function processPendingNotificationRetries(
  adminClient: SupabaseClient,
  targetDeliveryId?: string
): Promise<{ processed: number; delivered: number; failed: number }> {
  let query = adminClient
    .from('notification_deliveries')
    .select('*')
    .order('created_at', { ascending: true })
    .limit(20);

  if (targetDeliveryId) {
    query = query.eq('id', targetDeliveryId);
  } else {
    query = query
      .eq('status', 'retrying')
      .lte('next_retry_at', new Date().toISOString());
  }

  const { data: rows, error } = await query;
  if (error || !rows || rows.length === 0) {
    return { processed: 0, delivered: 0, failed: 0 };
  }

  const settings = await loadSystemSettingsSafe(adminClient);
  const companyName = settings?.company_name || 'T-Connect Equipment Management System';
  let deliveredCount = 0;
  let failedCount = 0;

  for (const row of rows as NotificationDeliveryLog[]) {
    const rawPayload = (row.payload || {}) as {
      recipientEmails?: string[];
      metadata?: Record<string, string>;
    };
    const retryPayload: ExternalNotificationPayload = {
      eventType: row.event_type,
      requestRef: row.record_ref,
      gatePassNumber: row.gate_pass_number,
      title: row.title,
      summary: row.summary,
      recipientEmails: Array.isArray(rawPayload.recipientEmails) ? rawPayload.recipientEmails : [],
      metadata: rawPayload.metadata || {},
    };

    const result =
      row.channel === 'email'
        ? await emailNotificationAdapter.send(retryPayload, companyName)
        : await slackNotificationAdapter.send(retryPayload);

    const nextAttempts = (row.attempts || 0) + (result.attempted ? 1 : 0);
    const exhausted = nextAttempts >= (row.max_attempts || MAX_ATTEMPTS);

    let nextStatus: NotificationDeliveryLog['status'];
    let nextRetryAt: string | null = null;
    if (result.delivered) {
      nextStatus = 'delivered';
      deliveredCount += 1;
    } else if (result.status === 'not_configured') {
      nextStatus = 'not_configured';
    } else if (result.status === 'skipped_disabled') {
      nextStatus = 'skipped_disabled';
    } else if (exhausted) {
      nextStatus = 'failed';
      failedCount += 1;
    } else {
      nextStatus = 'retrying';
      const backoffIdx = Math.min(nextAttempts, RETRY_BACKOFF_MINUTES.length - 1);
      nextRetryAt = new Date(Date.now() + RETRY_BACKOFF_MINUTES[backoffIdx] * 60_000).toISOString();
      failedCount += 1;
    }

    await adminClient
      .from('notification_deliveries')
      .update({
        status: nextStatus,
        attempts: nextAttempts,
        next_retry_at: nextRetryAt,
        last_error: result.delivered ? null : result.reason,
        provider_message_id: result.providerMessageId ?? row.provider_message_id,
        delivered_at: result.delivered ? new Date().toISOString() : null,
        updated_at: new Date().toISOString(),
      })
      .eq('id', row.id);
  }

  return {
    processed: rows.length,
    delivered: deliveredCount,
    failed: failedCount,
  };
}
