import React, { useCallback, useEffect, useState } from 'react';
import { motion } from 'motion/react';
import {
  AlertTriangle,
  Bell,
  Building2,
  CheckCircle2,
  Clock,
  Image as ImageIcon,
  Mail,
  MessageSquare,
  RefreshCw,
  RotateCw,
  Save,
  Send,
  ShieldAlert,
  ShieldCheck,
  Trash2,
  Upload,
} from 'lucide-react';
import { tcemsApi } from '../lib/api';
import { formatDateTime } from '../lib/roles';
import { BrandMark } from './BrandMark';
import { ConfirmDialog } from './ConfirmDialog';
import type {
  Employee,
  NotificationDeliveryLog,
  NotificationIntegrationStatus,
  SystemDateFormat,
  SystemSettings,
  TestCleanupPreview,
  TestCleanupResult,
} from '../types/tcems';

interface SystemSettingsViewProps {
  token: string;
  currentUser: Employee;
  onBrandingUpdated?: () => Promise<void> | void;
}

type SettingsTab = 'branding' | 'notifications' | 'deliveries' | 'cleanup';

const TIMEZONE_OPTIONS = [
  'Africa/Maseru',
  'Africa/Johannesburg',
  'Africa/Nairobi',
  'Africa/Lagos',
  'Africa/Cairo',
  'UTC',
  'Europe/London',
];

const EVENT_PREFERENCE_ROWS: Array<{ key: string; label: string; description: string }> = [
  { key: 'REQUEST_SUBMITTED', label: 'Request Submitted / Reopened', description: 'Alerts Stock Controllers & approvers on requisition intake.' },
  { key: 'STOCK_VERIFIED', label: 'Stock Verified', description: 'Routes verified requests to Finance Manager approval.' },
  { key: 'FINANCE_APPROVED', label: 'Finance Approved', description: 'Routes Stage-1 approved requests to Managing Director.' },
  { key: 'MD_APPROVED_GATE_PASS', label: 'MD Approved & Gate Pass Issued', description: 'Notifies Requester & Security Officers for gate dispatch.' },
  { key: 'EQUIPMENT_RELEASED', label: 'Equipment Released at Gate', description: 'Confirms physical custody exit from warehouse.' },
  { key: 'REQUEST_REJECTED', label: 'Request Rejected', description: 'Notifies Requester with mandatory rejection reason.' },
  { key: 'REQUEST_CANCELLED', label: 'Request Cancelled', description: 'Confirms cancellation and stock reservation release.' },
  { key: 'RETURN_INITIATED', label: 'Return Initiated', description: 'Alerts Security Officers for gate return arrival.' },
  { key: 'RETURN_SECURITY_VERIFIED', label: 'Return Security Verified', description: 'Routes returned items to Stock Controller inspection.' },
  { key: 'RETURN_COMPLETED', label: 'Return Completed Clean', description: 'Notifies Requester, Finance & MD on closed return.' },
  { key: 'RETURN_DISCREPANCY', label: 'Return Discrepancy Recorded', description: 'Escalates missing/damaged units to Finance & MD.' },
  { key: 'RETURN_DISCREPANCY_RESOLVED', label: 'Discrepancy Resolved', description: 'Confirms recovered equipment reconciliation.' },
  { key: 'EQUIPMENT_INSTALLED', label: 'Installation Recorded', description: 'Records field deployment details by Technician.' },
  { key: 'EQUIPMENT_ACTIVATED', label: 'Service Activated', description: 'Confirms live customer service activation milestone.' },
  { key: 'RETURN_OVERDUE', label: 'Overdue Return Alert', description: 'Alerts custodians when expected return dates pass.' },
];

export const SystemSettingsView: React.FC<SystemSettingsViewProps> = ({
  token,
  currentUser,
  onBrandingUpdated,
}) => {
  const [activeTab, setActiveTab] = useState<SettingsTab>('branding');
  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);
  const [migrationRequired, setMigrationRequired] = useState(false);
  const [settings, setSettings] = useState<SystemSettings | null>(null);
  const [integrationStatus, setIntegrationStatus] = useState<NotificationIntegrationStatus | null>(null);
  const [deliveries, setDeliveries] = useState<NotificationDeliveryLog[]>([]);
  const [deliveryCounts, setDeliveryCounts] = useState({
    delivered: 0,
    retrying: 0,
    failed: 0,
    not_configured: 0,
    skipped_disabled: 0,
  });

  const [errorMsg, setErrorMsg] = useState<string | null>(null);
  const [successMsg, setSuccessMsg] = useState<string | null>(null);

  // Test notification controls
  const [testEmail, setTestEmail] = useState(currentUser.email);
  const [testingNotifications, setTestingNotifications] = useState(false);
  const [retryingId, setRetryingId] = useState<string | null>(null);

  // Cleanup controls
  const [cleanupPreview, setCleanupPreview] = useState<TestCleanupPreview | null>(null);
  const [loadingPreview, setLoadingPreview] = useState(false);
  const [cleanupDialogOpen, setCleanupDialogOpen] = useState(false);
  const [executingCleanup, setExecutingCleanup] = useState(false);
  const [cleanupResult, setCleanupResult] = useState<TestCleanupResult | null>(null);

  const loadSettings = useCallback(async () => {
    setLoading(true);
    setErrorMsg(null);
    try {
      const [settingsRes, deliveriesRes] = await Promise.all([
        tcemsApi.getAdminSystemSettings(token),
        tcemsApi.getNotificationDeliveries(token),
      ]);
      setSettings(settingsRes.settings);
      setIntegrationStatus(settingsRes.integrationStatus);
      setMigrationRequired(Boolean(settingsRes.migrationRequired || deliveriesRes.migrationRequired));
      setDeliveries(deliveriesRes.deliveries || []);
      setDeliveryCounts(deliveriesRes.counts);
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : 'Unable to load system settings.');
    } finally {
      setLoading(false);
    }
  }, [token]);

  useEffect(() => {
    loadSettings();
  }, [loadSettings]);

  const handleSaveSettings = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!settings) return;
    setSaving(true);
    setErrorMsg(null);
    setSuccessMsg(null);
    try {
      const res = await tcemsApi.updateAdminSystemSettings(token, {
        company_name: settings.company_name,
        company_short_name: settings.company_short_name,
        company_email: settings.company_email,
        company_phone: settings.company_phone,
        company_address: settings.company_address,
        company_website: settings.company_website,
        company_logo_url: settings.company_logo_url,
        include_logo_in_documents: settings.include_logo_in_documents,
        document_header_subtitle: settings.document_header_subtitle,
        document_footer_text: settings.document_footer_text,
        system_timezone: settings.system_timezone,
        date_format: settings.date_format,
        email_notifications_enabled: settings.email_notifications_enabled,
        slack_notifications_enabled: settings.slack_notifications_enabled,
        overdue_reminder_frequency_hours: settings.overdue_reminder_frequency_hours,
        overdue_escalation_days: settings.overdue_escalation_days,
        notification_event_preferences: settings.notification_event_preferences,
      });
      setSettings(res.settings);
      setIntegrationStatus(res.integrationStatus);
      setSuccessMsg('System configuration and corporate branding updated and audited.');
      await onBrandingUpdated?.();
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : 'Failed to save system settings.');
    } finally {
      setSaving(false);
    }
  };

  const handleLogoUpload = (e: React.ChangeEvent<HTMLInputElement>) => {
    const file = e.target.files?.[0];
    if (!file || !settings) return;
    setErrorMsg(null);

    if (!['image/png', 'image/jpeg', 'image/jpg', 'image/webp'].includes(file.type)) {
      setErrorMsg('Logo must be a PNG, JPEG, or WebP raster image (SVG uploads are blocked for document & XSS safety).');
      return;
    }
    if (file.size > 250 * 1024) {
      setErrorMsg('Logo image file must be 250 KB or smaller.');
      return;
    }

    const reader = new FileReader();
    reader.onload = () => {
      const result = typeof reader.result === 'string' ? reader.result : '';
      if (result) {
        setSettings((prev) =>
          prev ? { ...prev, company_logo_url: result, include_logo_in_documents: true } : prev
        );
      }
    };
    reader.readAsDataURL(file);
  };

  const handleToggleEventPref = (
    eventKey: string,
    channel: 'in_app' | 'email' | 'slack'
  ) => {
    if (!settings) return;
    const current = settings.notification_event_preferences?.[eventKey] || {
      in_app: true,
      email: true,
      slack: true,
    };
    setSettings({
      ...settings,
      notification_event_preferences: {
        ...settings.notification_event_preferences,
        [eventKey]: {
          ...current,
          [channel]: !current[channel],
        },
      },
    });
  };

  const handleSendTest = async () => {
    setTestingNotifications(true);
    setErrorMsg(null);
    setSuccessMsg(null);
    try {
      const res = await tcemsApi.sendTestExternalNotification(token, testEmail.trim());
      const summaryText = res.results
        .map((r) => `${r.channel.toUpperCase()}: ${r.status} (${r.reason})`)
        .join(' · ');
      setSuccessMsg(`Live connectivity check completed — ${summaryText}${res.auditRecorded ? "" : " — Audit report failed; contact an administrator. Do not repeat solely for this warning."}`);
      const deliveriesRes = await tcemsApi.getNotificationDeliveries(token);
      setDeliveries(deliveriesRes.deliveries || []);
      setDeliveryCounts(deliveriesRes.counts);
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : 'Test alert failed.');
    } finally {
      setTestingNotifications(false);
    }
  };

  const handleRetryDelivery = async (deliveryId?: string) => {
    setRetryingId(deliveryId || 'all');
    setErrorMsg(null);
    setSuccessMsg(null);
    try {
      const res = await tcemsApi.retryNotificationDelivery(token, deliveryId);
      setSuccessMsg(
        `Retry processed ${res.processed} delivery record(s): ${res.delivered} delivered, ${res.failed} failed.${res.auditRecorded ? "" : " Audit report failed; contact an administrator. Do not repeat solely for this warning."}`
      );
      const deliveriesRes = await tcemsApi.getNotificationDeliveries(token);
      setDeliveries(deliveriesRes.deliveries || []);
      setDeliveryCounts(deliveriesRes.counts);
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : 'Unable to retry delivery.');
    } finally {
      setRetryingId(null);
    }
  };

  const handleLoadCleanupPreview = async () => {
    setLoadingPreview(true);
    setErrorMsg(null);
    setCleanupResult(null);
    try {
      const res = await tcemsApi.previewTestDataCleanup(token);
      setCleanupPreview(res.preview);
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : 'Unable to preview cleanup counts.');
    } finally {
      setLoadingPreview(false);
    }
  };

  const handleExecuteCleanup = async () => {
    setExecutingCleanup(true);
    setErrorMsg(null);
    setSuccessMsg(null);
    try {
      const res = await tcemsApi.executeTestDataCleanup(token, 'DELETE_TEST_DATA_CONFIRMED');
      setCleanupResult(res.result);
      setCleanupDialogOpen(false);
      setCleanupPreview(null);
      setSuccessMsg(
        `Authorized cleanup completed cleanly. Preserved ${res.result.preserved_administrators} Administrator(s), ${res.result.preserved_departments} Department(s), and ${res.result.preserved_audit_logs} Audit Log records.`
      );
      await loadSettings();
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : 'Cleanup execution failed.');
    } finally {
      setExecutingCleanup(false);
    }
  };

  return (
    <motion.div
      initial={{ opacity: 0, y: 6 }}
      animate={{ opacity: 1, y: 0 }}
      transition={{ duration: 0.2 }}
      className="space-y-6"
    >
      {/* Header */}
      <div className="flex flex-col justify-between gap-4 rounded-xl border border-slate-200 bg-white p-6 sm:flex-row sm:items-center">
        <div>
          <p className="text-xs font-semibold tracking-wider text-blue-700 uppercase">
            System Governance & Production Readiness
          </p>
          <h1 className="font-display mt-1 text-xl font-semibold text-slate-900">
            System Settings & Notification Integrations
          </h1>
          <p className="mt-1 text-xs text-slate-600">
            Configure corporate document branding, operational timezone, SMTP/Slack delivery rules, retry queues, and authorized pre-launch cleanup.
          </p>
        </div>

        <button
          type="button"
          onClick={loadSettings}
          disabled={loading}
          className="inline-flex items-center gap-1.5 rounded-lg border border-slate-200 bg-white px-3.5 py-2 text-xs font-medium text-slate-700 hover:bg-slate-50 whitespace-nowrap shrink-0"
        >
          <RefreshCw className={`h-3.5 w-3.5 ${loading ? 'animate-spin' : ''}`} />
          Refresh State
        </button>
      </div>

      {migrationRequired && (
        <div className="flex items-start gap-3 rounded-xl border border-amber-200 bg-amber-50 p-4 text-xs text-amber-900">
          <ShieldAlert className="mt-0.5 h-4 w-4 shrink-0 text-amber-700" />
          <div>
            <p className="font-semibold">Migration 009 Required</p>
            <p className="mt-0.5 text-amber-800">
              Run <span className="font-mono font-medium">supabase/migrations/009_phase5_notifications_settings_hardening.sql</span> in Supabase SQL Editor to persist branding settings, delivery logs, and authorized cleanup routines.
            </p>
          </div>
        </div>
      )}

      {errorMsg && (
        <div role="alert" className="flex items-start gap-2.5 rounded-lg border border-red-200 bg-red-50 p-3.5 text-xs text-red-800">
          <AlertTriangle className="mt-0.5 h-4 w-4 shrink-0" />
          <span>{errorMsg}</span>
        </div>
      )}

      {successMsg && (
        <div className="flex items-start gap-2.5 rounded-lg border border-emerald-200 bg-emerald-50 p-3.5 text-xs text-emerald-800">
          <CheckCircle2 className="mt-0.5 h-4 w-4 shrink-0" />
          <span>{successMsg}</span>
        </div>
      )}

      {/* Navigation Tabs */}
      <div className="flex flex-wrap gap-2 border-b border-slate-200 pb-3">
        {[
          { id: 'branding' as const, label: 'Branding, Documents & Timezone', icon: Building2 },
          { id: 'notifications' as const, label: 'Notification Channels & Policy', icon: Bell },
          { id: 'deliveries' as const, label: `Delivery Queue (${deliveries.length})`, icon: Send },
          { id: 'cleanup' as const, label: 'Data Hygiene & Readiness', icon: ShieldCheck },
        ].map((tab) => {
          const Icon = tab.icon;
          const active = activeTab === tab.id;
          return (
            <button
              key={tab.id}
              type="button"
              onClick={() => setActiveTab(tab.id)}
              className={`inline-flex items-center gap-2 rounded-lg px-3.5 py-2 text-xs font-medium transition-colors ${
                active
                  ? 'bg-[#0F172A] text-white'
                  : 'border border-slate-200 bg-white text-slate-700 hover:bg-slate-50'
              }`}
            >
              <Icon className="h-3.5 w-3.5" />
              {tab.label}
            </button>
          );
        })}
      </div>

      {/* TAB 1: BRANDING, DOCUMENTS & TIMEZONE */}
      {activeTab === 'branding' && settings && (
        <form onSubmit={handleSaveSettings} className="space-y-6">
          <div className="grid grid-cols-1 gap-6 lg:grid-cols-12">
            <div className="space-y-4 rounded-xl border border-slate-200 bg-white p-6 lg:col-span-8">
              <h2 className="font-display text-sm font-semibold text-slate-900">
                Corporate Identity & Export Footers
              </h2>

              <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">
                <div>
                  <label className="mb-1 block text-xs font-medium text-slate-700">
                    Company Full Name *
                  </label>
                  <input
                    type="text"
                    required
                    minLength={2}
                    maxLength={120}
                    value={settings.company_name}
                    onChange={(e) => setSettings({ ...settings, company_name: e.target.value })}
                    className="h-10 w-full rounded-lg border border-slate-200 px-3 text-sm focus:border-blue-600 focus:outline-none"
                  />
                </div>
                <div>
                  <label className="mb-1 block text-xs font-medium text-slate-700">
                    Short Name / Header Label *
                  </label>
                  <input
                    type="text"
                    required
                    minLength={2}
                    maxLength={40}
                    value={settings.company_short_name}
                    onChange={(e) => setSettings({ ...settings, company_short_name: e.target.value })}
                    className="h-10 w-full rounded-lg border border-slate-200 px-3 text-sm focus:border-blue-600 focus:outline-none"
                  />
                </div>
                <div>
                  <label className="mb-1 block text-xs font-medium text-slate-700">
                    Official Contact Email
                  </label>
                  <input
                    type="email"
                    value={settings.company_email}
                    onChange={(e) => setSettings({ ...settings, company_email: e.target.value })}
                    className="h-10 w-full rounded-lg border border-slate-200 px-3 text-sm focus:border-blue-600 focus:outline-none"
                  />
                </div>
                <div>
                  <label className="mb-1 block text-xs font-medium text-slate-700">
                    Official Contact Phone
                  </label>
                  <input
                    type="text"
                    value={settings.company_phone}
                    onChange={(e) => setSettings({ ...settings, company_phone: e.target.value })}
                    className="h-10 w-full rounded-lg border border-slate-200 px-3 text-sm focus:border-blue-600 focus:outline-none"
                  />
                </div>
                <div className="sm:col-span-2">
                  <label className="mb-1 block text-xs font-medium text-slate-700">
                    Headquarters Address
                  </label>
                  <input
                    type="text"
                    value={settings.company_address}
                    onChange={(e) => setSettings({ ...settings, company_address: e.target.value })}
                    className="h-10 w-full rounded-lg border border-slate-200 px-3 text-sm focus:border-blue-600 focus:outline-none"
                  />
                </div>
                <div className="sm:col-span-2">
                  <label className="mb-1 block text-xs font-medium text-slate-700">
                    Document Header Subtitle
                  </label>
                  <input
                    type="text"
                    value={settings.document_header_subtitle}
                    onChange={(e) => setSettings({ ...settings, document_header_subtitle: e.target.value })}
                    className="h-10 w-full rounded-lg border border-slate-200 px-3 text-sm focus:border-blue-600 focus:outline-none"
                  />
                </div>
                <div className="sm:col-span-2">
                  <label className="mb-1 block text-xs font-medium text-slate-700">
                    Official Document & Report Footer Text
                  </label>
                  <input
                    type="text"
                    value={settings.document_footer_text}
                    onChange={(e) => setSettings({ ...settings, document_footer_text: e.target.value })}
                    className="h-10 w-full rounded-lg border border-slate-200 px-3 text-sm focus:border-blue-600 focus:outline-none"
                  />
                </div>
              </div>

              <div className="grid grid-cols-1 gap-4 border-t border-slate-100 pt-4 sm:grid-cols-2">
                <div>
                  <label className="mb-1 flex items-center gap-1.5 text-xs font-medium text-slate-700">
                    <Clock className="h-3.5 w-3.5 text-slate-500" />
                    System Reporting Timezone (Default: Africa/Maseru)
                  </label>
                  <select
                    value={settings.system_timezone}
                    onChange={(e) => setSettings({ ...settings, system_timezone: e.target.value })}
                    className="h-10 w-full rounded-lg border border-slate-200 bg-white px-3 text-sm focus:border-blue-600 focus:outline-none"
                  >
                    {TIMEZONE_OPTIONS.map((tz) => (
                      <option key={tz} value={tz}>
                        {tz}
                      </option>
                    ))}
                  </select>
                </div>
                <div>
                  <label className="mb-1 block text-xs font-medium text-slate-700">
                    Date Display Format
                  </label>
                  <select
                    value={settings.date_format}
                    onChange={(e) =>
                      setSettings({ ...settings, date_format: e.target.value as SystemDateFormat })
                    }
                    className="h-10 w-full rounded-lg border border-slate-200 bg-white px-3 text-sm focus:border-blue-600 focus:outline-none"
                  >
                    <option value="YYYY-MM-DD">ISO (YYYY-MM-DD)</option>
                    <option value="DD/MM/YYYY">DD/MM/YYYY</option>
                    <option value="MMM D, YYYY">MMM D, YYYY</option>
                  </select>
                </div>
              </div>
            </div>

            {/* Logo Upload & Document Header Preview */}
            <div className="space-y-4 rounded-xl border border-slate-200 bg-white p-6 lg:col-span-4">
              <h2 className="font-display flex items-center gap-2 text-sm font-semibold text-slate-900">
                <ImageIcon className="h-4 w-4 text-blue-600" />
                Corporate Logo & Document Stamp
              </h2>

              <div className="rounded-lg border border-slate-200 bg-[#080E1F] p-4 text-white">
                <div className="flex items-center gap-3">
                  <BrandMark
                    tone="light"
                    size={36}
                    logoUrl={settings.include_logo_in_documents ? settings.company_logo_url : null}
                  />
                  <div className="min-w-0">
                    <p className="truncate text-xs font-semibold">{settings.company_short_name}</p>
                    <p className="truncate text-[11px] text-slate-300">
                      {settings.document_header_subtitle}
                    </p>
                  </div>
                </div>
              </div>

              <div>
                <label className="mb-1.5 block text-xs font-medium text-slate-700">
                  Upload PNG/JPEG/WebP Logo (Max 250 KB)
                </label>
                <label className="flex cursor-pointer items-center justify-center gap-2 rounded-lg border border-dashed border-slate-300 bg-slate-50 px-3 py-2.5 text-xs font-medium text-slate-700 hover:bg-slate-100">
                  <Upload className="h-3.5 w-3.5 text-blue-600" />
                  Select Logo Image
                  <input
                    type="file"
                    accept="image/png,image/jpeg,image/webp"
                    onChange={handleLogoUpload}
                    className="hidden"
                  />
                </label>
              </div>

              <div>
                <label className="mb-1 block text-xs font-medium text-slate-700">
                  Or HTTPS Logo URL
                </label>
                <input
                  type="text"
                  value={settings.company_logo_url}
                  onChange={(e) => setSettings({ ...settings, company_logo_url: e.target.value })}
                  placeholder="https://cdn.t-connect.co.ls/logo.png"
                  className="h-9 w-full rounded-lg border border-slate-200 px-3 text-xs font-mono focus:border-blue-600 focus:outline-none"
                />
              </div>

              <label className="flex items-center gap-2.5 text-xs text-slate-700">
                <input
                  type="checkbox"
                  checked={settings.include_logo_in_documents}
                  onChange={(e) =>
                    setSettings({ ...settings, include_logo_in_documents: e.target.checked })
                  }
                  className="h-4 w-4 rounded border-slate-300 text-blue-600"
                />
                Include logo on Gate Pass, Return, Installation & Report PDFs
              </label>

              {settings.company_logo_url && (
                <button
                  type="button"
                  onClick={() =>
                    setSettings({ ...settings, company_logo_url: '', include_logo_in_documents: false })
                  }
                  className="text-xs font-medium text-red-600 hover:text-red-700"
                >
                  Clear custom logo
                </button>
              )}
            </div>
          </div>

          <div className="flex justify-end">
            <button
              type="submit"
              disabled={saving}
              className="inline-flex items-center gap-2 rounded-lg bg-[#2563EB] px-5 py-2.5 text-xs font-semibold text-white hover:bg-[#1D4ED8] disabled:opacity-60"
            >
              <Save className="h-4 w-4" />
              {saving ? 'Saving Settings...' : 'Save System Configuration'}
            </button>
          </div>
        </form>
      )}

      {/* TAB 2: NOTIFICATION CHANNELS & POLICY */}
      {activeTab === 'notifications' && settings && (
        <form onSubmit={handleSaveSettings} className="space-y-6">
          <div className="grid grid-cols-1 gap-6 lg:grid-cols-2">
            {/* Email Integration Status */}
            <div className="rounded-xl border border-slate-200 bg-white p-6 space-y-4">
              <div className="flex items-start justify-between gap-3">
                <div className="flex items-center gap-2.5">
                  <Mail className="h-5 w-5 text-blue-600" />
                  <div>
                    <h3 className="font-display text-sm font-semibold text-slate-900">
                      Corporate Email Relay (SMTP / HTTPS API)
                    </h3>
                    <p className="text-xs text-slate-500">
                      {integrationStatus?.email.provider}
                    </p>
                  </div>
                </div>
                <span
                  className={`rounded-md px-2 py-1 text-[11px] font-semibold ${
                    integrationStatus?.email.configured
                      ? 'bg-emerald-50 text-emerald-700 border border-emerald-200'
                      : 'bg-amber-50 text-amber-800 border border-amber-200'
                  }`}
                >
                  {integrationStatus?.email.configured ? 'Configured' : 'Not Configured'}
                </span>
              </div>
              <p className="text-xs leading-relaxed text-slate-600">
                {integrationStatus?.email.statusMessage}
              </p>
              <label className="flex items-center gap-2.5 border-t border-slate-100 pt-3 text-xs font-medium text-slate-800">
                <input
                  type="checkbox"
                  checked={settings.email_notifications_enabled}
                  onChange={(e) =>
                    setSettings({ ...settings, email_notifications_enabled: e.target.checked })
                  }
                  className="h-4 w-4 rounded border-slate-300 text-blue-600"
                />
                Enable outbound corporate email dispatches when server credentials are set
              </label>
            </div>

            {/* Slack Integration Status */}
            <div className="rounded-xl border border-slate-200 bg-white p-6 space-y-4">
              <div className="flex items-start justify-between gap-3">
                <div className="flex items-center gap-2.5">
                  <MessageSquare className="h-5 w-5 text-blue-600" />
                  <div>
                    <h3 className="font-display text-sm font-semibold text-slate-900">
                      Slack Workspace Alerting
                    </h3>
                    <p className="text-xs text-slate-500">
                      {integrationStatus?.slack.provider}
                    </p>
                  </div>
                </div>
                <span
                  className={`rounded-md px-2 py-1 text-[11px] font-semibold ${
                    integrationStatus?.slack.configured
                      ? 'bg-emerald-50 text-emerald-700 border border-emerald-200'
                      : 'bg-amber-50 text-amber-800 border border-amber-200'
                  }`}
                >
                  {integrationStatus?.slack.configured ? 'Configured' : 'Not Configured'}
                </span>
              </div>
              <p className="text-xs leading-relaxed text-slate-600">
                {integrationStatus?.slack.statusMessage}
              </p>
              <label className="flex items-center gap-2.5 border-t border-slate-100 pt-3 text-xs font-medium text-slate-800">
                <input
                  type="checkbox"
                  checked={settings.slack_notifications_enabled}
                  onChange={(e) =>
                    setSettings({ ...settings, slack_notifications_enabled: e.target.checked })
                  }
                  className="h-4 w-4 rounded border-slate-300 text-blue-600"
                />
                Enable outbound Slack channel dispatches when webhook or bot token is set
              </label>
            </div>
          </div>

          {/* Overdue Policy & Live Test Trigger */}
          <div className="grid grid-cols-1 gap-6 lg:grid-cols-2">
            <div className="rounded-xl border border-slate-200 bg-white p-6 space-y-4">
              <h3 className="font-display text-sm font-semibold text-slate-900">
                Overdue Return Reminder Cadence
              </h3>
              <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">
                <div>
                  <label className="mb-1 block text-xs font-medium text-slate-700">
                    Reminder Frequency (Hours)
                  </label>
                  <input
                    type="number"
                    min={1}
                    max={168}
                    value={settings.overdue_reminder_frequency_hours}
                    onChange={(e) =>
                      setSettings({
                        ...settings,
                        overdue_reminder_frequency_hours: Math.max(1, Math.min(168, Number(e.target.value) || 24)),
                      })
                    }
                    className="h-10 w-full rounded-lg border border-slate-200 px-3 text-sm tabular-nums"
                  />
                </div>
                <div>
                  <label className="mb-1 block text-xs font-medium text-slate-700">
                    Management Escalation Threshold (Days)
                  </label>
                  <input
                    type="number"
                    min={1}
                    max={90}
                    value={settings.overdue_escalation_days}
                    onChange={(e) =>
                      setSettings({
                        ...settings,
                        overdue_escalation_days: Math.max(1, Math.min(90, Number(e.target.value) || 7)),
                      })
                    }
                    className="h-10 w-full rounded-lg border border-slate-200 px-3 text-sm tabular-nums"
                  />
                </div>
              </div>
            </div>

            <div className="rounded-xl border border-slate-200 bg-white p-6 space-y-4">
              <h3 className="font-display text-sm font-semibold text-slate-900">
                Verify Live External Notification Channels
              </h3>
              <p className="text-xs text-slate-600">
                Sends a real test message to configured Email & Slack transports and records exact status without simulating delivery.
              </p>
              <div className="flex flex-wrap gap-2">
                <input
                  type="email"
                  value={testEmail}
                  onChange={(e) => setTestEmail(e.target.value)}
                  placeholder="admin@t-connect.co.ls"
                  className="h-10 min-w-[220px] flex-1 rounded-lg border border-slate-200 px-3 text-xs"
                />
                <button
                  type="button"
                  onClick={handleSendTest}
                  disabled={testingNotifications}
                  className="inline-flex h-10 items-center gap-1.5 rounded-lg bg-[#0F172A] px-4 text-xs font-medium text-white hover:bg-[#1E293B] disabled:opacity-60 whitespace-nowrap"
                >
                  <Send className="h-3.5 w-3.5" />
                  {testingNotifications ? 'Testing...' : 'Send Live Test'}
                </button>
              </div>
            </div>
          </div>

          {/* Per-event Channel Matrix */}
          <div className="rounded-xl border border-slate-200 bg-white overflow-hidden">
            <div className="border-b border-slate-200 px-6 py-4">
              <h3 className="font-display text-sm font-semibold text-slate-900">
                Workflow Event Notification Matrix
              </h3>
              <p className="text-xs text-slate-500">
                Control which operational events trigger external Email or Slack notifications. In-app database alerts remain active for governance accountability.
              </p>
            </div>
            <div className="overflow-x-auto">
              <table className="w-full text-left text-xs">
                <thead className="bg-slate-50 text-slate-600">
                  <tr>
                    <th className="px-5 py-3 font-semibold">Operational Event</th>
                    <th className="px-4 py-3 text-center font-semibold">In-App</th>
                    <th className="px-4 py-3 text-center font-semibold">Email</th>
                    <th className="px-4 py-3 text-center font-semibold">Slack</th>
                  </tr>
                </thead>
                <tbody className="divide-y divide-slate-100">
                  {EVENT_PREFERENCE_ROWS.map((row) => {
                    const pref = settings.notification_event_preferences?.[row.key] || {
                      in_app: true,
                      email: true,
                      slack: true,
                    };
                    return (
                      <tr key={row.key} className="hover:bg-slate-50/70">
                        <td className="px-5 py-3">
                          <p className="font-medium text-slate-900">{row.label}</p>
                          <p className="text-[11px] text-slate-500">{row.description}</p>
                        </td>
                        <td className="px-4 py-3 text-center">
                          <input
                            type="checkbox"
                            checked={pref.in_app !== false}
                            onChange={() => handleToggleEventPref(row.key, 'in_app')}
                            aria-label={`${row.label} in-app notifications`}
                            className="h-4 w-4 rounded border-slate-300 text-blue-600"
                          />
                        </td>
                        <td className="px-4 py-3 text-center">
                          <input
                            type="checkbox"
                            checked={pref.email !== false}
                            onChange={() => handleToggleEventPref(row.key, 'email')}
                            aria-label={`${row.label} email notifications`}
                            className="h-4 w-4 rounded border-slate-300 text-blue-600"
                          />
                        </td>
                        <td className="px-4 py-3 text-center">
                          <input
                            type="checkbox"
                            checked={pref.slack !== false}
                            onChange={() => handleToggleEventPref(row.key, 'slack')}
                            aria-label={`${row.label} slack notifications`}
                            className="h-4 w-4 rounded border-slate-300 text-blue-600"
                          />
                        </td>
                      </tr>
                    );
                  })}
                </tbody>
              </table>
            </div>
          </div>

          <div className="flex justify-end">
            <button
              type="submit"
              disabled={saving}
              className="inline-flex items-center gap-2 rounded-lg bg-[#2563EB] px-5 py-2.5 text-xs font-semibold text-white hover:bg-[#1D4ED8] disabled:opacity-60"
            >
              <Save className="h-4 w-4" />
              {saving ? 'Saving Preferences...' : 'Save Notification Preferences'}
            </button>
          </div>
        </form>
      )}

      {/* TAB 3: DELIVERY LOGS & RETRIES */}
      {activeTab === 'deliveries' && (
        <div className="space-y-5">
          <div className="grid grid-cols-2 gap-4 sm:grid-cols-5">
            {[
              { label: 'Delivered', count: deliveryCounts.delivered, color: 'text-emerald-700' },
              { label: 'Retrying', count: deliveryCounts.retrying, color: 'text-amber-700' },
              { label: 'Failed', count: deliveryCounts.failed, color: 'text-red-700' },
              { label: 'Not Configured', count: deliveryCounts.not_configured, color: 'text-slate-600' },
              { label: 'Skipped (Disabled)', count: deliveryCounts.skipped_disabled, color: 'text-slate-500' },
            ].map((card) => (
              <div key={card.label} className="rounded-xl border border-slate-200 bg-white p-4">
                <p className="text-xs text-slate-500">{card.label}</p>
                <p className={`font-display mt-1 text-2xl font-semibold tabular-nums ${card.color}`}>
                  {card.count}
                </p>
              </div>
            ))}
          </div>

          <div className="rounded-xl border border-slate-200 bg-white overflow-hidden">
            <div className="flex flex-wrap items-center justify-between gap-3 border-b border-slate-200 px-6 py-4">
              <div>
                <h3 className="font-display text-sm font-semibold text-slate-900">
                  External Notification Delivery Ledger
                </h3>
                <p className="text-xs text-slate-500">
                  Deduplicated channel attempts with exponential retry scheduling and exact provider diagnostics.
                </p>
              </div>
              <button
                type="button"
                onClick={() => handleRetryDelivery()}
                disabled={retryingId !== null}
                className="inline-flex items-center gap-1.5 rounded-lg border border-slate-200 bg-white px-3 py-1.5 text-xs font-medium text-slate-700 hover:bg-slate-50 disabled:opacity-50"
              >
                <RotateCw className={`h-3.5 w-3.5 ${retryingId === 'all' ? 'animate-spin' : ''}`} />
                Process Due Retries
              </button>
            </div>

            {deliveries.length === 0 ? (
              <div className="p-10 text-center text-xs text-slate-500">
                No external notification deliveries recorded yet. Trigger a test alert or submit an operational workflow action to record delivery telemetry.
              </div>
            ) : (
              <div className="overflow-x-auto">
                <table className="w-full text-left text-xs">
                  <thead className="bg-slate-50 text-slate-600">
                    <tr>
                      <th className="px-4 py-3 font-semibold">Timestamp</th>
                      <th className="px-4 py-3 font-semibold">Channel</th>
                      <th className="px-4 py-3 font-semibold">Event / Ref</th>
                      <th className="px-4 py-3 font-semibold">Status</th>
                      <th className="px-4 py-3 font-semibold">Attempts</th>
                      <th className="px-4 py-3 font-semibold">Diagnostics</th>
                      <th className="px-4 py-3 text-right font-semibold">Action</th>
                    </tr>
                  </thead>
                  <tbody className="divide-y divide-slate-100">
                    {deliveries.map((d) => (
                      <tr key={d.id} className="hover:bg-slate-50/60">
                        <td className="px-4 py-3 font-mono text-[11px] text-slate-600 whitespace-nowrap">
                          {formatDateTime(d.created_at)}
                        </td>
                        <td className="px-4 py-3 font-medium uppercase text-slate-800">{d.channel}</td>
                        <td className="px-4 py-3">
                          <p className="font-medium text-slate-900">{d.event_type}</p>
                          <p className="font-mono text-[11px] text-slate-500">{d.record_ref}</p>
                        </td>
                        <td className="px-4 py-3">
                          <span
                            className={`inline-block rounded px-2 py-0.5 text-[11px] font-semibold ${
                              d.status === 'delivered'
                                ? 'bg-emerald-50 text-emerald-700'
                                : d.status === 'retrying'
                                  ? 'bg-amber-50 text-amber-800'
                                  : d.status === 'failed'
                                    ? 'bg-red-50 text-red-700'
                                    : 'bg-slate-100 text-slate-600'
                            }`}
                          >
                            {d.status}
                          </span>
                        </td>
                        <td className="px-4 py-3 font-mono text-slate-700 tabular-nums">
                          {d.attempts}/{d.max_attempts}
                        </td>
                        <td className="max-w-xs px-4 py-3 text-[11px] text-slate-600">
                          {d.last_error || (d.provider_message_id ? `Message ID: ${d.provider_message_id}` : 'Delivered successfully')}
                        </td>
                        <td className="px-4 py-3 text-right">
                          {(d.status === 'retrying') && (
                            <button
                              type="button"
                              onClick={() => handleRetryDelivery(d.id)}
                              disabled={retryingId !== null}
                              className="rounded-md border border-slate-200 px-2.5 py-1 text-[11px] font-medium text-slate-700 hover:bg-slate-100"
                            >
                              Retry
                            </button>
                          )}
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )}
          </div>
        </div>
      )}

      {/* TAB 4: DATA HYGIENE & PRE-PRODUCTION CLEANUP */}
      {activeTab === 'cleanup' && (
        <div className="space-y-6">
          <div className="rounded-xl border border-slate-200 bg-white p-6 space-y-4">
            <div className="flex flex-wrap items-start justify-between gap-4">
              <div className="max-w-2xl space-y-1.5">
                <h3 className="font-display text-sm font-semibold text-slate-900">
                  Authorized Test Data Cleanup (Pre-Production Cutover)
                </h3>
                <p className="text-xs leading-relaxed text-slate-600">
                  TCEMS never deletes operational data or test accounts automatically. When transitioning from UAT/testing to live production, an Administrator can run a dry-run count preview and explicitly authorize transactional cleanup while strictly preserving <strong>Departments</strong>, <strong>Administrator Accounts</strong>, <strong>System Settings</strong>, and the <strong>Immutable Audit Trail</strong>.
                </p>
              </div>
              <button
                type="button"
                onClick={handleLoadCleanupPreview}
                disabled={loadingPreview}
                className="inline-flex items-center gap-2 rounded-lg bg-[#0F172A] px-4 py-2 text-xs font-medium text-white hover:bg-[#1E293B] disabled:opacity-60 whitespace-nowrap"
              >
                <RefreshCw className={`h-3.5 w-3.5 ${loadingPreview ? 'animate-spin' : ''}`} />
                {loadingPreview ? 'Inspecting...' : 'Run Dry-Run Preview'}
              </button>
            </div>

            {cleanupPreview && (
              <div className="space-y-4 border-t border-slate-100 pt-4">
                <div className="grid grid-cols-2 gap-3 sm:grid-cols-4">
                  <div className="rounded-lg border border-slate-200 bg-slate-50 p-3">
                    <p className="text-[11px] text-slate-500">Non-Admin Employees</p>
                    <p className="font-mono mt-1 text-lg font-semibold text-slate-900 tabular-nums">
                      {cleanupPreview.eligible_non_admin_employees}
                    </p>
                  </div>
                  <div className="rounded-lg border border-slate-200 bg-slate-50 p-3">
                    <p className="text-[11px] text-slate-500">Inventory Asset Records</p>
                    <p className="font-mono mt-1 text-lg font-semibold text-slate-900 tabular-nums">
                      {cleanupPreview.equipment_items_count}
                    </p>
                  </div>
                  <div className="rounded-lg border border-slate-200 bg-slate-50 p-3">
                    <p className="text-[11px] text-slate-500">Requests / Gate Passes</p>
                    <p className="font-mono mt-1 text-lg font-semibold text-slate-900 tabular-nums">
                      {cleanupPreview.equipment_requests_count} / {cleanupPreview.digital_gate_passes_count}
                    </p>
                  </div>
                  <div className="rounded-lg border border-slate-200 bg-slate-50 p-3">
                    <p className="text-[11px] text-slate-500">Returns / Installations</p>
                    <p className="font-mono mt-1 text-lg font-semibold text-slate-900 tabular-nums">
                      {cleanupPreview.equipment_returns_count} / {cleanupPreview.equipment_installations_count}
                    </p>
                  </div>
                </div>

                <div className="rounded-lg border border-emerald-200 bg-emerald-50/70 p-3.5 text-xs text-emerald-900">
                  <strong>Preserved Permanently:</strong> {cleanupPreview.preserved_administrators} Administrator(s), {cleanupPreview.preserved_departments} Department(s), and {cleanupPreview.preserved_audit_logs} immutable Audit Log entries.
                </div>

                <div className="flex justify-end">
                  <button
                    type="button"
                    onClick={() => setCleanupDialogOpen(true)}
                    className="inline-flex items-center gap-2 rounded-lg bg-red-600 px-4 py-2 text-xs font-semibold text-white hover:bg-red-700"
                  >
                    <Trash2 className="h-3.5 w-3.5" />
                    Authorize Cleanup Execution
                  </button>
                </div>
              </div>
            )}

            {cleanupResult && (
              <div className="rounded-lg border border-emerald-200 bg-emerald-50 p-4 text-xs text-emerald-900">
                <p className="font-semibold">Cleanup Executed & Audited at {formatDateTime(cleanupResult.executed_at)}</p>
                <p className="mt-1">
                  Removed {cleanupResult.deleted_requests} request(s), {cleanupResult.deleted_returns} return(s), {cleanupResult.deleted_installations} installation(s), {cleanupResult.deleted_equipment_items} inventory item(s), and {cleanupResult.deleted_non_admin_employees} non-admin employee record(s). Preserved {cleanupResult.preserved_audit_logs} audit entries.
                </p>
              </div>
            )}
          </div>

          <ConfirmDialog
            open={cleanupDialogOpen}
            title="Authorize Test-Data Cleanup"
            description="This action removes operational equipment records, requests, gate passes, returns, installations, notifications, and non-Administrator employee profiles while preserving Departments, Administrator accounts, System Settings, and Audit Logs. Ensure a fresh PostgreSQL backup exists before proceeding."
            confirmLabel="Execute Cleanup"
            tone="danger"
            requireTypedPhrase="DELETE_TEST_DATA_CONFIRMED"
            busy={executingCleanup}
            onConfirm={handleExecuteCleanup}
            onCancel={() => setCleanupDialogOpen(false)}
          />
        </div>
      )}
    </motion.div>
  );
};
