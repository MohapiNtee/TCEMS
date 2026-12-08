import React, { useEffect, useState } from 'react';
import { Check, Copy, Database, KeyRound, ShieldAlert, Terminal, X } from 'lucide-react';
import { tcemsApi } from '../lib/api';
import type { PublicSystemConfig } from '../types/tcems';

interface SetupGuideModalProps {
  open: boolean;
  onClose: () => void;
  config: PublicSystemConfig | null;
}

const MIGRATION_OPTIONS = [
  '001_tcems_phase1_schema.sql',
  '002_department_lifecycle.sql',
  '003_inventory_management.sql',
  '004_equipment_requests_and_gate_pass.sql',
  '005_equipment_returns_and_closeout.sql',
  '006_fix_gate_exit_custody.sql',
  '007_reporting_and_analytics.sql',
  '008_reporting_corrections.sql',
  '009_phase5_notifications_settings_hardening.sql',
  '010_phase5_settings_and_cleanup_alignment.sql',
  '011_phase5_schema_reconciliation.sql',
] as const;

export const SetupGuideModal: React.FC<SetupGuideModalProps> = ({ open, onClose, config }) => {
  const [selectedMigration, setSelectedMigration] = useState<string>(MIGRATION_OPTIONS[0]);
  const [sqlText, setSqlText] = useState<string>('');
  const [loadingSql, setLoadingSql] = useState(false);
  const [copiedTarget, setCopiedTarget] = useState<'sql' | 'cli' | 'env' | null>(null);

  useEffect(() => {
    if (!open) return;
    setLoadingSql(true);
    tcemsApi
      .getMigrationSql(selectedMigration)
      .then((text) => setSqlText(text))
      .catch(() => setSqlText(`-- See supabase/migrations/${selectedMigration} in the repository.`))
      .finally(() => setLoadingSql(false));
  }, [open, selectedMigration]);

  if (!open) return null;

  const copyText = async (target: 'sql' | 'cli' | 'env', value: string) => {
    try {
      await navigator.clipboard.writeText(value);
      setCopiedTarget(target);
      setTimeout(() => setCopiedTarget(null), 1800);
    } catch {
      // Clipboard API unavailable
    }
  };

  const envSnippet = `SUPABASE_URL=https://your-project-ref.supabase.co
SUPABASE_ANON_KEY=your-supabase-anon-key
SUPABASE_SERVICE_ROLE_KEY=your-supabase-service-role-key
VITE_SUPABASE_URL=https://your-project-ref.supabase.co
VITE_SUPABASE_ANON_KEY=your-supabase-anon-key
APP_URL=http://localhost:3000`;

  const cliSnippet = `npx tsx scripts/create-first-admin.ts`;

  return (
    <div
      className="fixed inset-0 z-50 flex items-center justify-center bg-[#060B18]/75 p-4 backdrop-blur-xs"
      role="dialog"
      aria-modal="true"
      aria-labelledby="setup-guide-title"
    >
      <div className="flex max-h-[90vh] w-full max-w-3xl flex-col overflow-hidden rounded-xl border border-slate-200 bg-white shadow-2xl">
        <div className="flex items-center justify-between border-b border-slate-200 bg-[#0B1326] px-6 py-4 text-white">
          <div className="flex items-center gap-3">
            <Database className="h-5 w-5 text-blue-400" />
            <div>
              <h2 id="setup-guide-title" className="font-display text-base font-semibold tracking-tight">
                Supabase PostgreSQL & First Administrator Setup
              </h2>
              <p className="text-xs text-slate-300">
                Persistent database, Row Level Security, and secure admin provisioning
              </p>
            </div>
          </div>
          <button
            type="button"
            onClick={onClose}
            className="rounded-lg p-1.5 text-slate-300 transition-colors hover:bg-white/10 hover:text-white focus-visible:outline-2 focus-visible:outline-blue-400"
            aria-label="Close setup guide"
          >
            <X className="h-5 w-5" />
          </button>
        </div>

        <div className="flex-1 space-y-6 overflow-y-auto p-6 text-sm text-slate-700">
          {/* Live Status Summary */}
          <div className="rounded-lg border border-slate-200 bg-slate-50 p-4">
            <div className="flex flex-wrap items-center justify-between gap-2">
              <span className="font-display text-sm font-semibold text-slate-900">
                Environment Readiness
              </span>
              <span
                className={`text-xs font-medium ${
                  config?.configured ? 'text-emerald-700' : 'text-amber-700'
                }`}
              >
                {config?.configured
                  ? config.privilegedConfigured
                    ? 'Supabase Auth & Admin Operations Ready'
                    : 'Supabase Auth Ready (Privileged Admin Key Optional)'
                  : 'Awaiting Supabase URL & Publishable Key'}
              </span>
            </div>
            {!config?.configured && config?.missingKeys?.length ? (
              <p className="mt-2 text-xs text-slate-600">
                Missing required environment variables:{' '}
                <span className="font-mono text-slate-900">{config.missingKeys.join(', ')}</span>
              </p>
            ) : !config?.privilegedConfigured ? (
              <p className="mt-2 text-xs text-slate-600">
                Authentication and RLS-scoped directory access are ready. Privileged server-side account management remains disabled until{' '}
                <span className="font-mono text-slate-900">SUPABASE_SERVICE_ROLE_KEY</span> is configured.
              </p>
            ) : (
              <p className="mt-2 text-xs text-slate-600">
                {config?.hasAnyAdmin
                  ? 'Database connected and initial Administrator account is provisioned.'
                  : 'Database connected, but no Administrator exists yet. Follow Step 3 below to provision the first Administrator.'}
              </p>
            )}
          </div>

          {/* Step 1 */}
          <section className="space-y-2.5">
            <div className="flex items-center justify-between">
              <h3 className="font-display flex items-center gap-2 text-sm font-semibold text-slate-900">
                <KeyRound className="h-4 w-4 text-blue-600" />
                1. Configure Supabase Environment Variables
              </h3>
              <button
                type="button"
                onClick={() => copyText('env', envSnippet)}
                className="inline-flex items-center gap-1.5 rounded-md border border-slate-200 bg-white px-2.5 py-1 text-xs font-medium text-slate-700 transition-colors hover:bg-slate-50 whitespace-nowrap shrink-0"
              >
                {copiedTarget === 'env' ? <Check className="h-3.5 w-3.5 text-emerald-600" /> : <Copy className="h-3.5 w-3.5" />}
                {copiedTarget === 'env' ? 'Copied' : 'Copy Env Template'}
              </button>
            </div>
            <p className="text-xs leading-relaxed text-slate-600">
              Start by setting your Supabase Project URL and publishable/anon key (<span className="font-mono text-slate-900">SUPABASE_URL</span> and <span className="font-mono text-slate-900">SUPABASE_ANON_KEY</span>). <span className="font-mono text-slate-900">SUPABASE_SERVICE_ROLE_KEY</span> is optional during initial setup and is only needed on the server for privileged account-management operations.
            </p>
            <pre className="overflow-x-auto rounded-lg border border-slate-200 bg-[#0B1326] p-3.5 font-mono text-xs text-slate-200">
              {envSnippet}
            </pre>
          </section>

          {/* Step 2 */}
          <section className="space-y-2.5">
            <div className="flex flex-wrap items-center justify-between gap-2">
              <h3 className="font-display flex items-center gap-2 text-sm font-semibold text-slate-900">
                <Database className="h-4 w-4 text-blue-600" />
                2. Run PostgreSQL Schema & Row Level Security Migrations (001–011)
              </h3>
              <div className="flex items-center gap-2">
                <select
                  value={selectedMigration}
                  onChange={(e) => setSelectedMigration(e.target.value)}
                  aria-label="Select SQL migration file"
                  className="rounded-md border border-slate-200 bg-white px-2.5 py-1 font-mono text-xs text-slate-700"
                >
                  {MIGRATION_OPTIONS.map((file) => (
                    <option key={file} value={file}>
                      {file}
                    </option>
                  ))}
                </select>
                <button
                  type="button"
                  onClick={() => copyText('sql', sqlText)}
                  disabled={loadingSql || !sqlText}
                  className="inline-flex items-center gap-1.5 rounded-md border border-slate-200 bg-white px-2.5 py-1 text-xs font-medium text-slate-700 transition-colors hover:bg-slate-50 disabled:opacity-50 whitespace-nowrap shrink-0"
                >
                  {copiedTarget === 'sql' ? <Check className="h-3.5 w-3.5 text-emerald-600" /> : <Copy className="h-3.5 w-3.5" />}
                  {copiedTarget === 'sql' ? 'Copied SQL' : 'Copy Migration SQL'}
                </button>
              </div>
            </div>
            <p className="text-xs leading-relaxed text-slate-600">
              Execute migrations in order (<span className="font-mono text-slate-900">001</span> → <span className="font-mono text-slate-900">011</span>) inside the Supabase SQL Editor. Each migration preserves existing data while enabling full identity, inventory, requisitioning, returns, reporting, and system settings capabilities.
            </p>
            <pre className="max-h-48 overflow-auto rounded-lg border border-slate-200 bg-[#0B1326] p-3.5 font-mono text-[11px] leading-relaxed text-slate-200">
              {loadingSql ? 'Loading migration SQL...' : sqlText}
            </pre>
          </section>

          {/* Step 3 */}
          <section className="space-y-2.5">
            <div className="flex items-center justify-between">
              <h3 className="font-display flex items-center gap-2 text-sm font-semibold text-slate-900">
                <Terminal className="h-4 w-4 text-blue-600" />
                3. Provision the First Administrator (No Public Admin Signup)
              </h3>
              <button
                type="button"
                onClick={() => copyText('cli', cliSnippet)}
                className="inline-flex items-center gap-1.5 rounded-md border border-slate-200 bg-white px-2.5 py-1 text-xs font-medium text-slate-700 transition-colors hover:bg-slate-50 whitespace-nowrap shrink-0"
              >
                {copiedTarget === 'cli' ? <Check className="h-3.5 w-3.5 text-emerald-600" /> : <Copy className="h-3.5 w-3.5" />}
                {copiedTarget === 'cli' ? 'Copied' : 'Copy Command'}
              </button>
            </div>
            <p className="text-xs leading-relaxed text-slate-600">
              Public administrator registration is intentionally disabled. Run the one-time server bootstrap CLI below (it permanently locks once the first Administrator is created) or follow <span className="font-mono text-slate-900">docs/SUPABASE_SETUP.md</span> for manual SQL provisioning.
            </p>
            <pre className="overflow-x-auto rounded-lg border border-slate-200 bg-[#0B1326] p-3.5 font-mono text-xs text-slate-200">
              {cliSnippet}
            </pre>
          </section>

          <div className="flex items-start gap-2.5 rounded-lg border border-blue-200 bg-blue-50/70 p-3.5 text-xs text-slate-700">
            <ShieldAlert className="mt-0.5 h-4 w-4 shrink-0 text-blue-700" />
            <p className="leading-relaxed">
              In Supabase <strong>Authentication → URL Configuration</strong>, add your application URL to <strong>Redirect URLs</strong> so employee password reset emails return seamlessly to TCEMS.
            </p>
          </div>
        </div>

        <div className="flex items-center justify-end border-t border-slate-200 bg-slate-50 px-6 py-3.5">
          <button
            type="button"
            onClick={onClose}
            className="rounded-lg bg-[#0F172A] px-4 py-2 text-xs font-medium text-white transition-colors hover:bg-[#1E293B] whitespace-nowrap shrink-0"
          >
            Close Guide
          </button>
        </div>
      </div>
    </div>
  );
};
