import React, { useState } from 'react';
import { motion } from 'motion/react';
import type { SupabaseClient } from '@supabase/supabase-js';
import { CheckCircle2, KeyRound, Lock } from 'lucide-react';
import { tcemsApi } from '../lib/api';
import { ROLE_METADATA, formatDateTime } from '../lib/roles';
import type { Employee } from '../types/tcems';

interface ProfileViewProps {
  supabase: SupabaseClient;
  token: string;
  employee: Employee;
}

export const ProfileView: React.FC<ProfileViewProps> = ({ supabase, token, employee }) => {
  const [newPassword, setNewPassword] = useState('');
  const [confirmPassword, setConfirmPassword] = useState('');
  const [submitting, setSubmitting] = useState(false);
  const [errorMsg, setErrorMsg] = useState<string | null>(null);
  const [successMsg, setSuccessMsg] = useState<string | null>(null);

  const roleMeta = ROLE_METADATA[employee.role];

  const handlePasswordChange = async (e: React.FormEvent) => {
    e.preventDefault();
    setErrorMsg(null);
    setSuccessMsg(null);

    if (newPassword.length < 12) {
      setErrorMsg('Password must be at least 12 characters long.');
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
      setNewPassword('');
      setConfirmPassword('');
      try {
        await tcemsApi.auditPasswordUpdated(token);
        setSuccessMsg('Password updated and the update report recorded.');
      } catch {
        setSuccessMsg('Password updated. The security audit report could not be recorded; contact your administrator. Do not repeat the password change just for this warning.');
      }
    } catch {
      setErrorMsg('Unable to update password right now.');
    } finally {
      setSubmitting(false);
    }
  };

  return (
    <motion.div
      initial={{ opacity: 0, y: 6 }}
      animate={{ opacity: 1, y: 0 }}
      transition={{ duration: 0.25, ease: [0.16, 1, 0.3, 1] }}
      className="space-y-6"
    >
      <div>
        <h1 className="font-display text-2xl font-semibold tracking-tight text-slate-900">
          My Account & Security
        </h1>
        <p className="mt-1 text-sm text-slate-600">
          Inspect your assigned corporate role, department eligibility, and manage authentication credentials.
        </p>
      </div>

      <div className="grid grid-cols-1 gap-6 lg:grid-cols-12">
        {/* Identity Summary */}
        <section className="rounded-xl border border-slate-200 bg-white p-6 lg:col-span-7">
          <h2 className="font-display border-b border-slate-100 pb-4 text-base font-semibold text-slate-900">
            Corporate Identity Record
          </h2>

          <dl className="mt-5 grid grid-cols-1 gap-x-6 gap-y-4 text-sm sm:grid-cols-2">
            <div>
              <dt className="text-xs text-slate-500">Full Name</dt>
              <dd className="mt-1 font-medium text-slate-900">{employee.full_name}</dd>
            </div>
            <div>
              <dt className="text-xs text-slate-500">Employee ID</dt>
              <dd className="mt-1 font-mono text-xs font-medium text-slate-900 tabular-nums">
                {employee.employee_code}
              </dd>
            </div>
            <div>
              <dt className="text-xs text-slate-500">Corporate Email</dt>
              <dd className="mt-1 text-slate-900">{employee.email}</dd>
            </div>
            <div>
              <dt className="text-xs text-slate-500">Job Title</dt>
              <dd className="mt-1 text-slate-900">{employee.job_title}</dd>
            </div>
            <div>
              <dt className="text-xs text-slate-500">Assigned Role</dt>
              <dd className="mt-1 font-medium text-blue-700">{employee.role}</dd>
            </div>
            <div>
              <dt className="text-xs text-slate-500">Department & Cost Center</dt>
              <dd className="mt-1 text-slate-900">
                {employee.department?.name || 'Unassigned'}{' '}
                <span className="font-mono text-xs text-slate-500">
                  ({employee.department?.code} · {employee.department?.cost_center})
                </span>
              </dd>
            </div>
            <div>
              <dt className="text-xs text-slate-500">Account Standing</dt>
              <dd className="mt-1 inline-flex items-center gap-1.5 text-xs font-medium text-emerald-700">
                <CheckCircle2 className="h-3.5 w-3.5" />
                Active
              </dd>
            </div>
            <div>
              <dt className="text-xs text-slate-500">Last Verified Sign-In</dt>
              <dd className="mt-1 font-mono text-xs text-slate-600 tabular-nums">
                {formatDateTime(employee.last_sign_in_at)}
              </dd>
            </div>
          </dl>

          <div className="mt-6 border-t border-slate-100 pt-5">
            <h3 className="text-xs font-semibold tracking-wide text-slate-500 uppercase">
              Effective Permissions ({employee.role})
            </h3>
            <div className="mt-3 grid grid-cols-1 gap-2 sm:grid-cols-2">
              {roleMeta.phase1Permissions.map((perm) => (
                <div key={perm} className="flex items-center gap-2 text-xs text-slate-700">
                  <CheckCircle2 className="h-3.5 w-3.5 shrink-0 text-emerald-600" />
                  <span>{perm}</span>
                </div>
              ))}
            </div>
          </div>
        </section>

        {/* Update Password */}
        <section className="rounded-xl border border-slate-200 bg-white p-6 lg:col-span-5">
          <div className="flex items-center gap-2 border-b border-slate-100 pb-4">
            <KeyRound className="h-4 w-4 text-blue-700" />
            <h2 className="font-display text-base font-semibold text-slate-900">
              Update Password
            </h2>
          </div>

          <form onSubmit={handlePasswordChange} className="mt-5 space-y-4">
            {errorMsg && (
              <div role="alert" className="rounded-lg border border-red-200 bg-red-50 p-3 text-xs text-red-800">
                {errorMsg}
              </div>
            )}
            {successMsg && (
              <div role="status" className="rounded-lg border border-emerald-200 bg-emerald-50 p-3 text-xs text-emerald-900">
                {successMsg}
              </div>
            )}

            <div>
              <label htmlFor="profile-new-password" className="mb-1.5 block text-xs font-medium text-slate-700">
                New Password
              </label>
              <div className="relative">
                <Lock className="pointer-events-none absolute top-1/2 left-3 h-4 w-4 -translate-y-1/2 text-slate-400" />
                <input
                  id="profile-new-password"
                  type="password"
                  required
                  minLength={12}
                  value={newPassword}
                  onChange={(e) => setNewPassword(e.target.value)}
                  placeholder="Minimum 12 characters"
                  className="h-10 w-full rounded-lg border border-slate-200 pr-3 pl-9 text-sm focus:border-blue-600 focus:outline-none"
                />
              </div>
            </div>

            <div>
              <label htmlFor="profile-confirm-password" className="mb-1.5 block text-xs font-medium text-slate-700">
                Confirm New Password
              </label>
              <div className="relative">
                <Lock className="pointer-events-none absolute top-1/2 left-3 h-4 w-4 -translate-y-1/2 text-slate-400" />
                <input
                  id="profile-confirm-password"
                  type="password"
                  required
                  minLength={12}
                  value={confirmPassword}
                  onChange={(e) => setConfirmPassword(e.target.value)}
                  placeholder="Re-enter password"
                  className="h-10 w-full rounded-lg border border-slate-200 pr-3 pl-9 text-sm focus:border-blue-600 focus:outline-none"
                />
              </div>
            </div>

            <button
              type="submit"
              disabled={submitting}
              className="inline-flex h-10 w-full items-center justify-center rounded-lg bg-[#0F172A] px-4 text-xs font-medium text-white transition-colors hover:bg-[#1E293B] disabled:opacity-60"
            >
              {submitting ? 'Updating Password...' : 'Save New Password'}
            </button>
          </form>
        </section>
      </div>
    </motion.div>
  );
};
