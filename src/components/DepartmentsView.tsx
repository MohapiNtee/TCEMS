import React, { useMemo, useState } from 'react';
import { motion } from 'motion/react';
import {
  Building2,
  CheckCircle2,
  Edit3,
  MinusCircle,
  Plus,
  Power,
  RotateCcw,
  Search,
  X,
} from 'lucide-react';
import { tcemsApi } from '../lib/api';
import type { Department, Employee } from '../types/tcems';

interface DepartmentsViewProps {
  token: string;
  currentUser: Employee;
  departments: Department[];
  loading: boolean;
  onRefresh: () => Promise<void>;
}

export const DepartmentsView: React.FC<DepartmentsViewProps> = ({
  token,
  currentUser,
  departments,
  loading,
  onRefresh,
}) => {
  const isAdmin = currentUser.role === 'Administrator';
  const isOversight =
    currentUser.role === 'Administrator' ||
    currentUser.role === 'Managing Director' ||
    currentUser.role === 'Security Officer';

  const [search, setSearch] = useState('');
  const [statusFilter, setStatusFilter] = useState<'all' | 'active' | 'inactive'>('all');
  const [errorMsg, setErrorMsg] = useState<string | null>(null);
  const [successMsg, setSuccessMsg] = useState<string | null>(null);

  const [createOpen, setCreateOpen] = useState(false);
  const [createForm, setCreateForm] = useState({
    code: '',
    name: '',
    cost_center: '',
    description: '',
  });
  const [submittingCreate, setSubmittingCreate] = useState(false);

  const [editingDept, setEditingDept] = useState<Department | null>(null);
  const [editForm, setEditForm] = useState({
    code: '',
    name: '',
    cost_center: '',
    description: '',
  });
  const [submittingEdit, setSubmittingEdit] = useState(false);

  const [statusTarget, setStatusTarget] = useState<Department | null>(null);
  const [submittingStatus, setSubmittingStatus] = useState(false);

  const activeCount = useMemo(() => departments.filter((d) => d.is_active).length, [departments]);
  const inactiveCount = useMemo(() => departments.filter((d) => !d.is_active).length, [departments]);

  const filteredDepartments = useMemo(() => {
    const q = search.trim().toLowerCase();
    return departments.filter((dept) => {
      if (statusFilter === 'active' && !dept.is_active) return false;
      if (statusFilter === 'inactive' && dept.is_active) return false;
      if (!q) return true;
      return (
        dept.code.toLowerCase().includes(q) ||
        dept.name.toLowerCase().includes(q) ||
        dept.cost_center.toLowerCase().includes(q) ||
        dept.description.toLowerCase().includes(q)
      );
    });
  }, [departments, search, statusFilter]);

  const handleCreate = async (e: React.FormEvent) => {
    e.preventDefault();
    setErrorMsg(null);
    setSuccessMsg(null);
    setSubmittingCreate(true);
    try {
      await tcemsApi.createDepartment(token, createForm);
      setCreateOpen(false);
      setCreateForm({ code: '', name: '', cost_center: '', description: '' });
      setSuccessMsg(`Created department ${createForm.name} with equipment request eligibility enabled.`);
      await onRefresh();
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : 'Unable to create department.');
    } finally {
      setSubmittingCreate(false);
    }
  };

  const openEdit = (dept: Department) => {
    setErrorMsg(null);
    setSuccessMsg(null);
    setEditingDept(dept);
    setEditForm({
      code: dept.code,
      name: dept.name,
      cost_center: dept.cost_center,
      description: dept.description,
    });
  };

  const handleEdit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!editingDept) return;
    setErrorMsg(null);
    setSubmittingEdit(true);
    try {
      await tcemsApi.updateDepartment(token, editingDept.id, editForm);
      setEditingDept(null);
      setSuccessMsg(`Updated department ${editForm.name}.`);
      await onRefresh();
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : 'Unable to update department.');
    } finally {
      setSubmittingEdit(false);
    }
  };

  const handleStatusConfirm = async () => {
    if (!statusTarget) return;
    const nextIsActive = !statusTarget.is_active;
    setErrorMsg(null);
    setSuccessMsg(null);
    setSubmittingStatus(true);
    try {
      await tcemsApi.setDepartmentStatus(token, statusTarget.id, nextIsActive);
      setStatusTarget(null);
      setSuccessMsg(
        nextIsActive
          ? `Reactivated department ${statusTarget.name} (${statusTarget.code}) and recorded audit entry.`
          : `Deactivated department ${statusTarget.name} (${statusTarget.code}). Record and audit history preserved.`
      );
      await onRefresh();
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : 'Unable to update department status.');
      setStatusTarget(null);
    } finally {
      setSubmittingStatus(false);
    }
  };

  const statusTargetAssignedCount = statusTarget
    ? statusTarget.assigned_employee_count ?? statusTarget.employee_count ?? 0
    : 0;
  const deactivationBlockedByEmployees = Boolean(
    statusTarget && statusTarget.is_active && statusTargetAssignedCount > 0
  );

  return (
    <motion.div
      initial={{ opacity: 0, y: 6 }}
      animate={{ opacity: 1, y: 0 }}
      transition={{ duration: 0.25, ease: [0.16, 1, 0.3, 1] }}
      className="space-y-6"
    >
      <div className="tcems-page-heading flex flex-col gap-4 sm:flex-row sm:items-center sm:justify-between">
        <div>
          <h1 className="font-display text-2xl font-semibold tracking-tight text-slate-900">
            Corporate Departments
          </h1>
          <p className="mt-1 text-sm text-slate-600">
            All active T-Connect departments are eligible for employee assignment and equipment requests.
          </p>
        </div>

        {isAdmin && (
          <button
            type="button"
            onClick={() => {
              setErrorMsg(null);
              setSuccessMsg(null);
              setCreateOpen(true);
            }}
            className="inline-flex items-center gap-2 rounded-lg bg-[#2563EB] px-4 py-2.5 text-xs font-medium text-white shadow-xs transition-colors hover:bg-[#1D4ED8] whitespace-nowrap shrink-0"
          >
            <Plus className="h-4 w-4" />
            Create Department
          </button>
        )}
      </div>

      {errorMsg && (
        <div role="alert" className="rounded-lg border border-red-200 bg-red-50 px-4 py-3 text-xs text-red-800">
          {errorMsg}
        </div>
      )}
      {successMsg && (
        <div role="status" className="rounded-lg border border-emerald-200 bg-emerald-50 px-4 py-3 text-xs text-emerald-900">
          {successMsg}
        </div>
      )}

      {/* Search & Status Filter Toolbar */}
      <div className="flex flex-col gap-3 rounded-xl border border-slate-200 bg-white p-4 lg:flex-row lg:items-center lg:justify-between">
        <div className="relative flex-1 max-w-md">
          <Search className="pointer-events-none absolute top-1/2 left-3 h-4 w-4 -translate-y-1/2 text-slate-400" />
          <input
            type="search"
            value={search}
            onChange={(e) => setSearch(e.target.value)}
            placeholder="Search by code, name, cost center, or scope..."
            className="h-10 w-full rounded-lg border border-slate-200 bg-slate-50 pr-3 pl-9 text-sm text-slate-900 placeholder:text-slate-400 focus:border-blue-600 focus:bg-white focus:outline-none"
          />
        </div>

        <div className="flex items-center gap-1 rounded-lg bg-slate-100 p-1" role="group" aria-label="Filter departments by status">
          {(
            [
              { key: 'all', label: `All (${departments.length})` },
              { key: 'active', label: `Active (${activeCount})` },
              { key: 'inactive', label: `Inactive (${inactiveCount})` },
            ] as const
          ).map((tab) => (
            <button
              key={tab.key}
              type="button"
              onClick={() => setStatusFilter(tab.key)}
              className={`rounded-md px-3 py-1.5 text-xs font-medium transition-colors whitespace-nowrap shrink-0 ${
                statusFilter === tab.key
                  ? 'bg-white text-slate-900 shadow-xs'
                  : 'text-slate-600 hover:text-slate-900'
              }`}
            >
              {tab.label}
            </button>
          ))}
        </div>
      </div>

      <div className="overflow-hidden rounded-xl border border-slate-200 bg-white">
        <div className="overflow-x-auto">
          <table className="w-full text-left text-sm">
            <thead>
              <tr className="border-b border-slate-200 bg-slate-50/70 text-xs text-slate-500">
                <th className="px-4 py-3 font-medium">Code</th>
                <th className="px-4 py-3 font-medium">Department</th>
                <th className="px-4 py-3 font-medium">Cost Center</th>
                <th className="px-4 py-3 font-medium">Status</th>
                <th className="px-4 py-3 font-medium">Equipment Request Policy</th>
                <th className="px-4 py-3 text-right font-medium">Active Staff</th>
                {isAdmin && <th className="px-4 py-3 text-right font-medium">Actions</th>}
              </tr>
            </thead>
            <tbody className="divide-y divide-slate-100">
              {loading ? (
                Array.from({ length: 5 }).map((_, i) => (
                  <tr key={i}>
                    <td className="px-4 py-3.5"><div className="h-4 w-16 animate-pulse rounded bg-slate-100" /></td>
                    <td className="px-4 py-3.5"><div className="h-4 w-48 animate-pulse rounded bg-slate-100" /></td>
                    <td className="px-4 py-3.5"><div className="h-4 w-20 animate-pulse rounded bg-slate-100" /></td>
                    <td className="px-4 py-3.5"><div className="h-4 w-16 animate-pulse rounded bg-slate-100" /></td>
                    <td className="px-4 py-3.5"><div className="h-4 w-32 animate-pulse rounded bg-slate-100" /></td>
                    <td className="px-4 py-3.5"><div className="ml-auto h-4 w-10 animate-pulse rounded bg-slate-100" /></td>
                    {isAdmin && <td className="px-4 py-3.5"><div className="ml-auto h-4 w-28 animate-pulse rounded bg-slate-100" /></td>}
                  </tr>
                ))
              ) : filteredDepartments.length === 0 ? (
                <tr>
                  <td colSpan={isAdmin ? 7 : 6} className="px-4 py-12 text-center">
                    <Building2 className="mx-auto h-6 w-6 text-slate-300" />
                    <p className="mt-2 text-sm font-medium text-slate-900">
                      {departments.length === 0 ? 'No departments created yet' : 'No departments match your filter'}
                    </p>
                    <p className="mt-1 text-xs text-slate-500">
                      {departments.length === 0
                        ? 'Create a corporate department to begin organizing staff and equipment requests.'
                        : 'Try switching the status filter or clearing your search query.'}
                    </p>
                  </td>
                </tr>
              ) : (
                filteredDepartments.map((dept) => {
                  const activeStaff = dept.employee_count ?? 0;
                  const assignedStaff = dept.assigned_employee_count ?? activeStaff;
                  return (
                    <tr
                      key={dept.id}
                      className={`transition-colors hover:bg-slate-50/75 ${
                        dept.is_active ? '' : 'bg-slate-50/40'
                      }`}
                    >
                      <td className="px-4 py-3 font-mono text-xs font-medium text-slate-700 tabular-nums whitespace-nowrap">
                        {dept.code}
                      </td>
                      <td className="px-4 py-3">
                        <div className="font-medium text-slate-900">{dept.name}</div>
                        {dept.description && (
                          <div className="mt-0.5 text-xs text-slate-500">{dept.description}</div>
                        )}
                      </td>
                      <td className="px-4 py-3 font-mono text-xs text-slate-600 tabular-nums whitespace-nowrap">
                        {dept.cost_center}
                      </td>
                      <td className="px-4 py-3 whitespace-nowrap">
                        {dept.is_active ? (
                          <span className="inline-flex items-center gap-1.5 rounded-md border border-emerald-200 bg-emerald-50 px-2 py-0.5 text-xs font-medium text-emerald-700">
                            <CheckCircle2 className="h-3.5 w-3.5 shrink-0" />
                            Active
                          </span>
                        ) : (
                          <span className="inline-flex items-center gap-1.5 rounded-md border border-slate-200 bg-slate-100 px-2 py-0.5 text-xs font-medium text-slate-600">
                            <MinusCircle className="h-3.5 w-3.5 shrink-0" />
                            Inactive
                          </span>
                        )}
                      </td>
                      <td className="px-4 py-3 text-xs font-medium whitespace-nowrap">
                        {dept.is_active ? (
                          <span className="inline-flex items-center gap-1.5 text-emerald-700">
                            <CheckCircle2 className="h-3.5 w-3.5 shrink-0" />
                            Permitted to Request Equipment
                          </span>
                        ) : (
                          <span className="inline-flex items-center gap-1.5 text-slate-500">
                            <MinusCircle className="h-3.5 w-3.5 shrink-0" />
                            Excluded (Department Inactive)
                          </span>
                        )}
                      </td>
                      <td className="px-4 py-3 text-right whitespace-nowrap">
                        <div className="font-mono text-xs font-semibold text-slate-900 tabular-nums">
                          {activeStaff}
                        </div>
                        {isOversight && assignedStaff > activeStaff && (
                          <div className="font-mono text-[11px] text-slate-500 tabular-nums">
                            {assignedStaff} assigned
                          </div>
                        )}
                      </td>
                      {isAdmin && (
                        <td className="px-4 py-3 text-right whitespace-nowrap">
                          <div className="inline-flex items-center gap-2">
                            <button
                              type="button"
                              onClick={() => openEdit(dept)}
                              className="inline-flex items-center gap-1 rounded-md border border-slate-200 bg-white px-2.5 py-1.5 text-xs font-medium text-slate-700 transition-colors hover:bg-slate-50 whitespace-nowrap shrink-0"
                            >
                              <Edit3 className="h-3.5 w-3.5" />
                              Edit
                            </button>
                            {dept.is_active ? (
                              <button
                                type="button"
                                title={
                                  assignedStaff > 0
                                    ? `Cannot deactivate while ${assignedStaff} employee(s) remain assigned`
                                    : 'Deactivate department'
                                }
                                onClick={() => {
                                  setErrorMsg(null);
                                  setSuccessMsg(null);
                                  setStatusTarget(dept);
                                }}
                                className="inline-flex items-center gap-1 rounded-md border border-red-200 bg-white px-2.5 py-1.5 text-xs font-medium text-red-700 transition-colors hover:bg-red-50 whitespace-nowrap shrink-0"
                              >
                                <Power className="h-3.5 w-3.5" />
                                Deactivate
                              </button>
                            ) : (
                              <button
                                type="button"
                                onClick={() => {
                                  setErrorMsg(null);
                                  setSuccessMsg(null);
                                  setStatusTarget(dept);
                                }}
                                className="inline-flex items-center gap-1 rounded-md border border-emerald-200 bg-white px-2.5 py-1.5 text-xs font-medium text-emerald-700 transition-colors hover:bg-emerald-50 whitespace-nowrap shrink-0"
                              >
                                <RotateCcw className="h-3.5 w-3.5" />
                                Reactivate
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

      {/* Create Department Modal */}
      {createOpen && (
        <div className="fixed inset-0 z-50 flex items-center justify-center bg-[#060B18]/70 p-4 backdrop-blur-xs" role="dialog" aria-modal="true">
          <div className="w-full max-w-md overflow-hidden rounded-xl border border-slate-200 bg-white shadow-2xl">
            <div className="flex items-center justify-between border-b border-slate-200 bg-[#0B1326] px-6 py-4 text-white">
              <div>
                <h2 className="font-display text-base font-semibold">Create Department</h2>
                <p className="text-xs text-slate-300">Equipment request eligibility is enabled automatically</p>
              </div>
              <button type="button" onClick={() => setCreateOpen(false)} className="rounded p-1 text-slate-300 hover:bg-white/10 hover:text-white">
                <X className="h-5 w-5" />
              </button>
            </div>
            <form onSubmit={handleCreate} className="space-y-4 p-6 text-sm">
              <div className="grid grid-cols-2 gap-4">
                <div>
                  <label className="mb-1 block text-xs font-medium text-slate-700">Department Code</label>
                  <input
                    type="text"
                    required
                    value={createForm.code}
                    onChange={(e) => setCreateForm({ ...createForm, code: e.target.value.toUpperCase() })}
                    placeholder="RF-OPS"
                    className="h-10 w-full rounded-lg border border-slate-200 px-3 font-mono text-sm focus:border-blue-600 focus:outline-none"
                  />
                </div>
                <div>
                  <label className="mb-1 block text-xs font-medium text-slate-700">Cost Center</label>
                  <input
                    type="text"
                    required
                    value={createForm.cost_center}
                    onChange={(e) => setCreateForm({ ...createForm, cost_center: e.target.value.toUpperCase() })}
                    placeholder="CC-1070"
                    className="h-10 w-full rounded-lg border border-slate-200 px-3 font-mono text-sm focus:border-blue-600 focus:outline-none"
                  />
                </div>
              </div>
              <div>
                <label className="mb-1 block text-xs font-medium text-slate-700">Department Name</label>
                <input
                  type="text"
                  required
                  value={createForm.name}
                  onChange={(e) => setCreateForm({ ...createForm, name: e.target.value })}
                  placeholder="Radio Frequency Operations"
                  className="h-10 w-full rounded-lg border border-slate-200 px-3 text-sm focus:border-blue-600 focus:outline-none"
                />
              </div>
              <div>
                <label className="mb-1 block text-xs font-medium text-slate-700">Operational Scope</label>
                <textarea
                  rows={3}
                  value={createForm.description}
                  onChange={(e) => setCreateForm({ ...createForm, description: e.target.value })}
                  placeholder="Describe departmental mandate and equipment usage..."
                  className="w-full rounded-lg border border-slate-200 p-3 text-sm focus:border-blue-600 focus:outline-none"
                />
              </div>
              <div className="flex items-center justify-end gap-3 border-t border-slate-100 pt-4">
                <button
                  type="button"
                  onClick={() => setCreateOpen(false)}
                  className="rounded-lg border border-slate-200 px-4 py-2 text-xs font-medium text-slate-700 hover:bg-slate-50"
                >
                  Cancel
                </button>
                <button
                  type="submit"
                  disabled={submittingCreate}
                  className="rounded-lg bg-[#2563EB] px-4 py-2 text-xs font-medium text-white hover:bg-[#1D4ED8] disabled:opacity-60"
                >
                  {submittingCreate ? 'Creating...' : 'Create Department'}
                </button>
              </div>
            </form>
          </div>
        </div>
      )}

      {/* Edit Department Modal */}
      {editingDept && (
        <div className="fixed inset-0 z-50 flex items-center justify-center bg-[#060B18]/70 p-4 backdrop-blur-xs" role="dialog" aria-modal="true">
          <div className="w-full max-w-md overflow-hidden rounded-xl border border-slate-200 bg-white shadow-2xl">
            <div className="flex items-center justify-between border-b border-slate-200 bg-[#0B1326] px-6 py-4 text-white">
              <div>
                <h2 className="font-display text-base font-semibold">Edit Department</h2>
                <p className="font-mono text-xs text-slate-300">{editingDept.code}</p>
              </div>
              <button type="button" onClick={() => setEditingDept(null)} className="rounded p-1 text-slate-300 hover:bg-white/10 hover:text-white">
                <X className="h-5 w-5" />
              </button>
            </div>
            <form onSubmit={handleEdit} className="space-y-4 p-6 text-sm">
              <div className="grid grid-cols-2 gap-4">
                <div>
                  <label className="mb-1 block text-xs font-medium text-slate-700">Department Code</label>
                  <input
                    type="text"
                    required
                    value={editForm.code}
                    onChange={(e) => setEditForm({ ...editForm, code: e.target.value.toUpperCase() })}
                    className="h-10 w-full rounded-lg border border-slate-200 px-3 font-mono text-sm focus:border-blue-600 focus:outline-none"
                  />
                </div>
                <div>
                  <label className="mb-1 block text-xs font-medium text-slate-700">Cost Center</label>
                  <input
                    type="text"
                    required
                    value={editForm.cost_center}
                    onChange={(e) => setEditForm({ ...editForm, cost_center: e.target.value.toUpperCase() })}
                    className="h-10 w-full rounded-lg border border-slate-200 px-3 font-mono text-sm focus:border-blue-600 focus:outline-none"
                  />
                </div>
              </div>
              <div>
                <label className="mb-1 block text-xs font-medium text-slate-700">Department Name</label>
                <input
                  type="text"
                  required
                  value={editForm.name}
                  onChange={(e) => setEditForm({ ...editForm, name: e.target.value })}
                  className="h-10 w-full rounded-lg border border-slate-200 px-3 text-sm focus:border-blue-600 focus:outline-none"
                />
              </div>
              <div>
                <label className="mb-1 block text-xs font-medium text-slate-700">Operational Scope</label>
                <textarea
                  rows={3}
                  value={editForm.description}
                  onChange={(e) => setEditForm({ ...editForm, description: e.target.value })}
                  className="w-full rounded-lg border border-slate-200 p-3 text-sm focus:border-blue-600 focus:outline-none"
                />
              </div>
              <div className="flex items-center justify-end gap-3 border-t border-slate-100 pt-4">
                <button
                  type="button"
                  onClick={() => setEditingDept(null)}
                  className="rounded-lg border border-slate-200 px-4 py-2 text-xs font-medium text-slate-700 hover:bg-slate-50"
                >
                  Cancel
                </button>
                <button
                  type="submit"
                  disabled={submittingEdit}
                  className="rounded-lg bg-[#0F172A] px-4 py-2 text-xs font-medium text-white hover:bg-[#1E293B] disabled:opacity-60"
                >
                  {submittingEdit ? 'Saving...' : 'Save Department'}
                </button>
              </div>
            </form>
          </div>
        </div>
      )}

      {/* Deactivate / Reactivate Department Confirmation Modal */}
      {statusTarget && (
        <div className="fixed inset-0 z-50 flex items-center justify-center bg-[#060B18]/70 p-4 backdrop-blur-xs" role="dialog" aria-modal="true">
          <div className="w-full max-w-md rounded-xl border border-slate-200 bg-white p-6 shadow-2xl">
            <h2 className="font-display text-base font-semibold text-slate-900">
              {statusTarget.is_active ? 'Deactivate Department' : 'Reactivate Department'}
            </h2>
            {deactivationBlockedByEmployees ? (
              <div className="mt-3 rounded-lg border border-red-200 bg-red-50 p-3.5 text-xs leading-relaxed text-red-900">
                Cannot deactivate <span className="font-semibold">{statusTarget.name} ({statusTarget.code})</span> while{' '}
                <span className="font-mono font-semibold">{statusTargetAssignedCount}</span>{' '}
                {statusTargetAssignedCount === 1 ? 'employee remains' : 'employees remain'} assigned to it.
                Reassign all employees in the Employee Directory first. Existing department records and audit logs remain preserved.
              </div>
            ) : (
              <p className="mt-2 text-sm leading-relaxed text-slate-600">
                {statusTarget.is_active
                  ? `Deactivating ${statusTarget.name} (${statusTarget.code}) preserves its database record and audit history while excluding it from new employee registration and future equipment request forms.`
                  : `Reactivating ${statusTarget.name} (${statusTarget.code}) restores Active status and makes it selectable again for employee onboarding and equipment requests.`}
              </p>
            )}
            <div className="mt-6 flex items-center justify-end gap-3">
              <button
                type="button"
                onClick={() => setStatusTarget(null)}
                className="rounded-lg border border-slate-200 px-4 py-2 text-xs font-medium text-slate-700 hover:bg-slate-50"
              >
                {deactivationBlockedByEmployees ? 'Close' : 'Cancel'}
              </button>
              <button
                type="button"
                disabled={submittingStatus || deactivationBlockedByEmployees}
                onClick={handleStatusConfirm}
                className={`rounded-lg px-4 py-2 text-xs font-medium text-white disabled:cursor-not-allowed disabled:opacity-50 ${
                  statusTarget.is_active
                    ? 'bg-red-600 hover:bg-red-700'
                    : 'bg-emerald-600 hover:bg-emerald-700'
                }`}
              >
                {submittingStatus
                  ? 'Updating...'
                  : statusTarget.is_active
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
