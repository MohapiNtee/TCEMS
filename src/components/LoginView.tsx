import React, { useState } from 'react';
import { motion } from 'motion/react';
import { ArrowRight, CheckCircle2, Database, Eye, EyeOff, KeyRound, Lock, Mail, ShieldCheck, AlertCircle } from 'lucide-react';
import type { SupabaseClient } from '@supabase/supabase-js';
import { BrandMark } from './BrandMark';
import { SetupGuideModal } from './SetupGuideModal';
import { tcemsApi } from '../lib/api';
import type { PublicSystemConfig, SystemBranding } from '../types/tcems';

export type AuthScreenMode = 'login' | 'forgot-password' | 'update-password';

interface LoginViewProps {
  supabase: SupabaseClient | null;
  config: PublicSystemConfig | null;
  branding?: SystemBranding | null;
  mode: AuthScreenMode;
  onModeChange: (mode: AuthScreenMode) => void;
  externalError: string | null;
  onClearExternalError: () => void;
  onPasswordUpdated: () => Promise<void>;
}

export const LoginView: React.FC<LoginViewProps> = ({
  supabase,
  config,
  branding,
  mode,
  onModeChange,
  externalError,
  onClearExternalError,
  onPasswordUpdated,
}) => {
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [newPassword, setNewPassword] = useState('');
  const [confirmPassword, setConfirmPassword] = useState('');
  const [showPassword, setShowPassword] = useState(false);
  const [submitting, setSubmitting] = useState(false);
  const [errorMsg, setErrorMsg] = useState<string | null>(null);
  const [successMsg, setSuccessMsg] = useState<string | null>(null);
  const [setupOpen, setSetupOpen] = useState(false);
  const [imageFailed, setImageFailed] = useState(false);

  const activeError = externalError || errorMsg;

  const handleLogin = async (e: React.FormEvent) => {
    e.preventDefault();
    onClearExternalError();
    setErrorMsg(null);
    setSuccessMsg(null);

    if (!supabase || !config?.configured) {
      setErrorMsg('Supabase authentication is not connected yet. Open the Setup Guide below to configure your database.');
      return;
    }

    const cleanEmail = email.trim().toLowerCase();
    if (!cleanEmail || !password) {
      setErrorMsg('Enter your corporate email address and password.');
      return;
    }

    setSubmitting(true);
    try {
      const { error } = await supabase.auth.signInWithPassword({
        email: cleanEmail,
        password,
      });
      if (error) {
        setErrorMsg(error.message || 'Invalid credentials or account access blocked.');
      }
    } catch {
      setErrorMsg('Unable to reach authentication service. Try again.');
    } finally {
      setSubmitting(false);
    }
  };

  const handleForgotPassword = async (e: React.FormEvent) => {
    e.preventDefault();
    onClearExternalError();
    setErrorMsg(null);
    setSuccessMsg(null);

    if (!supabase || !config?.configured) {
      setErrorMsg('Supabase authentication is not connected yet. Configure Supabase first to send password reset links.');
      return;
    }

    const cleanEmail = email.trim().toLowerCase();
    if (!cleanEmail) {
      setErrorMsg('Enter your corporate email address to receive a recovery link.');
      return;
    }

    setSubmitting(true);
    try {
      const redirectTo = window.location.origin;
      const { error } = await supabase.auth.resetPasswordForEmail(cleanEmail, {
        redirectTo,
      });
      if (error) {
        setErrorMsg(error.message);
        return;
      }
      // Record audit event if employee exists (response is non-disclosing)
      await tcemsApi.auditPasswordResetRequest(cleanEmail).catch(() => undefined);
      setSuccessMsg(
        'If an active T-Connect employee account matches that address, a password recovery link has been dispatched.'
      );
    } catch {
      setErrorMsg('Unable to request password recovery at this time.');
    } finally {
      setSubmitting(false);
    }
  };

  const handleUpdateRecoveredPassword = async (e: React.FormEvent) => {
    e.preventDefault();
    onClearExternalError();
    setErrorMsg(null);
    setSuccessMsg(null);

    if (!supabase) return;
    if (newPassword.length < 12) {
      setErrorMsg('New password must be at least 12 characters long.');
      return;
    }
    if (newPassword !== confirmPassword) {
      setErrorMsg('Passwords do not match.');
      return;
    }

    setSubmitting(true);
    try {
      const { error } = await supabase.auth.updateUser({ password: newPassword });
      if (error) {
        setErrorMsg(error.message);
        return;
      }
      await onPasswordUpdated();
    } catch {
      setErrorMsg('Could not update password. Request a new recovery link.');
    } finally {
      setSubmitting(false);
    }
  };

  return (
    <div className="min-h-screen w-full bg-[#F8FAFC] lg:grid lg:grid-cols-12 lg:items-stretch">
      {/* Left Architectural Technology Panel */}
      <aside className="relative flex flex-col justify-between overflow-hidden bg-[#070E1F] px-8 py-10 text-white lg:col-span-6 xl:col-span-7 lg:px-14 lg:py-12">
        {/* Background generated asset + measured navy scrim */}
        {!imageFailed ? (
          <img
            src="/src/assets/images/login_tech_prism_1796380593741.jpg"
            alt="T-Connect precision hardware and optical infrastructure"
            referrerPolicy="no-referrer"
            onError={() => setImageFailed(true)}
            className="pointer-events-none absolute inset-0 h-full w-full object-cover object-center opacity-55"
          />
        ) : null}
        <div
          aria-hidden="true"
          className="pointer-events-none absolute inset-0 bg-gradient-to-br from-[#060C1A]/95 via-[#0B1733]/80 to-[#11244D]/70"
        />
        <div aria-hidden="true" className="bg-enterprise-grid pointer-events-none absolute inset-0 opacity-60" />

        {/* Top Wordmark */}
        <div className="relative z-10 flex items-center justify-between">
          <div className="flex items-center gap-3">
            <BrandMark
              tone="light"
              size={34}
              logoUrl={branding?.company_logo_url}
              alt={branding?.company_name || 'T-Connect'}
            />
            <div>
              <span className="font-display block text-base font-semibold tracking-tight text-white">
                {branding?.company_short_name || 'T-Connect'}
              </span>
              <span className="block text-xs text-blue-200/80">
                {branding?.company_name || 'Equipment Management System'}
              </span>
            </div>
          </div>
          <span className="font-mono text-xs text-blue-200/75 tabular-nums">
            Enterprise Identity & Custody
          </span>
        </div>

        {/* Center Editorial Hero */}
        <motion.div
          initial={{ opacity: 0, y: 12 }}
          animate={{ opacity: 1, y: 0 }}
          transition={{ duration: 0.45, ease: [0.16, 1, 0.3, 1] }}
          className="relative z-10 my-12 max-w-xl space-y-6 lg:my-0"
        >
          <p className="text-xs font-medium tracking-wider text-blue-300 uppercase">
            Enterprise Equipment Governance
          </p>
          <h1 className="font-display text-3xl font-semibold tracking-tight text-balance text-white sm:text-4xl lg:text-[2.65rem] lg:leading-[1.12]">
            Controlled infrastructure access across every T-Connect department.
          </h1>
          <p className="max-w-lg text-sm leading-relaxed text-slate-300 sm:text-base">
            Centralized employee identity, role-based operational dashboards, universal departmental request eligibility, and an immutable security audit ledger enforced at the PostgreSQL layer.
          </p>

          <div className="grid grid-cols-1 gap-4 border-t border-white/12 pt-6 sm:grid-cols-3">
            <div>
              <p className="font-mono text-lg font-semibold text-white tabular-nums">7 Roles</p>
              <p className="mt-0.5 text-xs text-slate-300">Server & RLS enforced RBAC matrix</p>
            </div>
            <div>
              <p className="font-mono text-lg font-semibold text-white tabular-nums">100%</p>
              <p className="mt-0.5 text-xs text-slate-300">Departments permitted to request gear</p>
            </div>
            <div>
              <p className="font-mono text-lg font-semibold text-white tabular-nums">Immutable</p>
              <p className="mt-0.5 text-xs text-slate-300">Append-only permission audit trail</p>
            </div>
          </div>
        </motion.div>

        {/* Bottom Quiet Footer */}
        <div className="relative z-10 flex flex-wrap items-center justify-between gap-4 border-t border-white/10 pt-5 text-xs text-slate-400">
          <span>T-Connect Corporate Infrastructure</span>
          <span>PostgreSQL Row Level Security · Zero Public Registration</span>
        </div>
      </aside>

      {/* Right Auth Workspace */}
      <main className="flex flex-col justify-between px-6 py-10 sm:px-12 lg:col-span-6 xl:col-span-5 lg:px-14 lg:py-12">
        <div className="flex items-center justify-between">
          <span className="font-mono text-xs text-slate-500">TCEMS Portal</span>
          <button
            type="button"
            onClick={() => setSetupOpen(true)}
            className="inline-flex items-center gap-1.5 text-xs font-medium text-blue-700 transition-colors hover:text-blue-800 whitespace-nowrap shrink-0"
          >
            <Database className="h-3.5 w-3.5" />
            Database & First-Admin Guide
          </button>
        </div>

        <motion.div
          key={mode}
          initial={{ opacity: 0, y: 8 }}
          animate={{ opacity: 1, y: 0 }}
          transition={{ duration: 0.25, ease: [0.16, 1, 0.3, 1] }}
          className="mx-auto my-10 w-full max-w-md"
        >
          {/* Connection Status Notice when Supabase URL/key isn't connected or first admin isn't created */}
          {config && !config.configured && (
            <div className="mb-6 rounded-xl border border-amber-200 bg-amber-50/80 p-4 text-xs text-amber-950">
              <div className="flex items-start gap-2.5">
                <Database className="mt-0.5 h-4 w-4 shrink-0 text-amber-700" />
                <div className="space-y-1.5">
                  <p className="font-display font-semibold text-amber-950">
                    Supabase Connection Required
                  </p>
                  <p className="leading-relaxed text-amber-900">
                    Authentication and PostgreSQL access require your Supabase URL and publishable key (<span className="font-mono">SUPABASE_URL</span> &amp; <span className="font-mono">SUPABASE_ANON_KEY</span>).
                  </p>
                  <button
                    type="button"
                    onClick={() => setSetupOpen(true)}
                    className="font-medium text-blue-700 underline underline-offset-4 hover:text-blue-800"
                  >
                    View migration &amp; configuration instructions
                  </button>
                </div>
              </div>
            </div>
          )}

          {config?.configured && config.hasAnyAdmin === false && (
            <div className="mb-6 rounded-xl border border-blue-200 bg-blue-50/80 p-4 text-xs text-slate-800">
              <div className="flex items-start gap-2.5">
                <ShieldCheck className="mt-0.5 h-4 w-4 shrink-0 text-blue-700" />
                <div className="space-y-1.5">
                  <p className="font-display font-semibold text-slate-900">
                    Provision Your First Administrator
                  </p>
                  <p className="leading-relaxed text-slate-700">
                    Supabase is connected, and no Administrator exists yet. Follow the secure CLI or SQL guide to create the initial Administrator account.
                  </p>
                  <button
                    type="button"
                    onClick={() => setSetupOpen(true)}
                    className="font-medium text-blue-700 underline underline-offset-4 hover:text-blue-800"
                  >
                    Open First-Admin Instructions
                  </button>
                </div>
              </div>
            </div>
          )}

          {config?.configured && !config.privilegedConfigured && (
            <div className="mb-6 rounded-xl border border-slate-200 bg-white p-4 text-xs text-slate-700">
              <div className="flex items-start gap-2.5">
                <ShieldCheck className="mt-0.5 h-4 w-4 shrink-0 text-blue-700" />
                <div className="space-y-1">
                  <p className="font-display font-semibold text-slate-900">
                    Authentication Ready · Standard Mode
                  </p>
                  <p className="leading-relaxed text-slate-600">
                    Sign-in is active using your Supabase URL and publishable key. Privileged account-management actions remain disabled until <span className="font-mono text-slate-800">SUPABASE_SERVICE_ROLE_KEY</span> is configured.
                  </p>
                </div>
              </div>
            </div>
          )}

          {/* Mode Heading */}
          <div className="mb-7 space-y-2">
            <h2 className="font-display text-2xl font-semibold tracking-tight text-slate-900">
              {mode === 'login' && 'Sign in to TCEMS'}
              {mode === 'forgot-password' && 'Reset corporate password'}
              {mode === 'update-password' && 'Set a new password'}
            </h2>
            <p className="text-sm text-slate-600">
              {mode === 'login' && 'Use your administrator-provisioned T-Connect credentials.'}
              {mode === 'forgot-password' && 'Receive a secure recovery link at your corporate email address.'}
              {mode === 'update-password' && 'Choose a strong password of at least 12 characters to complete recovery.'}
            </p>
          </div>

          {activeError && (
            <div
              role="alert"
              className="mb-5 flex items-start gap-2.5 rounded-lg border border-red-200 bg-red-50 px-3.5 py-3 text-xs text-red-800"
            >
              <AlertCircle className="mt-0.5 h-4 w-4 shrink-0 text-red-600" />
              <span className="leading-relaxed">{activeError}</span>
            </div>
          )}

          {successMsg && (
            <div
              role="status"
              className="mb-5 flex items-start gap-2.5 rounded-lg border border-emerald-200 bg-emerald-50 px-3.5 py-3 text-xs text-emerald-900"
            >
              <CheckCircle2 className="mt-0.5 h-4 w-4 shrink-0 text-emerald-700" />
              <span className="leading-relaxed">{successMsg}</span>
            </div>
          )}

          {/* LOGIN FORM */}
          {mode === 'login' && (
            <form onSubmit={handleLogin} className="space-y-4">
              <div>
                <label htmlFor="login-email" className="mb-1.5 block text-xs font-medium text-slate-700">
                  Corporate Email
                </label>
                <div className="relative">
                  <Mail className="pointer-events-none absolute top-1/2 left-3.5 h-4 w-4 -translate-y-1/2 text-slate-400" />
                  <input
                    id="login-email"
                    type="email"
                    autoComplete="email"
                    required
                    value={email}
                    onChange={(e) => setEmail(e.target.value)}
                    placeholder="name@tconnect.corp"
                    className="h-11 w-full rounded-lg border border-slate-200 bg-white pr-3.5 pl-10 text-sm text-slate-900 placeholder:text-slate-400 transition-colors focus:border-blue-600 focus:outline-none focus:ring-2 focus:ring-blue-600/15"
                  />
                </div>
              </div>

              <div>
                <div className="mb-1.5 flex items-center justify-between">
                  <label htmlFor="login-password" className="block text-xs font-medium text-slate-700">
                    Password
                  </label>
                  <button
                    type="button"
                    onClick={() => {
                      setErrorMsg(null);
                      setSuccessMsg(null);
                      onModeChange('forgot-password');
                    }}
                    className="text-xs font-medium text-blue-700 transition-colors hover:text-blue-800"
                  >
                    Forgot password?
                  </button>
                </div>
                <div className="relative">
                  <Lock className="pointer-events-none absolute top-1/2 left-3.5 h-4 w-4 -translate-y-1/2 text-slate-400" />
                  <input
                    id="login-password"
                    type={showPassword ? 'text' : 'password'}
                    autoComplete="current-password"
                    required
                    value={password}
                    onChange={(e) => setPassword(e.target.value)}
                    placeholder="Enter your password"
                    className="h-11 w-full rounded-lg border border-slate-200 bg-white pr-11 pl-10 text-sm text-slate-900 placeholder:text-slate-400 transition-colors focus:border-blue-600 focus:outline-none focus:ring-2 focus:ring-blue-600/15"
                  />
                  <button
                    type="button"
                    onClick={() => setShowPassword((prev) => !prev)}
                    className="absolute top-1/2 right-3 -translate-y-1/2 rounded p-1 text-slate-400 hover:text-slate-700"
                    aria-label={showPassword ? 'Hide password' : 'Show password'}
                  >
                    {showPassword ? <EyeOff className="h-4 w-4" /> : <Eye className="h-4 w-4" />}
                  </button>
                </div>
              </div>

              <button
                type="submit"
                disabled={submitting}
                className="mt-2 inline-flex h-11 w-full items-center justify-center gap-2 rounded-lg bg-[#0F172A] px-4 text-sm font-medium text-white shadow-xs transition-all hover:bg-[#1E293B] focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-blue-600 disabled:cursor-not-allowed disabled:opacity-60 whitespace-nowrap"
              >
                {submitting ? 'Verifying session...' : 'Sign In'}
                {!submitting && <ArrowRight className="h-4 w-4" />}
              </button>
            </form>
          )}

          {/* FORGOT PASSWORD FORM */}
          {mode === 'forgot-password' && (
            <form onSubmit={handleForgotPassword} className="space-y-4">
              <div>
                <label htmlFor="reset-email" className="mb-1.5 block text-xs font-medium text-slate-700">
                  Corporate Email
                </label>
                <div className="relative">
                  <Mail className="pointer-events-none absolute top-1/2 left-3.5 h-4 w-4 -translate-y-1/2 text-slate-400" />
                  <input
                    id="reset-email"
                    type="email"
                    autoComplete="email"
                    required
                    value={email}
                    onChange={(e) => setEmail(e.target.value)}
                    placeholder="name@tconnect.corp"
                    className="h-11 w-full rounded-lg border border-slate-200 bg-white pr-3.5 pl-10 text-sm text-slate-900 placeholder:text-slate-400 transition-colors focus:border-blue-600 focus:outline-none focus:ring-2 focus:ring-blue-600/15"
                  />
                </div>
              </div>

              <button
                type="submit"
                disabled={submitting}
                className="inline-flex h-11 w-full items-center justify-center gap-2 rounded-lg bg-[#2563EB] px-4 text-sm font-medium text-white transition-colors hover:bg-[#1D4ED8] disabled:cursor-not-allowed disabled:opacity-60 whitespace-nowrap"
              >
                {submitting ? 'Sending link...' : 'Send Reset Link'}
              </button>

              <button
                type="button"
                onClick={() => {
                  setErrorMsg(null);
                  setSuccessMsg(null);
                  onModeChange('login');
                }}
                className="w-full py-2 text-center text-xs font-medium text-slate-600 transition-colors hover:text-slate-900"
              >
                Return to Sign In
              </button>
            </form>
          )}

          {/* UPDATE RECOVERED PASSWORD FORM */}
          {mode === 'update-password' && (
            <form onSubmit={handleUpdateRecoveredPassword} className="space-y-4">
              <div>
                <label htmlFor="new-password" className="mb-1.5 block text-xs font-medium text-slate-700">
                  New Password
                </label>
                <div className="relative">
                  <KeyRound className="pointer-events-none absolute top-1/2 left-3.5 h-4 w-4 -translate-y-1/2 text-slate-400" />
                  <input
                    id="new-password"
                    type="password"
                    required
                    minLength={12}
                    value={newPassword}
                    onChange={(e) => setNewPassword(e.target.value)}
                    placeholder="Minimum 12 characters"
                    className="h-11 w-full rounded-lg border border-slate-200 bg-white pr-3.5 pl-10 text-sm text-slate-900 placeholder:text-slate-400 focus:border-blue-600 focus:outline-none focus:ring-2 focus:ring-blue-600/15"
                  />
                </div>
              </div>

              <div>
                <label htmlFor="confirm-password" className="mb-1.5 block text-xs font-medium text-slate-700">
                  Confirm New Password
                </label>
                <div className="relative">
                  <KeyRound className="pointer-events-none absolute top-1/2 left-3.5 h-4 w-4 -translate-y-1/2 text-slate-400" />
                  <input
                    id="confirm-password"
                    type="password"
                    required
                    minLength={12}
                    value={confirmPassword}
                    onChange={(e) => setConfirmPassword(e.target.value)}
                    placeholder="Re-enter password"
                    className="h-11 w-full rounded-lg border border-slate-200 bg-white pr-3.5 pl-10 text-sm text-slate-900 placeholder:text-slate-400 focus:border-blue-600 focus:outline-none focus:ring-2 focus:ring-blue-600/15"
                  />
                </div>
              </div>

              <button
                type="submit"
                disabled={submitting}
                className="inline-flex h-11 w-full items-center justify-center gap-2 rounded-lg bg-[#2563EB] px-4 text-sm font-medium text-white transition-colors hover:bg-[#1D4ED8] disabled:opacity-60 whitespace-nowrap"
              >
                {submitting ? 'Updating password...' : 'Update Password & Continue'}
              </button>
            </form>
          )}

          {/* Governance Policy Note */}
          <div className="mt-8 border-t border-slate-200 pt-5 text-xs leading-relaxed text-slate-500">
            Self-service public registration is disabled. New T-Connect employee accounts, role assignments, and department changes are provisioned exclusively by authorized Administrators.
          </div>
        </motion.div>

        <div className="flex items-center justify-between text-xs text-slate-400">
          <span>T-Connect Enterprise Security</span>
          <span>RLS Protected</span>
        </div>
      </main>

      <SetupGuideModal open={setupOpen} onClose={() => setSetupOpen(false)} config={config} />
    </div>
  );
};
