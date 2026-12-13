import React, { useState } from 'react';
import { motion } from 'motion/react';
import { ArrowRight, CheckCircle2, Eye, EyeOff, KeyRound, Lock, Mail, ShieldCheck, AlertCircle } from 'lucide-react';
import type { SupabaseClient } from '@supabase/supabase-js';
import { BrandMark } from './BrandMark';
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

  const serviceUnavailable = 'Service temporarily unavailable. Please try again later or contact your system administrator.';
  const activeError = externalError || errorMsg || (!supabase || !config?.configured ? serviceUnavailable : null);

  const handleLogin = async (e: React.FormEvent) => {
    e.preventDefault();
    onClearExternalError();
    setErrorMsg(null);
    setSuccessMsg(null);

    if (!supabase || !config?.configured) {
      setErrorMsg(serviceUnavailable);
      return;
    }

    const cleanEmail = email.trim().toLowerCase();
    if (!cleanEmail || !password) {
      setErrorMsg('Enter your corporate email address and password.');
      return;
    }

    setSubmitting(true);
    try {
      const response = await fetch('/api/auth/login', {
        method: 'POST', headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ email: cleanEmail, password }), cache: 'no-store',
      });
      const data = await response.json();
      if (response.status === 429) {
        const seconds = data.retrySeconds;
        setErrorMsg(Number.isInteger(seconds) && seconds > 0 && seconds <= 900
          ? `Too many failed sign-in attempts or requests. Please try again in ${Math.ceil(seconds / 60)} minute${seconds > 60 ? 's' : ''}.`
          : 'Too many sign-in attempts. Please try again later.');
        return;
      }
      if (!response.ok) {
        setErrorMsg(response.status >= 500 ? serviceUnavailable : response.status === 409 ? 'A sign-in attempt is in progress. Please try again shortly.' : 'Unable to sign in. Check your credentials or try again later.');
        return;
      }
      const { error } = await supabase.auth.setSession({ access_token: data.access_token, refresh_token: data.refresh_token });
      if (error) setErrorMsg(serviceUnavailable);
    } catch {
      setErrorMsg(serviceUnavailable);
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
      setErrorMsg(serviceUnavailable);
      return;
    }

    const cleanEmail = email.trim().toLowerCase();
    if (!cleanEmail) {
      setErrorMsg('Enter your corporate email address to receive a recovery link.');
      return;
    }

    setSubmitting(true);
    try {
      await tcemsApi.auditPasswordResetRequest(cleanEmail);
      const redirectTo = window.location.origin;
      const { error } = await supabase.auth.resetPasswordForEmail(cleanEmail, {
        redirectTo,
      });
      if (error) {
        setErrorMsg('Unable to request password recovery at this time. Try again later.');
        return;
      }
      setSuccessMsg(
        'If an active T-Connect employee account matches that address, a password recovery link has been dispatched.'
      );
    } catch {
      setErrorMsg('Unable to request password recovery at this time. Please try again later.');
    } finally {
      setSubmitting(false);
    }
  };

  const handleUpdateRecoveredPassword = async (e: React.FormEvent) => {
    e.preventDefault();
    onClearExternalError();
    setErrorMsg(null);
    setSuccessMsg(null);

    if (!supabase) {
      setErrorMsg(serviceUnavailable);
      return;
    }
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
        setErrorMsg('Could not update password. Check the password requirements or request a new recovery link.');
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
    <div className="min-h-[100dvh] w-full bg-[#F7F5F2] lg:grid lg:grid-cols-12 lg:gap-4 lg:p-4">
      <aside className="relative flex flex-col justify-between overflow-hidden bg-[#14243C] px-6 py-7 text-white sm:px-10 lg:col-span-6 lg:min-h-[calc(100dvh-2rem)] lg:rounded-3xl lg:px-10 lg:py-6 xl:col-span-7">
        <div aria-hidden="true" className="pointer-events-none absolute -right-32 -top-32 h-96 w-96 rounded-full border-[64px] border-[#F47B20]/15" />
        <div aria-hidden="true" className="bg-enterprise-grid pointer-events-none absolute inset-0 opacity-30" />
        <div className="relative flex items-center gap-3">
          <BrandMark tone="light" size={44} logoUrl={branding?.company_logo_url} alt={branding?.company_name || 'T-Connect'} />
          <div>
            <span className="font-display block text-lg font-bold tracking-tight">{branding?.company_short_name || 'T-Connect'}</span>
            <span className="block text-xs text-slate-300">Equipment Management System</span>
          </div>
        </div>
        <div className="relative my-8 max-w-xl space-y-4 lg:my-6">
          <span className="inline-flex items-center gap-2 rounded-full border border-[#F47B20]/40 bg-[#F47B20]/10 px-3 py-1.5 text-xs font-semibold text-[#FFB77F]"><span className="h-2 w-2 rounded-full bg-[#F47B20]" /> Your employee workspace</span>
          <h1 className="font-display text-3xl font-bold leading-tight tracking-tight sm:text-4xl lg:text-[clamp(2rem,3.2vw,3rem)]">Equipment management.<br /><span className="text-[#FFAE75]">Made simpler.</span></h1>
          <p className="max-w-md text-sm leading-relaxed text-slate-200 sm:text-base">Request equipment, follow approvals and keep track of every handover — all in one place.</p>
          <div className="hidden gap-3 pt-2 lg:grid lg:grid-cols-3">
            {[
              ['01', 'Request', 'Get the equipment you need.'],
              ['02', 'Approve', 'Follow every approval step.'],
              ['03', 'Track', 'Keep equipment accountable.'],
            ].map(([number, title, description]) => (
              <div key={number} className="rounded-2xl border border-white/15 bg-white/5 p-3">
                <span className="font-mono text-xs font-semibold text-[#FFAE75]">{number}</span>
                <p className="mt-2 font-display text-base font-semibold">{title}</p>
                <p className="mt-1 text-xs leading-relaxed text-slate-300">{description}</p>
              </div>
            ))}
          </div>
        </div>
        <div className="relative hidden items-center gap-2 border-t border-white/15 pt-3 text-xs text-slate-300 lg:flex"><ShieldCheck className="h-4 w-4 text-[#FFAE75]" /> Authorized T-Connect employees only</div>
      </aside>
      <main className="flex min-w-0 flex-col justify-between px-5 py-6 sm:px-10 lg:col-span-6 lg:px-6 lg:py-3 xl:col-span-5 xl:px-8">
        <div className="flex flex-wrap items-center justify-between gap-3">
          <span className="text-xs font-semibold uppercase tracking-wider text-[#64748B]">Employee portal</span>
        </div>
        <motion.div key={mode} initial={{ opacity: 0, y: 8 }} animate={{ opacity: 1, y: 0 }} transition={{ duration: 0.25 }} className="mx-auto my-4 w-full max-w-md rounded-3xl border border-[#E7E0D9] bg-white p-6 shadow-[0_12px_40px_rgba(20,36,60,0.06)] sm:p-6">
          {/* Mode Heading */}
          <div className="mb-5 space-y-2">
            <h2 className="font-display text-2xl font-semibold tracking-tight text-slate-900">
              {mode === 'login' && 'Welcome back'}
              {mode === 'forgot-password' && 'Reset your password'}
              {mode === 'update-password' && 'Set a new password'}
            </h2>
            <p className="text-sm text-slate-600">
              {mode === 'login' && 'Sign in with your T-Connect employee account.'}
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
                    placeholder="Enter your work email"
                    className="h-12 w-full rounded-xl border border-slate-300 bg-white pr-3.5 pl-10 text-sm text-slate-900 placeholder:text-slate-400 transition-colors focus:border-[#B94A10] focus:outline-none focus:ring-2 focus:ring-[#B94A10]/20"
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
                    className="text-xs font-medium text-[#A9420D] transition-colors hover:text-[#85330A]"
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
                    className="h-12 w-full rounded-xl border border-slate-300 bg-white pr-11 pl-10 text-sm text-slate-900 placeholder:text-slate-400 transition-colors focus:border-[#B94A10] focus:outline-none focus:ring-2 focus:ring-[#B94A10]/20"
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
                className="mt-2 inline-flex h-12 w-full items-center justify-center gap-2 rounded-lg bg-[#B94A10] px-4 text-sm font-medium text-white shadow-xs transition-all hover:bg-[#963A0A] focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[#B94A10] disabled:cursor-not-allowed disabled:opacity-60 whitespace-nowrap"
              >
                {submitting ? 'Signing in...' : 'Sign In'}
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
                    placeholder="Enter your work email"
                    className="h-12 w-full rounded-xl border border-slate-300 bg-white pr-3.5 pl-10 text-sm text-slate-900 placeholder:text-slate-400 transition-colors focus:border-[#B94A10] focus:outline-none focus:ring-2 focus:ring-[#B94A10]/20"
                  />
                </div>
              </div>

              <button
                type="submit"
                disabled={submitting}
                className="inline-flex h-12 w-full items-center justify-center gap-2 rounded-lg bg-[#B94A10] px-4 text-sm font-medium text-white transition-colors hover:bg-[#963A0A] disabled:cursor-not-allowed disabled:opacity-60 whitespace-nowrap"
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
                    className="h-12 w-full rounded-xl border border-slate-300 bg-white pr-3.5 pl-10 text-sm text-slate-900 placeholder:text-slate-400 focus:border-[#B94A10] focus:outline-none focus:ring-2 focus:ring-[#B94A10]/20"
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
                    className="h-12 w-full rounded-xl border border-slate-300 bg-white pr-3.5 pl-10 text-sm text-slate-900 placeholder:text-slate-400 focus:border-[#B94A10] focus:outline-none focus:ring-2 focus:ring-[#B94A10]/20"
                  />
                </div>
              </div>

              <button
                type="submit"
                disabled={submitting}
                className="inline-flex h-12 w-full items-center justify-center gap-2 rounded-lg bg-[#B94A10] px-4 text-sm font-medium text-white transition-colors hover:bg-[#963A0A] disabled:opacity-60 whitespace-nowrap"
              >
                {submitting ? 'Updating password...' : 'Update Password & Continue'}
              </button>
            </form>
          )}

          {/* Governance Policy Note */}
          <div className="mt-5 border-t border-slate-200 pt-4 text-xs leading-relaxed text-slate-500">
            Need an account or help signing in? Contact your system administrator.
          </div>
        </motion.div>

        <div className="flex items-center justify-between text-xs text-slate-400">
          <span>T-Connect · TCEMS</span>
          <span>Secure employee access</span>
        </div>
      </main>

    </div>
  );
};
