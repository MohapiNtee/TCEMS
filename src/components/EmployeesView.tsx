import React, { useMemo, useState } from 'react';
import { motion } from 'motion/react';
import {
  CheckCircle2,
  Edit3,
  MinusCircle,
  Plus,
  Search,
  UserCheck,
  UserX,
  X,
} from 'lucide-react';
import { tcemsApi } from '../lib/api';
import { formatDateTime } from '../lib/roles';
import { TCEMS_ROLES, type Department, type Employee, type TcemsRole } from '../types/tcems';

interface EmployeesViewProps {
  token: string;
  currentUser: Employee;
  employees: Employee[];
  departments: Department[];
  loading: boolean;
  privilegedConfigured: boolean;
  onRefresh: () => Promise<void>;
}

export const EmployeesView: React.FC<EmployeesViewProps> = ({
  token,
  currentUser,
  employees,
  departments,
  loading,
  privilegedConfigured,
  onRefresh,
}) => {
  const isAdmin = currentUser.role === 'Administrator';
  const canSeeDeactivated =
    currentUser.role === 'Administrator' ||
    currentUser.role === 'Managing Director' ||
    currentUser.role === 'Security Officer';

  const [search, setSearch] = useState('');
  const [statusFilter, setStatusFilter] = useState<'all' | 'active' | 'deactivated'>('all');
  const [roleFilter, setRoleFilter] = useState<string>('ALL');
  const [actionError, setActionError] = useState<string | null>(null);
  const [actionSuccess, setActionSuccess] = useState<string | null>(null);

  // Register Modal State
  const [registerOpen, setRegisterOpen] = useState(false);
  const [regForm, setRegForm] = useState({
    full_name: '',
    email: '',
    employee_code: '',
    job_title: '',
    role: 'Requester' as TcemsRole,
    department_id: departments[0]?.id || '',
    phone: '',
    provision_mode: 'password' as 'password' | 'invite',
    initial_password: '',
  });
  const [submittingReg, setSubmittingReg] = useState(false);

  // Edit Modal State
  const [editingEmployee, setEditingEmployee] = useState<Employee | null>(null);
  const [editForm, setEditForm] = useState({
    full_name: '',
    job_title: '',
    role: 'Requester' as TcemsRole,
    department_id: '',
    phone: '',
  });
  const [submittingEdit, setSubmittingEdit] = useState(false);

  // Status Confirmation State
  const [statusTarget, setStatusTarget] = useState<Employee | null>(null);
  const [submittingStatus, setSubmittingStatus] = useState(false);

  const activeDepartments = useMemo(
    () => departments.filter((d) => d.is_active),
    [departments]
  );

  const filteredEmployees = useMemo(() => {
    const q = search.trim().toLowerCase();
    return employees.filter((emp) => {
      if (statusFilter !== 'all' && emp.status !== statusFilter) return false;
      if (roleFilter !== 'ALL' && emp.role !== roleFilter) return false;
      if (!q) return true;
      return (
        emp.full_name.toLowerCase().includes(q) ||
        emp.email.toLowerCase().includes(q) ||
        emp.employee_code.toLowerCase().includes(q) ||
        emp.job_title.toLowerCase().includes(q) ||
        (emp.department?.name || '').toLowerCase().includes(q)
      );
    });
  }, [employees, search, statusFilter, roleFilter]);

  const openRegisterModal = () => {
    setActionError(null);
    setActionSuccess(null);
    setRegForm({
      full_name: '',
      email: '',
      employee_code: `TC-${Math.floor(1000 + Math.random() * 9000)}`,
      job_title: '',
      role: 'Requester',
      department_id: activeDepartments[0]?.id || '',
      phone: '',
      provision_mode: 'password',
      initial_password: '',
    });
    setRegisterOpen(true);
  };

  const handleRegisterSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    setActionError(null);
    setSubmittingReg(true);
    try {
      await tcemsApi.registerEmployee(token, regForm);
      setRegisterOpen(false);
      setActionSuccess(`Registered ${regForm.full_name} (${regForm.role}) and recorded audit entry.`);
      await onRefresh();
    } catch (err) {
      setActionError(err instanceof Error ? err.message : 'Unable to register employee.');
    } finally {
      setSubmittingReg(false);
    }
  };

  const openEditModal = (emp: Employee) => {
    setActionError(null);
    setActionSuccess(null);
    setEditingEmployee(emp);
    setEditForm({
      full_name: emp.full_name,
      job_title: emp.job_title,
      role: emp.role,
      department_id: emp.department_id,
      phone: emp.phone || '',
    });
  };

  const handleEditSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!editingEmployee) return;
    setActionError(null);
    setSubmittingEdit(true);
    try {
      await tcemsApi.updateEmployee(token, editingEmployee.id, editForm);
      setEditingEmployee(null);
      setActionSuccess(`Updated governance settings for ${editForm.full_name}.`);
      await onRefresh();
    } catch (err) {
      setActionError(err instanceof Error ? err.message : 'Unable to update employee.');
    } finally {
      setSubmittingEdit(false);
    }
  };

  const handleStatusConfirm = async () => {
    if (!statusTarget) return;
    const nextStatus = statusTarget.status === 'active' ? 'deactivated' : 'active';
    setActionError(null);
    setSubmittingStatus(true);
    try {
      await tcemsApi.setEmployeeStatus(token, statusTarget.id, nextStatus);
      setStatusTarget(null);
      setActionSuccess(
        nextStatus === 'deactivated'
          ? `Deactivated account for ${statusTarget.full_name}. Access is now revoked.`
          : `Reactivated account for ${statusTarget.full_name}.`
      );
      await onRefresh();
    } catch (err) {
      setActionError(err instanceof Error ? err.message : 'Unable to change account status.');
      setStatusTarget(null);
    } finally {
      setSubmittingStatus(false);
    }
  };

  return (
    <motion.div
      initial={{ opacity: 0, y: 6 }}
      animate={{ opacity: 1, y: 0 }}
      transition={{ duration: 0.25, ease: [0.16, 1, 0.3, 1] }}
      className="space-y-6"
    >
      {/* Header Row */}
      <div className="tcems-page-heading flex flex-col gap-4 sm:flex-row sm:items-center sm:justify-between">
        <div>
          <h1 className="font-display text-2xl font-semibold tracking-tight text-slate-900">
            Employee Directory & Access Control
          </h1>
          <p className="mt-1 text-sm text-slate-600">
            {isAdmin
              ? 'Register corporate employees, assign roles and departments, and manage account activation.'
              : canSeeDeactivated
                ? 'Company-wide roster showing active and deactivated personnel across all departments.'
                : 'Active corporate personnel directory across all equipment-eligible departments.'}
          </p>
        </div>

        {isAdmin && (
          <button
            type="button"
            disabled={!privilegedConfigured}
            title={
              privilegedConfigured
                ? 'Register a new corporate employee'
                : 'Configure SUPABASE_SERVICE_ROLE_KEY on the server to enable account registration'
            }
            onClick={openRegisterModal}
            className="inline-flex items-center gap-2 rounded-lg bg-[#2563EB] px-4 py-2.5 text-xs font-medium text-white shadow-xs transition-colors hover:bg-[#1D4ED8] disabled:cursor-not-allowed disabled:bg-slate-300 disabled:text-slate-600 whitespace-nowrap shrink-0"
          >
            <Plus className="h-4 w-4" />
            Register Employee
          </button>
        )}
      </div>

      {isAdmin && !privilegedConfigured && (
        <div role="status" className="rounded-lg border border-amber-200 bg-amber-50/90 px-4 py-3 text-xs text-amber-950">
          Privileged account-management operations (employee registration, role/department reassignment, and account activation/deactivation) are disabled until{' '}
          <span className="font-mono font-medium">SUPABASE_SERVICE_ROLE_KEY</span> is configured on the server.
        </div>
      )}

      {actionError && (
        <div role="alert" className="rounded-lg border border-red-200 bg-red-50 px-4 py-3 text-xs text-red-800">
          {actionError}
        </div>
      )}
      {actionSuccess && (
        <div role="status" className="rounded-lg border border-emerald-200 bg-emerald-50 px-4 py-3 text-xs text-emerald-900">
          {actionSuccess}
        </div>
      )}

      {/* Filter Toolbar */}
      <div className="flex flex-col gap-3 rounded-xl border border-slate-200 bg-white p-4 lg:flex-row lg:items-center lg:justify-between">
        <div className="relative flex-1 max-w-md">
          <Search className="pointer-events-none absolute top-1/2 left-3 h-4 w-4 -translate-y-1/2 text-slate-400" />
          <input
            type="search"
            value={search}
            onChange={(e) => setSearch(e.target.value)}
            placeholder="Search by name, email, employee code, or department..."
            className="h-10 w-full rounded-lg border border-slate-200 bg-slate-50 pr-3 pl-9 text-sm text-slate-900 placeholder:text-slate-400 focus:border-blue-600 focus:bg-white focus:outline-none"
          />
        </div>

        <div className="flex flex-wrap items-center gap-3">
          {canSeeDeactivated && (
            <div className="flex items-center gap-1 rounded-lg bg-slate-100 p-1">
              {(['all', 'active', 'deactivated'] as const).map((tab) => (
                <button
                  key={tab}
                  type="button"
                  onClick={() => setStatusFilter(tab)}
                  className={`rounded-md px-3 py-1.5 text-xs font-medium capitalize transition-colors whitespace-nowrap shrink-0 ${
                    statusFilter === tab
                      ? 'bg-white text-slate-900 shadow-xs'
                      : 'text-slate-600 hover:text-slate-900'
                  }`}
                >
                  {tab}
                </button>
              ))}
            </div>
          )}

          <select
            aria-label="Filter by role"
            value={roleFilter}
            onChange={(e) => setRoleFilter(e.target.value)}
            className="h-10 rounded-lg border border-slate-200 bg-white px-3 text-xs font-medium text-slate-700 focus:border-blue-600 focus:outline-none"
          >
            <option value="ALL">All Roles</option>
            {TCEMS_ROLES.map((role) => (
              <option key={role} value={role}>
                {role}
              </option>
            ))}
          </select>
        </div>
      </div>

      {/* High-Density Employee Table */}
      <div className="overflow-hidden rounded-xl border border-slate-200 bg-white">
        <div className="overflow-x-auto">
          <table className="w-full text-left text-sm">
            <thead>
              <tr className="border-b border-slate-200 bg-slate-50/70 text-xs text-slate-500">
                <th className="px-4 py-3 font-medium">Employee ID</th>
                <th className="px-4 py-3 font-medium">Employee</th>
                <th className="px-4 py-3 font-medium">Role</th>
                <th className="px-4 py-3 font-medium">Department</th>
                <th className="px-4 py-3 font-medium">Account Status</th>
                <th className="px-4 py-3 font-medium">Last Sign-In</th>
                {isAdmin && <th className="px-4 py-3 text-right font-medium">Governance</th>}
              </tr>
            </thead>
            <tbody className="divide-y divide-slate-100">
              {loading ? (
                Array.from({ length: 6 }).map((_, idx) => (
                  <tr key={idx}>
                    <td className="px-4 py-3.5"><div className="h-4 w-16 animate-pulse rounded bg-slate-100" /></td>
                    <td className="px-4 py-3.5"><div className="h-4 w-44 animate-pulse rounded bg-slate-100" /></td>
                    <td className="px-4 py-3.5"><div className="h-4 w-28 animate-pulse rounded bg-slate-100" /></td>
                    <td className="px-4 py-3.5"><div className="h-4 w-32 animate-pulse rounded bg-slate-100" /></td>
                    <td className="px-4 py-3.5"><div className="h-4 w-20 animate-pulse rounded bg-slate-100" /></td>
                    <td className="px-4 py-3.5"><div className="h-4 w-28 animate-pulse rounded bg-slate-100" /></td>
                    {isAdmin && <td className="px-4 py-3.5"><div className="ml-auto h-4 w-24 animate-pulse rounded bg-slate-100" /></td>}
                  </tr>
                ))
              ) : filteredEmployees.length === 0 ? (
                <tr>
                  <td colSpan={isAdmin ? 7 : 6} className="px-4 py-12 text-center">
                    <p className="text-sm font-medium text-slate-900">No matching employee records</p>
                    <p className="mt-1 text-xs text-slate-500">
                      Adjust your search or register a new employee account.
                    </p>
                  </td>
                </tr>
              ) : (
                filteredEmployees.map((emp) => {
                  const isSelf = emp.id === currentUser.id;
                  return (
                    <tr key={emp.id} className="transition-colors hover:bg-slate-50/75">
                      <td className="px-4 py-3 font-mono text-xs font-medium text-slate-600 tabular-nums whitespace-nowrap">
                        {emp.employee_code}
                      </td>
                      <td className="px-4 py-3">
                        <div className="font-medium text-slate-900">
                          {emp.full_name}
                          {isSelf && <span className="ml-1.5 text-xs font-normal text-blue-700">(You)</span>}
                        </div>
                        <div className="text-xs text-slate-500">
                          {emp.email ? (
                            <>
                              <span>{emp.email}</span>
                              <span aria-hidden="true"> · </span>
                            </>
                          ) : null}
                          <span>{emp.job_title}</span>
                        </div>
                      </td>
                      <td className="px-4 py-3 text-xs font-medium text-slate-800 whitespace-nowrap">
                        {emp.role}
                      </td>
                      <td className="px-4 py-3 text-xs text-slate-700">
                        <div>{emp.department?.name || 'Unassigned'}</div>
                        <div className="font-mono text-[11px] text-slate-500">
                          {emp.department?.code}
                        </div>
                      </td>
                      <td className="px-4 py-3 text-xs whitespace-nowrap">
                        {emp.status === 'active' ? (
                          <span className="inline-flex items-center gap-1.5 font-medium text-emerald-700">
                            <CheckCircle2 className="h-3.5 w-3.5 shrink-0" />
                            Active
                          </span>
                        ) : (
                          <span className="inline-flex items-center gap-1.5 font-medium text-red-700">
                            <MinusCircle className="h-3.5 w-3.5 shrink-0" />
                            Deactivated
                          </span>
                        )}
                      </td>
                      <td className="px-4 py-3 font-mono text-xs text-slate-500 tabular-nums whitespace-nowrap">
                        {formatDateTime(emp.last_sign_in_at)}
                      </td>
                      {isAdmin && (
                        <td className="px-4 py-3 text-right whitespace-nowrap">
                          <div className="inline-flex items-center gap-2">
                            <button
                              type="button"
                              disabled={!privilegedConfigured}
                              title={
                                privilegedConfigured
                                  ? 'Edit employee governance'
                                  : 'Requires SUPABASE_SERVICE_ROLE_KEY on server'
                              }
                              onClick={() => openEditModal(emp)}
                              className="inline-flex items-center gap-1 rounded-md border border-slate-200 bg-white px-2.5 py-1.5 text-xs font-medium text-slate-700 transition-colors hover:bg-slate-50 disabled:cursor-not-allowed disabled:opacity-50"
                            >
                              <Edit3 className="h-3.5 w-3.5" />
                              Edit
                            </button>
                            {!isSelf && (
                              <button
                                type="button"
                                disabled={!privilegedConfigured}
                                title={
                                  privilegedConfigured
                                    ? undefined
                                    : 'Requires SUPABASE_SERVICE_ROLE_KEY on server'
                                }
                                onClick={() => setStatusTarget(emp)}
                                className={`inline-flex items-center gap-1 rounded-md border px-2.5 py-1.5 text-xs font-medium transition-colors disabled:cursor-not-allowed disabled:opacity-50 ${
                                  emp.status === 'active'
                                    ? 'border-red-200 bg-white text-red-700 hover:bg-red-50'
                                    : 'border-emerald-200 bg-white text-emerald-700 hover:bg-emerald-50'
                                }`}
                              >
                                {emp.status === 'active' ? (
                                  <>
                                    <UserX className="h-3.5 w-3.5" />
                                    Deactivate
                                  </>
                                ) : (
                                  <>
                                    <UserCheck className="h-3.5 w-3.5" />
                                    Activate
                                  </>
                                )}
                              </button>
                            )}
                          </div>
                        </td>
                      )}
                    </tr>
                  );
                })
              )}
            </tbody>
          </table>
        </div>
      </div>

      {/* Register Employee Modal (Administrator Only) */}
      {registerOpen && (
        <div className="fixed inset-0 z-50 flex items-center justify-center bg-[#060B18]/70 p-4 backdrop-blur-xs" role="dialog" aria-modal="true">
          <div className="w-full max-w-lg overflow-hidden rounded-xl border border-slate-200 bg-white shadow-2xl">
            <div className="flex items-center justify-between border-b border-slate-200 bg-[#0B1326] px-6 py-4 text-white">
              <div>
                <h2 className="font-display text-base font-semibold">Register Corporate Employee</h2>
                <p className="text-xs text-slate-300">Administrator-controlled onboarding with RBAC assignment</p>
              </div>
              <button type="button" onClick={() => setRegisterOpen(false)} className="rounded p-1 text-slate-300 hover:bg-white/10 hover:text-white">
                <X className="h-5 w-5" />
              </button>
            </div>

            <form onSubmit={handleRegisterSubmit} className="max-h-[78vh] space-y-4 overflow-y-auto p-6 text-sm">
              <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">
                <div>
                  <label className="mb-1 block text-xs font-medium text-slate-700">Full Name</label>
                  <input
                    type="text"
                    required
                    value={regForm.full_name}
                    onChange={(e) => setRegForm({ ...regForm, full_name: e.target.value })}
                    placeholder="Jordan Mercer"
                    className="h-10 w-full rounded-lg border border-slate-200 px-3 text-sm focus:border-blue-600 focus:outline-none"
                  />
                </div>
                <div>
                  <label className="mb-1 block text-xs font-medium text-slate-700">Employee ID</label>
                  <input
                    type="text"
                    required
                    value={regForm.employee_code}
                    onChange={(e) => setRegForm({ ...regForm, employee_code: e.target.value.toUpperCase() })}
                    placeholder="TC-1042"
                    className="h-10 w-full rounded-lg border border-slate-200 px-3 font-mono text-sm focus:border-blue-600 focus:outline-none"
                  />
                </div>
              </div>

              <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">
                <div>
                  <label className="mb-1 block text-xs font-medium text-slate-700">Corporate Email</label>
                  <input
                    type="email"
                    required
                    value={regForm.email}
                    onChange={(e) => setRegForm({ ...regForm, email: e.target.value })}
                    placeholder="jordan.mercer@tconnect.corp"
                    className="h-10 w-full rounded-lg border border-slate-200 px-3 text-sm focus:border-blue-600 focus:outline-none"
                  />
                </div>
                <div>
                  <label className="mb-1 block text-xs font-medium text-slate-700">Job Title</label>
                  <input
                    type="text"
                    required
                    value={regForm.job_title}
                    onChange={(e) => setRegForm({ ...regForm, job_title: e.target.value })}
                    placeholder="Network Field Engineer"
                    className="h-10 w-full rounded-lg border border-slate-200 px-3 text-sm focus:border-blue-600 focus:outline-none"
                  />
                </div>
              </div>

              <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">
                <div>
                  <label className="mb-1 block text-xs font-medium text-slate-700">TCEMS Role</label>
                  <select
                    value={regForm.role}
                    onChange={(e) => setRegForm({ ...regForm, role: e.target.value as TcemsRole })}
                    className="h-10 w-full rounded-lg border border-slate-200 bg-white px-3 text-sm focus:border-blue-600 focus:outline-none"
                  >
                    {TCEMS_ROLES.map((r) => (
                      <option key={r} value={r}>
                        {r}
                      </option>
                    ))}
                  </select>
                </div>
                <div>
                  <label className="mb-1 block text-xs font-medium text-slate-700">Department</label>
                  <select
                    required
                    value={regForm.department_id}
                    onChange={(e) => setRegForm({ ...regForm, department_id: e.target.value })}
                    className="h-10 w-full rounded-lg border border-slate-200 bg-white px-3 text-sm focus:border-blue-600 focus:outline-none"
                  >
                    {activeDepartments.length === 0 ? (
                      <option value="">No active departments available</option>
                    ) : (
                      activeDepartments.map((d) => (
                        <option key={d.id} value={d.id}>
                          {d.name} ({d.code})
                        </option>
                      ))
                    )}
                  </select>
                </div>
              </div>

              <div>
                <label className="mb-1 block text-xs font-medium text-slate-700">Credential Provisioning Method</label>
                <div className="grid grid-cols-2 gap-2 rounded-lg bg-slate-100 p-1">
                  <button
                    type="button"
                    onClick={() => setRegForm({ ...regForm, provision_mode: 'password' })}
                    className={`rounded-md py-1.5 text-xs font-medium transition-colors ${
                      regForm.provision_mode === 'password' ? 'bg-white text-slate-900 shadow-xs' : 'text-slate-600'
                    }`}
                  >
                    Set Initial Password
                  </button>
                  <button
                    type="button"
                    onClick={() => setRegForm({ ...regForm, provision_mode: 'invite' })}
                    className={`rounded-md py-1.5 text-xs font-medium transition-colors ${
                      regForm.provision_mode === 'invite' ? 'bg-white text-slate-900 shadow-xs' : 'text-slate-600'
                    }`}
                  >
                    Send Email Invite
                  </button>
                </div>
              </div>

              {regForm.provision_mode === 'password' ? (
                <div>
                  <label className="mb-1 block text-xs font-medium text-slate-700">
                    Initial Temporary Password (min 12 chars)
                  </label>
                  <input
                    type="password"
                    required
                    minLength={12}
                    value={regForm.initial_password}
                    onChange={(e) => setRegForm({ ...regForm, initial_password: e.target.value })}
                    placeholder="Minimum 12 characters"
                    className="h-10 w-full rounded-lg border border-slate-200 px-3 text-sm focus:border-blue-600 focus:outline-none"
                  />
                </div>
              ) : (
                <p className="rounded-lg border border-blue-100 bg-blue-50/70 p-3 text-xs text-slate-700">
                  Supabase Auth will dispatch an encrypted setup invitation link to the employee&apos;s corporate email.
                </p>
              )}

              <div className="flex items-center justify-end gap-3 border-t border-slate-100 pt-4">
                <button
                  type="button"
                  onClick={() => setRegisterOpen(false)}
                  className="rounded-lg border border-slate-200 px-4 py-2 text-xs font-medium text-slate-700 hover:bg-slate-50"
                >
                  Cancel
                </button>
                <button
                  type="submit"
                  disabled={submittingReg || activeDepartments.length === 0}
                  className="rounded-lg bg-[#2563EB] px-4 py-2 text-xs font-medium text-white hover:bg-[#1D4ED8] disabled:opacity-60"
                >
                  {submittingReg ? 'Registering...' : 'Register Employee'}
                </button>
              </div>
            </form>
          </div>
        </div>
      )}

      {/* Edit Employee Role & Department Modal */}
      {editingEmployee && (
        <div className="fixed inset-0 z-50 flex items-center justify-center bg-[#060B18]/70 p-4 backdrop-blur-xs" role="dialog" aria-modal="true">
          <div className="w-full max-w-md overflow-hidden rounded-xl border border-slate-200 bg-white shadow-2xl">
            <div className="flex items-center justify-between border-b border-slate-200 bg-[#0B1326] px-6 py-4 text-white">
              <div>
                <h2 className="font-display text-base font-semibold">Edit Employee Governance</h2>
                <p className="font-mono text-xs text-slate-300">{editingEmployee.employee_code} · {editingEmployee.email}</p>
              </div>
              <button type="button" onClick={() => setEditingEmployee(null)} className="rounded p-1 text-slate-300 hover:bg-white/10 hover:text-white">
                <X className="h-5 w-5" />
              </button>
            </div>

            <form onSubmit={handleEditSubmit} className="space-y-4 p-6 text-sm">
              <div>
                <label className="mb-1 block text-xs font-medium text-slate-700">Full Name</label>
                <input
                  type="text"
                  required
                  value={editForm.full_name}
                  onChange={(e) => setEditForm({ ...editForm, full_name: e.target.value })}
                  className="h-10 w-full rounded-lg border border-slate-200 px-3 text-sm focus:border-blue-600 focus:outline-none"
                />
              </div>
              <div>
                <label className="mb-1 block text-xs font-medium text-slate-700">Job Title</label>
                <input
                  type="text"
                  required
                  value={editForm.job_title}
                  onChange={(e) => setEditForm({ ...editForm, job_title: e.target.value })}
                  className="h-10 w-full rounded-lg border border-slate-200 px-3 text-sm focus:border-blue-600 focus:outline-none"
                />
              </div>
              <div>
                <label className="mb-1 block text-xs font-medium text-slate-700">Assigned Role</label>
                <select
                  value={editForm.role}
                  onChange={(e) => setEditForm({ ...editForm, role: e.target.value as TcemsRole })}
                  className="h-10 w-full rounded-lg border border-slate-200 bg-white px-3 text-sm focus:border-blue-600 focus:outline-none"
                >
                  {TCEMS_ROLES.map((r) => (
                    <option key={r} value={r}>
                      {r}
                    </option>
                  ))}
                </select>
              </div>
              <div>
                <label className="mb-1 block text-xs font-medium text-slate-700">Department</label>
                <select
                  value={editForm.department_id}
                  onChange={(e) => setEditForm({ ...editForm, department_id: e.target.value })}
                  className="h-10 w-full rounded-lg border border-slate-200 bg-white px-3 text-sm focus:border-blue-600 focus:outline-none"
                >
                  {activeDepartments.map((d) => (
                    <option key={d.id} value={d.id}>
                      {d.name} ({d.code})
                    </option>
                  ))}
                  {editingEmployee.department && !editingEmployee.department.is_active && (
                    <option value={editingEmployee.department.id} disabled>
                      {editingEmployee.department.name} ({editingEmployee.department.code}) — Inactive
                    </option>
                  )}
                </select>
              </div>

              <div className="flex items-center justify-end gap-3 border-t border-slate-100 pt-4">
                <button
                  type="button"
                  onClick={() => setEditingEmployee(null)}
                  className="rounded-lg border border-slate-200 px-4 py-2 text-xs font-medium text-slate-700 hover:bg-slate-50"
                >
                  Cancel
                </button>
                <button
                  type="submit"
                  disabled={submittingEdit}
                  className="rounded-lg bg-[#0F172A] px-4 py-2 text-xs font-medium text-white hover:bg-[#1E293B] disabled:opacity-60"
                >
                  {submittingEdit ? 'Saving...' : 'Save Changes'}
                </button>
              </div>
            </form>
          </div>
        </div>
      )}

      {/* Activate / Deactivate Confirmation Modal */}
      {statusTarget && (
        <div className="fixed inset-0 z-50 flex items-center justify-center bg-[#060B18]/70 p-4 backdrop-blur-xs" role="dialog" aria-modal="true">
          <div className="w-full max-w-md rounded-xl border border-slate-200 bg-white p-6 shadow-2xl">
            <h2 className="font-display text-base font-semibold text-slate-900">
              {statusTarget.status === 'active' ? 'Deactivate Employee Account' : 'Reactivate Employee Account'}
            </h2>
            <p className="mt-2 text-sm leading-relaxed text-slate-600">
              {statusTarget.status === 'active'
                ? `Deactivating ${statusTarget.full_name} (${statusTarget.employee_code}) immediately revokes authentication and database access while preserving immutable audit history.`
                : `Reactivating ${statusTarget.full_name} (${statusTarget.employee_code}) restores their ${statusTarget.role} permissions and authentication access.`}
            </p>
            <div className="mt-6 flex items-center justify-end gap-3">
              <button
                type="button"
                onClick={() => setStatusTarget(null)}
                className="rounded-lg border border-slate-200 px-4 py-2 text-xs font-medium text-slate-700 hover:bg-slate-50"
              >
                Cancel
              </button>
              <button
                type="button"
                disabled={submittingStatus}
                onClick={handleStatusConfirm}
                className={`rounded-lg px-4 py-2 text-xs font-medium text-white disabled:opacity-60 ${
                  statusTarget.status === 'active'
                    ? 'bg-red-600 hover:bg-red-700'
                    : 'bg-emerald-600 hover:bg-emerald-700'
                }`}
              >
                {submittingStatus
                  ? 'Updating...'
                  : statusTarget.status === 'active'
                    ? 'Confirm Deactivation'
                    : 'Confirm Reactivation'}
              </button>
            </div>
          </div>
        </div>
      )}
    </motion.div>
  );
};
