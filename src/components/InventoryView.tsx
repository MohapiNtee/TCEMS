import React, { useCallback, useEffect, useMemo, useState } from 'react';
import { motion } from 'motion/react';
import {
  AlertTriangle,
  ArrowUpRight,
  Check,
  CheckCircle2,
  ClipboardCopy,
  Database,
  Edit3,
  FileSpreadsheet,
  FolderPlus,
  Layers,
  MapPin,
  Package,
  PackagePlus,
  Plus,
  RefreshCw,
  Search,
  ShieldCheck,
  TrendingUp,
  X,
} from 'lucide-react';
import { tcemsApi } from '../lib/api';
import { formatDateTime } from '../lib/roles';
import { EquipmentPassportModal, getEquipmentStatusMeta } from './EquipmentPassportModal';
import { InventoryImportModal } from './InventoryImportModal';
import {
  EQUIPMENT_CONDITIONS,
  EQUIPMENT_STATUSES,
  EQUIPMENT_TRACKING_MODES,
  MANUAL_OPERATIONAL_STATUSES,
  WORKFLOW_LOCKED_STATUSES,
  type Employee,
  type EquipmentCategory,
  type EquipmentCondition,
  type EquipmentItem,
  type EquipmentStatus,
  type EquipmentTrackingMode,
  type EquipmentType,
  type InventoryOverview,
  type RequestableAvailabilityItem,
} from '../types/tcems';

interface InventoryViewProps {
  token: string;
  currentUser: Employee;
}

type OversightTab = 'stock' | 'catalog' | 'movements';

export const InventoryView: React.FC<InventoryViewProps> = ({ token, currentUser }) => {
  const isStockController = currentUser.role === 'Stock Controller';
  const isAdmin = currentUser.role === 'Administrator';
  const canManageConfig = isStockController || isAdmin;
  const isOversight =
    isStockController ||
    isAdmin ||
    currentUser.role === 'Finance Manager' ||
    currentUser.role === 'Managing Director';

  const [activeTab, setActiveTab] = useState<OversightTab>('stock');
  const [loading, setLoading] = useState(true);
  const [errorMsg, setErrorMsg] = useState<string | null>(null);
  const [successMsg, setSuccessMsg] = useState<string | null>(null);
  const [copiedMigration, setCopiedMigration] = useState(false);

  const [overview, setOverview] = useState<InventoryOverview | null>(null);
  const [categories, setCategories] = useState<EquipmentCategory[]>([]);
  const [types, setTypes] = useState<EquipmentType[]>([]);
  const [items, setItems] = useState<EquipmentItem[]>([]);
  const [availability, setAvailability] = useState<RequestableAvailabilityItem[]>([]);

  // Filters
  const [search, setSearch] = useState('');
  const [statusFilter, setStatusFilter] = useState<'ALL' | EquipmentStatus>('ALL');
  const [categoryFilter, setCategoryFilter] = useState<string>('ALL');
  const [trackingFilter, setTrackingFilter] = useState<'ALL' | EquipmentTrackingMode>('ALL');

  // Modals
  const [passportItemId, setPassportItemId] = useState<string | null>(null);
  const [importOpen, setImportOpen] = useState(false);

  // Receive stock modal
  const [receiveOpen, setReceiveOpen] = useState(false);
  const [submittingReceive, setSubmittingReceive] = useState(false);
  const [receiveForm, setReceiveForm] = useState({
    equipment_type_id: '',
    condition: 'New' as EquipmentCondition,
    current_location: 'Main Warehouse - Bay A',
    date_received: new Date().toISOString().slice(0, 10),
    quantity: 1,
    status: 'Available' as EquipmentStatus,
    kit_serial_number: '',
    ut_id: '',
    router_serial_number: '',
    notes: '',
  });

  // Increase stock modal
  const [increaseTarget, setIncreaseTarget] = useState<EquipmentItem | null>(null);
  const [submittingIncrease, setSubmittingIncrease] = useState(false);
  const [increaseForm, setIncreaseForm] = useState({
    added_quantity: 1,
    current_location: '',
    reason: 'Warehouse stock replenishment',
  });

  // Adjust quantity batch breakdown modal
  const [adjustTarget, setAdjustTarget] = useState<EquipmentItem | null>(null);
  const [submittingAdjust, setSubmittingAdjust] = useState(false);
  const [adjustForm, setAdjustForm] = useState({
    from_status: 'Available' as EquipmentStatus,
    to_status: 'Faulty' as EquipmentStatus,
    quantity: 1,
    current_location: '',
    reason: 'Partial batch inspection adjustment',
  });

  // Update item state modal
  const [editItemTarget, setEditItemTarget] = useState<EquipmentItem | null>(null);
  const [submittingEditItem, setSubmittingEditItem] = useState(false);
  const [editItemForm, setEditItemForm] = useState({
    status: 'Available' as EquipmentStatus,
    condition: 'New' as EquipmentCondition,
    current_location: '',
    notes: '',
    reason: '',
  });

  // Category modal
  const [categoryModalMode, setCategoryModalMode] = useState<'create' | 'edit' | null>(null);
  const [editingCategory, setEditingCategory] = useState<EquipmentCategory | null>(null);
  const [submittingCategory, setSubmittingCategory] = useState(false);
  const [categoryForm, setCategoryForm] = useState({
    code: '',
    name: '',
    description: '',
    is_active: true,
  });

  // Equipment type modal
  const [typeModalMode, setTypeModalMode] = useState<'create' | 'edit' | null>(null);
  const [editingType, setEditingType] = useState<EquipmentType | null>(null);
  const [submittingType, setSubmittingType] = useState(false);
  const [typeForm, setTypeForm] = useState({
    category_id: '',
    sku_code: '',
    name: '',
    manufacturer: '',
    model: '',
    tracking_mode: 'serialized' as EquipmentTrackingMode,
    requires_kit_serial: true,
    requires_ut_id: false,
    requires_router_serial: false,
    description: '',
    is_active: true,
  });

  const loadInventoryData = useCallback(async () => {
    setLoading(true);
    setErrorMsg(null);
    try {
      const ov = await tcemsApi.getInventoryOverview(token);
      setOverview(ov);

      if (ov.migrationRequired) {
        setCategories([]);
        setTypes([]);
        setItems([]);
        setAvailability([]);
        return;
      }

      if (isOversight) {
        const [catRes, typeRes, itemRes] = await Promise.all([
          tcemsApi.getInventoryCategories(token),
          tcemsApi.getInventoryTypes(token),
          tcemsApi.getInventoryItems(token, {
            search: search.trim() || undefined,
            status: statusFilter,
            category_id: categoryFilter,
            tracking_mode: trackingFilter,
          }),
        ]);
        setCategories(catRes.categories);
        setTypes(typeRes.types);
        setItems(itemRes.items);
      } else {
        const [catRes, availRes] = await Promise.all([
          tcemsApi.getInventoryCategories(token),
          tcemsApi.getRequestableAvailability(token, {
            search: search.trim() || undefined,
            category_id: categoryFilter,
          }),
        ]);
        setCategories(catRes.categories);
        setAvailability(availRes.availability);
      }
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : 'Unable to load inventory data.');
    } finally {
      setLoading(false);
    }
  }, [token, isOversight, search, statusFilter, categoryFilter, trackingFilter]);

  useEffect(() => {
    loadInventoryData();
  }, [loadInventoryData]);

  const activeCategories = useMemo(() => categories.filter((c) => c.is_active), [categories]);
  const activeTypes = useMemo(
    () => types.filter((t) => t.is_active && t.category?.is_active !== false),
    [types]
  );

  const selectedReceiveType = useMemo(
    () => types.find((t) => t.id === receiveForm.equipment_type_id) || null,
    [types, receiveForm.equipment_type_id]
  );

  const handleCopyMigration003 = async () => {
    try {
      const sql = await tcemsApi.getMigrationSql('003_inventory_management.sql');
      await navigator.clipboard.writeText(sql);
      setCopiedMigration(true);
      setTimeout(() => setCopiedMigration(false), 3000);
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : 'Unable to copy SQL migration.');
    }
  };

  // Receive new stock
  const openReceiveModal = () => {
    setErrorMsg(null);
    setSuccessMsg(null);
    const defaultType = activeTypes[0];
    setReceiveForm({
      equipment_type_id: defaultType?.id || '',
      condition: 'New',
      current_location: 'Main Warehouse - Bay A',
      date_received: new Date().toISOString().slice(0, 10),
      quantity: 1,
      status: 'Available',
      kit_serial_number: '',
      ut_id: '',
      router_serial_number: '',
      notes: '',
    });
    setReceiveOpen(true);
  };

  const handleReceiveSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!selectedReceiveType) return;
    setErrorMsg(null);
    setSuccessMsg(null);
    setSubmittingReceive(true);
    try {
      const isSerialized = selectedReceiveType.tracking_mode === 'serialized';
      const res = await tcemsApi.receiveEquipmentStock(token, {
        equipment_type_id: receiveForm.equipment_type_id,
        condition: receiveForm.condition,
        current_location: receiveForm.current_location,
        date_received: receiveForm.date_received,
        quantity: isSerialized ? 1 : Number(receiveForm.quantity),
        status: receiveForm.status,
        kit_serial_number: isSerialized ? receiveForm.kit_serial_number.trim() || undefined : undefined,
        ut_id: isSerialized ? receiveForm.ut_id.trim() || undefined : undefined,
        router_serial_number: isSerialized ? receiveForm.router_serial_number.trim() || undefined : undefined,
        notes: receiveForm.notes.trim() || undefined,
      });
      setReceiveOpen(false);
      setSuccessMsg(
        `Received ${res.item.equipment_name} with generated Asset ID ${res.item.asset_id}.`
      );
      await loadInventoryData();
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : 'Unable to receive stock.');
    } finally {
      setSubmittingReceive(false);
    }
  };

  // Increase quantity stock
  const openIncreaseModal = (item: EquipmentItem) => {
    setErrorMsg(null);
    setSuccessMsg(null);
    setIncreaseTarget(item);
    setIncreaseForm({
      added_quantity: 1,
      current_location: item.current_location,
      reason: 'Warehouse stock replenishment',
    });
  };

  const handleIncreaseSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!increaseTarget) return;
    setErrorMsg(null);
    setSubmittingIncrease(true);
    try {
      const res = await tcemsApi.increaseEquipmentStock(token, increaseTarget.id, {
        added_quantity: Number(increaseForm.added_quantity),
        current_location: increaseForm.current_location.trim() || undefined,
        reason: increaseForm.reason.trim() || undefined,
      });
      setIncreaseTarget(null);
      setSuccessMsg(
        `Updated ${res.item.asset_id} stock quantity to ${res.item.quantity} units.`
      );
      await loadInventoryData();
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : 'Unable to increase stock.');
    } finally {
      setSubmittingIncrease(false);
    }
  };

  // Adjust partial quantity breakdown
  const openAdjustModal = (item: EquipmentItem) => {
    setErrorMsg(null);
    setSuccessMsg(null);
    const defaultFrom: EquipmentStatus =
      (item.available_quantity ?? 0) > 0
        ? 'Available'
        : (item.under_maintenance_quantity ?? 0) > 0
          ? 'Under Maintenance'
          : 'Faulty';
    const defaultTo: EquipmentStatus = defaultFrom === 'Available' ? 'Faulty' : 'Available';
    setAdjustTarget(item);
    setAdjustForm({
      from_status: defaultFrom,
      to_status: defaultTo,
      quantity: 1,
      current_location: item.current_location,
      reason: 'Partial batch inspection adjustment',
    });
  };

  const handleAdjustSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!adjustTarget) return;
    setErrorMsg(null);
    setSubmittingAdjust(true);
    try {
      const res = await tcemsApi.adjustQuantityBatchBreakdown(token, adjustTarget.id, {
        from_status: adjustForm.from_status,
        to_status: adjustForm.to_status,
        quantity: Number(adjustForm.quantity),
        current_location: adjustForm.current_location.trim() || undefined,
        reason: adjustForm.reason.trim() || undefined,
      });
      setAdjustTarget(null);
      setSuccessMsg(
        `Adjusted ${res.item.asset_id}: ${res.item.available_quantity} available of ${res.item.quantity} total units.`
      );
      await loadInventoryData();
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : 'Unable to adjust quantity breakdown.');
    } finally {
      setSubmittingAdjust(false);
    }
  };

  // Update equipment item state
  const openEditItemModal = (item: EquipmentItem) => {
    setErrorMsg(null);
    setSuccessMsg(null);
    setEditItemTarget(item);
    setEditItemForm({
      status: item.status,
      condition: item.condition,
      current_location: item.current_location,
      notes: item.notes,
      reason: 'Operational custody update',
    });
  };

  const handleEditItemSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!editItemTarget) return;
    setErrorMsg(null);
    setSubmittingEditItem(true);
    try {
      const res = await tcemsApi.updateEquipmentItem(token, editItemTarget.id, editItemForm);
      setEditItemTarget(null);
      setSuccessMsg(`Updated Asset ${res.item.asset_id} (${res.item.status} · ${res.item.current_location}).`);
      await loadInventoryData();
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : 'Unable to update equipment record.');
    } finally {
      setSubmittingEditItem(false);
    }
  };

  // Category CRUD
  const openCreateCategory = () => {
    setErrorMsg(null);
    setEditingCategory(null);
    setCategoryForm({ code: '', name: '', description: '', is_active: true });
    setCategoryModalMode('create');
  };

  const openEditCategory = (cat: EquipmentCategory) => {
    setErrorMsg(null);
    setEditingCategory(cat);
    setCategoryForm({
      code: cat.code,
      name: cat.name,
      description: cat.description,
      is_active: cat.is_active,
    });
    setCategoryModalMode('edit');
  };

  const handleCategorySubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    setErrorMsg(null);
    setSuccessMsg(null);
    setSubmittingCategory(true);
    try {
      if (categoryModalMode === 'create') {
        await tcemsApi.createInventoryCategory(token, {
          code: categoryForm.code,
          name: categoryForm.name,
          description: categoryForm.description,
        });
        setSuccessMsg(`Created equipment category ${categoryForm.name}.`);
      } else if (categoryModalMode === 'edit' && editingCategory) {
        await tcemsApi.updateInventoryCategory(token, editingCategory.id, categoryForm);
        setSuccessMsg(`Updated equipment category ${categoryForm.name}.`);
      }
      setCategoryModalMode(null);
      await loadInventoryData();
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : 'Unable to save equipment category.');
    } finally {
      setSubmittingCategory(false);
    }
  };

  // Equipment Type CRUD
  const openCreateType = () => {
    setErrorMsg(null);
    setEditingType(null);
    setTypeForm({
      category_id: activeCategories[0]?.id || '',
      sku_code: '',
      name: '',
      manufacturer: '',
      model: '',
      tracking_mode: 'serialized',
      requires_kit_serial: true,
      requires_ut_id: false,
      requires_router_serial: false,
      description: '',
      is_active: true,
    });
    setTypeModalMode('create');
  };

  const openEditType = (eqType: EquipmentType) => {
    setErrorMsg(null);
    setEditingType(eqType);
    setTypeForm({
      category_id: eqType.category_id,
      sku_code: eqType.sku_code,
      name: eqType.name,
      manufacturer: eqType.manufacturer,
      model: eqType.model,
      tracking_mode: eqType.tracking_mode,
      requires_kit_serial: Boolean(eqType.requires_kit_serial),
      requires_ut_id: Boolean(eqType.requires_ut_id),
      requires_router_serial: Boolean(eqType.requires_router_serial),
      description: eqType.description,
      is_active: eqType.is_active,
    });
    setTypeModalMode('edit');
  };

  const handleTypeSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    setErrorMsg(null);
    setSuccessMsg(null);
    setSubmittingType(true);
    try {
      if (typeModalMode === 'create') {
        await tcemsApi.createInventoryType(token, {
          category_id: typeForm.category_id,
          sku_code: typeForm.sku_code,
          name: typeForm.name,
          manufacturer: typeForm.manufacturer,
          model: typeForm.model,
          tracking_mode: typeForm.tracking_mode,
          requires_kit_serial: typeForm.tracking_mode === 'serialized' ? typeForm.requires_kit_serial : false,
          requires_ut_id: typeForm.tracking_mode === 'serialized' ? typeForm.requires_ut_id : false,
          requires_router_serial: typeForm.tracking_mode === 'serialized' ? typeForm.requires_router_serial : false,
          description: typeForm.description,
        });
        setSuccessMsg(`Registered equipment type ${typeForm.name} (${typeForm.sku_code}).`);
      } else if (typeModalMode === 'edit' && editingType) {
        await tcemsApi.updateInventoryType(token, editingType.id, {
          category_id: typeForm.category_id,
          name: typeForm.name,
          manufacturer: typeForm.manufacturer,
          model: typeForm.model,
          tracking_mode: typeForm.tracking_mode,
          requires_kit_serial: typeForm.tracking_mode === 'serialized' ? typeForm.requires_kit_serial : false,
          requires_ut_id: typeForm.tracking_mode === 'serialized' ? typeForm.requires_ut_id : false,
          requires_router_serial: typeForm.tracking_mode === 'serialized' ? typeForm.requires_router_serial : false,
          description: typeForm.description,
          is_active: typeForm.is_active,
        });
        setSuccessMsg(`Updated equipment type ${typeForm.name}.`);
      }
      setTypeModalMode(null);
      await loadInventoryData();
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : 'Unable to save equipment type.');
    } finally {
      setSubmittingType(false);
    }
  };

  // Pre-migration database state
  if (overview?.migrationRequired) {
    return (
      <motion.div
        initial={{ opacity: 0, y: 6 }}
        animate={{ opacity: 1, y: 0 }}
        transition={{ duration: 0.25, ease: [0.16, 1, 0.3, 1] }}
        className="space-y-6"
      >
        <div className="rounded-xl border border-amber-200 bg-white p-8">
          <div className="flex items-start gap-4">
            <div className="flex h-10 w-10 shrink-0 items-center justify-center rounded-lg bg-amber-50 text-amber-700">
              <Database className="h-5 w-5" />
            </div>
            <div className="min-w-0 flex-1 space-y-3">
              <div>
                <p className="text-xs font-semibold tracking-wider text-amber-700 uppercase">
                  Inventory Migration Required
                </p>
                <h1 className="font-display mt-1 text-xl font-semibold text-slate-900">
                  Apply Migration 003_inventory_management.sql in Supabase
                </h1>
              </div>
              <p className="max-w-2xl text-sm leading-relaxed text-slate-600">
                Your existing employee, department, authentication, and audit tables are preserved. Run the incremental migration{' '}
                <span className="font-mono text-xs font-medium text-slate-800">
                  supabase/migrations/003_inventory_management.sql
                </span>{' '}
                in your Supabase SQL Editor to activate inventory tables, RLS policies, and atomic stock transactions.
              </p>
              <div className="flex flex-wrap items-center gap-3 pt-1">
                <button
                  type="button"
                  onClick={handleCopyMigration003}
                  className="inline-flex items-center gap-2 rounded-lg bg-[#0F172A] px-4 py-2 text-xs font-medium text-white hover:bg-[#1E293B]"
                >
                  {copiedMigration ? (
                    <>
                      <Check className="h-3.5 w-3.5 text-emerald-400" />
                      Copied 003_inventory_management.sql
                    </>
                  ) : (
                    <>
                      <ClipboardCopy className="h-3.5 w-3.5" />
                      Copy 003_inventory_management.sql
                    </>
                  )}
                </button>
                <button
                  type="button"
                  onClick={loadInventoryData}
                  className="inline-flex items-center gap-2 rounded-lg border border-slate-200 bg-white px-4 py-2 text-xs font-medium text-slate-700 hover:bg-slate-50"
                >
                  <RefreshCw className="h-3.5 w-3.5" />
                  Verify & Reload
                </button>
              </div>
            </div>
          </div>
        </div>
      </motion.div>
    );
  }

  return (
    <motion.div
      initial={{ opacity: 0, y: 6 }}
      animate={{ opacity: 1, y: 0 }}
      transition={{ duration: 0.25, ease: [0.16, 1, 0.3, 1] }}
      className="space-y-6"
    >
      {/* Top Header */}
      <div className="flex flex-col gap-4 lg:flex-row lg:items-center lg:justify-between">
        <div>
          <h1 className="font-display text-2xl font-semibold tracking-tight text-slate-900">
            {isOversight ? 'Equipment Inventory & Asset Custody' : 'Available Equipment Catalog'}
          </h1>
          <p className="mt-1 text-sm text-slate-600">
            {isStockController
              ? 'Receive serialized hardware and quantity accessories, generate unique Asset IDs, and track every custody movement.'
              : isAdmin
                ? 'Configure equipment categories and catalog types while maintaining read-only visibility across warehouse stock.'
                : isOversight
                  ? 'Executive & financial read-only oversight across stock posture, unit statuses, and Digital Equipment Passports.'
                  : 'Browse live requestable equipment availability across T-Connect warehouse locations.'}
          </p>
        </div>

        <div className="flex flex-wrap items-center gap-2.5 shrink-0">
          <button
            type="button"
            onClick={loadInventoryData}
            className="inline-flex items-center gap-2 rounded-lg border border-slate-200 bg-white px-3.5 py-2 text-xs font-medium text-slate-700 transition-colors hover:bg-slate-50 whitespace-nowrap"
          >
            <RefreshCw className={`h-3.5 w-3.5 ${loading ? 'animate-spin' : ''}`} />
            Refresh
          </button>

          {isStockController && (
            <>
              <button
                type="button"
                onClick={() => {
                  setErrorMsg(null);
                  setSuccessMsg(null);
                  setImportOpen(true);
                }}
                className="inline-flex items-center gap-2 rounded-lg border border-slate-200 bg-white px-3.5 py-2 text-xs font-medium text-slate-700 transition-colors hover:bg-slate-50 whitespace-nowrap"
              >
                <FileSpreadsheet className="h-3.5 w-3.5 text-blue-700" />
                Bulk Import
              </button>
              <button
                type="button"
                disabled={activeTypes.length === 0}
                title={activeTypes.length === 0 ? 'Register at least one active Equipment Type first' : undefined}
                onClick={openReceiveModal}
                className="inline-flex items-center gap-2 rounded-lg bg-[#2563EB] px-4 py-2 text-xs font-medium text-white shadow-xs transition-colors hover:bg-[#1D4ED8] disabled:cursor-not-allowed disabled:opacity-50 whitespace-nowrap"
              >
                <PackagePlus className="h-4 w-4" />
                Receive Stock
              </button>
            </>
          )}
        </div>
      </div>

      {/* Role Governance Banner for Non-Stock-Controller Oversight Roles */}
      {isOversight && !isStockController && (
        <div className="flex items-start gap-3 rounded-xl border border-blue-200 bg-blue-50/70 px-4 py-3 text-xs text-blue-950">
          <ShieldCheck className="mt-0.5 h-4 w-4 shrink-0 text-blue-700" />
          <div>
            {isAdmin ? (
              <span>
                <span className="font-semibold">Administrator Configuration Scope:</span> You can create and manage Equipment Categories and Equipment Types under the <span className="font-medium">Categories & Types</span> tab. Physical stock intake and status updates remain restricted to Stock Controllers.
              </span>
            ) : (
              <span>
                <span className="font-semibold">{currentUser.role} Read-Only Oversight:</span> You have full read-only visibility across warehouse totals, asset statuses, stock movements, and Digital Equipment Passports.
              </span>
            )}
          </div>
        </div>
      )}

      {errorMsg && (
        <div role="alert" className="flex items-start gap-2 rounded-lg border border-red-200 bg-red-50 px-4 py-3 text-xs text-red-800">
          <AlertTriangle className="mt-0.5 h-4 w-4 shrink-0" />
          <span>{errorMsg}</span>
        </div>
      )}
      {successMsg && (
        <div role="status" className="flex items-start gap-2 rounded-lg border border-emerald-200 bg-emerald-50 px-4 py-3 text-xs text-emerald-900">
          <CheckCircle2 className="mt-0.5 h-4 w-4 shrink-0 text-emerald-700" />
          <span>{successMsg}</span>
        </div>
      )}

      {/* OVERSIGHT VIEW (Stock Controller, Admin, Finance Manager, Managing Director) */}
      {isOversight ? (
        <>
          {/* Live Inventory Dashboard KPI Strip */}
          <section aria-label="Inventory Statistics" className="grid grid-cols-2 gap-3.5 md:grid-cols-3 lg:grid-cols-6">
            <div className="rounded-xl border border-slate-200 bg-white p-4">
              <p className="text-xs font-medium text-slate-500">Total Equipment</p>
              <p className="font-display mt-1.5 text-2xl font-semibold text-slate-900 tabular-nums">
                {loading ? '—' : overview?.totalEquipment ?? 0}
              </p>
              <p className="mt-0.5 text-[11px] text-slate-500 tabular-nums">
                {overview?.totalRecords ?? 0} asset records
              </p>
            </div>
            <div className="rounded-xl border border-slate-200 bg-white p-4">
              <p className="text-xs font-medium text-slate-500">Available</p>
              <p className="font-display mt-1.5 text-2xl font-semibold text-emerald-700 tabular-nums">
                {loading ? '—' : overview?.availableEquipment ?? 0}
              </p>
              <p className="mt-0.5 text-[11px] text-slate-500">Ready for allocation</p>
            </div>
            <div className="rounded-xl border border-slate-200 bg-white p-4">
              <p className="text-xs font-medium text-slate-500">Reserved</p>
              <p className="font-display mt-1.5 text-2xl font-semibold text-blue-700 tabular-nums">
                {loading ? '—' : overview?.reservedEquipment ?? 0}
              </p>
              <p className="mt-0.5 text-[11px] text-slate-500">Pending dispatch</p>
            </div>
            <div className="rounded-xl border border-slate-200 bg-white p-4">
              <p className="text-xs font-medium text-slate-500">Released</p>
              <p className="font-display mt-1.5 text-2xl font-semibold text-indigo-700 tabular-nums">
                {loading ? '—' : overview?.releasedEquipment ?? 0}
              </p>
              <p className="mt-0.5 text-[11px] text-slate-500">Out for deployment</p>
            </div>
            <div className="rounded-xl border border-slate-200 bg-white p-4">
              <p className="text-xs font-medium text-slate-500">Installed</p>
              <p className="font-display mt-1.5 text-2xl font-semibold text-cyan-800 tabular-nums">
                {loading ? '—' : overview?.installedEquipment ?? 0}
              </p>
              <p className="mt-0.5 text-[11px] text-slate-500">Active in field</p>
            </div>
            <div className="rounded-xl border border-slate-200 bg-white p-4">
              <p className="text-xs font-medium text-slate-500">Faulty</p>
              <p className="font-display mt-1.5 text-2xl font-semibold text-red-700 tabular-nums">
                {loading ? '—' : overview?.faultyEquipment ?? 0}
              </p>
              <p className="mt-0.5 text-[11px] text-slate-500 tabular-nums">
                +{overview?.underMaintenanceEquipment ?? 0} in maintenance
              </p>
            </div>
          </section>

          {/* Segmented Tabs */}
          <div className="flex flex-wrap items-center justify-between gap-4 border-b border-slate-200 pb-3">
            <div className="inline-flex items-center gap-1 rounded-lg bg-slate-100 p-1" role="tablist">
              <button
                type="button"
                role="tab"
                aria-selected={activeTab === 'stock'}
                onClick={() => setActiveTab('stock')}
                className={`rounded-md px-3.5 py-1.5 text-xs font-medium transition-colors whitespace-nowrap ${
                  activeTab === 'stock'
                    ? 'bg-white text-slate-900 shadow-xs'
                    : 'text-slate-600 hover:text-slate-900'
                }`}
              >
                Inventory Stock ({items.length})
              </button>
              <button
                type="button"
                role="tab"
                aria-selected={activeTab === 'catalog'}
                onClick={() => setActiveTab('catalog')}
                className={`rounded-md px-3.5 py-1.5 text-xs font-medium transition-colors whitespace-nowrap ${
                  activeTab === 'catalog'
                    ? 'bg-white text-slate-900 shadow-xs'
                    : 'text-slate-600 hover:text-slate-900'
                }`}
              >
                Categories & Types ({categories.length} / {types.length})
              </button>
              <button
                type="button"
                role="tab"
                aria-selected={activeTab === 'movements'}
                onClick={() => setActiveTab('movements')}
                className={`rounded-md px-3.5 py-1.5 text-xs font-medium transition-colors whitespace-nowrap ${
                  activeTab === 'movements'
                    ? 'bg-white text-slate-900 shadow-xs'
                    : 'text-slate-600 hover:text-slate-900'
                }`}
              >
                Recent Stock Movements ({overview?.recentMovements.length ?? 0})
              </button>
            </div>

            {canManageConfig && activeTab === 'catalog' && (
              <div className="flex items-center gap-2">
                <button
                  type="button"
                  onClick={openCreateCategory}
                  className="inline-flex items-center gap-1.5 rounded-lg border border-slate-200 bg-white px-3 py-1.5 text-xs font-medium text-slate-700 hover:bg-slate-50"
                >
                  <FolderPlus className="h-3.5 w-3.5 text-blue-700" />
                  New Category
                </button>
                <button
                  type="button"
                  disabled={activeCategories.length === 0}
                  onClick={openCreateType}
                  className="inline-flex items-center gap-1.5 rounded-lg bg-[#0F172A] px-3 py-1.5 text-xs font-medium text-white hover:bg-[#1E293B] disabled:opacity-50"
                >
                  <Plus className="h-3.5 w-3.5" />
                  Register Equipment Type
                </button>
              </div>
            )}
          </div>

          {/* TAB 1: INVENTORY STOCK */}
          {activeTab === 'stock' && (
            <div className="space-y-4">
              {/* Filter Bar */}
              <div className="flex flex-col gap-3 rounded-xl border border-slate-200 bg-white p-4 lg:flex-row lg:items-center lg:justify-between">
                <div className="relative flex-1 max-w-md">
                  <Search className="pointer-events-none absolute top-1/2 left-3 h-4 w-4 -translate-y-1/2 text-slate-400" />
                  <input
                    type="search"
                    value={search}
                    onChange={(e) => setSearch(e.target.value)}
                    placeholder="Search Asset ID, equipment, Kit S/N, UT ID, Router S/N, location..."
                    className="h-10 w-full rounded-lg border border-slate-200 bg-slate-50 pr-3 pl-9 text-sm text-slate-900 placeholder:text-slate-400 focus:border-blue-600 focus:bg-white focus:outline-none"
                  />
                </div>

                <div className="flex flex-wrap items-center gap-2.5">
                  <select
                    aria-label="Filter by equipment status"
                    value={statusFilter}
                    onChange={(e) => setStatusFilter(e.target.value as 'ALL' | EquipmentStatus)}
                    className="h-10 rounded-lg border border-slate-200 bg-white px-3 text-xs font-medium text-slate-700 focus:border-blue-600 focus:outline-none"
                  >
                    <option value="ALL">All Statuses</option>
                    {EQUIPMENT_STATUSES.map((st) => (
                      <option key={st} value={st}>
                        {st}
                      </option>
                    ))}
                  </select>

                  <select
                    aria-label="Filter by equipment category"
                    value={categoryFilter}
                    onChange={(e) => setCategoryFilter(e.target.value)}
                    className="h-10 rounded-lg border border-slate-200 bg-white px-3 text-xs font-medium text-slate-700 focus:border-blue-600 focus:outline-none"
                  >
                    <option value="ALL">All Categories</option>
                    {categories.map((cat) => (
                      <option key={cat.id} value={cat.id}>
                        {cat.name}
                      </option>
                    ))}
                  </select>

                  <select
                    aria-label="Filter by tracking mode"
                    value={trackingFilter}
                    onChange={(e) => setTrackingFilter(e.target.value as 'ALL' | EquipmentTrackingMode)}
                    className="h-10 rounded-lg border border-slate-200 bg-white px-3 text-xs font-medium text-slate-700 focus:border-blue-600 focus:outline-none"
                  >
                    <option value="ALL">All Tracking Modes</option>
                    <option value="serialized">Serialized Assets</option>
                    <option value="quantity">Quantity Accessories</option>
                  </select>
                </div>
              </div>

              {/* Inventory Table */}
              <div className="overflow-hidden rounded-xl border border-slate-200 bg-white">
                <div className="overflow-x-auto">
                  <table className="w-full text-left text-sm">
                    <thead>
                      <tr className="border-b border-slate-200 bg-slate-50/70 text-xs text-slate-500">
                        <th className="px-4 py-3 font-medium">Asset ID</th>
                        <th className="px-4 py-3 font-medium">Equipment & Model</th>
                        <th className="px-4 py-3 font-medium">Serials / Tracking</th>
                        <th className="px-4 py-3 font-medium">Status</th>
                        <th className="px-4 py-3 font-medium">Location & Condition</th>
                        <th className="px-4 py-3 text-right font-medium">Qty</th>
                        <th className="px-4 py-3 text-right font-medium">Actions</th>
                      </tr>
                    </thead>
                    <tbody className="divide-y divide-slate-100">
                      {loading ? (
                        Array.from({ length: 5 }).map((_, idx) => (
                          <tr key={idx}>
                            <td className="px-4 py-3.5"><div className="h-4 w-24 animate-pulse rounded bg-slate-100" /></td>
                            <td className="px-4 py-3.5"><div className="h-4 w-44 animate-pulse rounded bg-slate-100" /></td>
                            <td className="px-4 py-3.5"><div className="h-4 w-36 animate-pulse rounded bg-slate-100" /></td>
                            <td className="px-4 py-3.5"><div className="h-4 w-20 animate-pulse rounded bg-slate-100" /></td>
                            <td className="px-4 py-3.5"><div className="h-4 w-32 animate-pulse rounded bg-slate-100" /></td>
                            <td className="px-4 py-3.5"><div className="ml-auto h-4 w-8 animate-pulse rounded bg-slate-100" /></td>
                            <td className="px-4 py-3.5"><div className="ml-auto h-4 w-24 animate-pulse rounded bg-slate-100" /></td>
                          </tr>
                        ))
                      ) : items.length === 0 ? (
                        <tr>
                          <td colSpan={7} className="px-4 py-12 text-center">
                            <Package className="mx-auto h-6 w-6 text-slate-300" />
                            <p className="mt-2 text-sm font-medium text-slate-900">
                              No equipment items match the current filters
                            </p>
                            <p className="mt-1 text-xs text-slate-500">
                              {isStockController
                                ? 'Receive new stock or run a validated Excel/CSV bulk import to populate warehouse inventory.'
                                : 'Stock Controllers receive and maintain physical equipment records here.'}
                            </p>
                          </td>
                        </tr>
                      ) : (
                        items.map((item) => {
                          const statusMeta = getEquipmentStatusMeta(item.status);
                          const StatusIcon = statusMeta.icon;
                          return (
                            <tr key={item.id} className="transition-colors hover:bg-slate-50/75">
                              <td className="px-4 py-3 whitespace-nowrap">
                                <button
                                  type="button"
                                  onClick={() => setPassportItemId(item.id)}
                                  className="font-mono text-xs font-semibold text-blue-700 hover:underline tabular-nums"
                                >
                                  {item.asset_id}
                                </button>
                                <div className="mt-0.5 font-mono text-[11px] text-slate-400 tabular-nums">
                                  {item.date_received}
                                </div>
                              </td>
                              <td className="px-4 py-3">
                                <div className="font-medium text-slate-900">{item.equipment_name}</div>
                                <div className="text-xs text-slate-500">
                                  {item.manufacturer} · <span className="font-mono">{item.model}</span>
                                  {item.category ? ` · ${item.category.code}` : ''}
                                </div>
                              </td>
                              <td className="px-4 py-3 font-mono text-[11px] text-slate-700">
                                {item.tracking_mode === 'quantity' ? (
                                  <span className="inline-flex items-center gap-1 rounded border border-slate-200 bg-slate-50 px-2 py-0.5 font-sans text-[11px] text-slate-600">
                                    Quantity Stock
                                  </span>
                                ) : (
                                  <div className="space-y-0.5">
                                    {item.kit_serial_number && <div>KIT: {item.kit_serial_number}</div>}
                                    {item.ut_id && <div>UT: {item.ut_id}</div>}
                                    {item.router_serial_number && <div>RTR: {item.router_serial_number}</div>}
                                  </div>
                                )}
                              </td>
                              <td className="px-4 py-3 whitespace-nowrap">
                                <span
                                  className={`inline-flex items-center gap-1.5 rounded-md border px-2 py-0.5 text-xs font-medium ${statusMeta.classes}`}
                                >
                                  <StatusIcon className="h-3.5 w-3.5 shrink-0" />
                                  {item.status}
                                </span>
                              </td>
                              <td className="px-4 py-3 text-xs">
                                <div className="font-medium text-slate-800">{item.current_location}</div>
                                <div className="text-slate-500">Condition: {item.condition}</div>
                              </td>
                              <td className="px-4 py-3 text-right font-mono text-xs tabular-nums whitespace-nowrap">
                                {item.tracking_mode === 'quantity' ? (
                                  <div>
                                    <div className="font-semibold text-slate-900">
                                      {item.available_quantity ?? item.quantity} / {item.quantity}
                                    </div>
                                    <div className="text-[10px] text-slate-500">
                                      avail / total
                                      {(item.reserved_quantity ?? 0) > 0 ? ` · Res:${item.reserved_quantity}` : ''}
                                      {(item.faulty_quantity ?? 0) > 0 ? ` · Flt:${item.faulty_quantity}` : ''}
                                      {(item.under_maintenance_quantity ?? 0) > 0
                                        ? ` · Mnt:${item.under_maintenance_quantity}`
                                        : ''}
                                    </div>
                                  </div>
                                ) : (
                                  <span className="font-semibold text-slate-900">{item.quantity}</span>
                                )}
                              </td>
                              <td className="px-4 py-3 text-right whitespace-nowrap">
                                <div className="inline-flex items-center gap-1.5">
                                  <button
                                    type="button"
                                    onClick={() => setPassportItemId(item.id)}
                                    className="inline-flex items-center gap-1 rounded-md border border-slate-200 bg-white px-2.5 py-1.5 text-xs font-medium text-slate-700 hover:bg-slate-50"
                                  >
                                    Passport
                                    <ArrowUpRight className="h-3 w-3" />
                                  </button>
                                  {isStockController && item.tracking_mode === 'quantity' && (
                                    <>
                                      <button
                                        type="button"
                                        onClick={() => openIncreaseModal(item)}
                                        className="inline-flex items-center gap-1 rounded-md border border-emerald-200 bg-white px-2.5 py-1.5 text-xs font-medium text-emerald-700 hover:bg-emerald-50"
                                      >
                                        <TrendingUp className="h-3 w-3" />
                                        +Stock
                                      </button>
                                      <button
                                        type="button"
                                        onClick={() => openAdjustModal(item)}
                                        className="inline-flex items-center gap-1 rounded-md border border-blue-200 bg-white px-2.5 py-1.5 text-xs font-medium text-blue-700 hover:bg-blue-50"
                                      >
                                        Split Qty
                                      </button>
                                    </>
                                  )}
                                  {isStockController && (
                                    <button
                                      type="button"
                                      onClick={() => openEditItemModal(item)}
                                      className="inline-flex items-center gap-1 rounded-md border border-slate-200 bg-white px-2.5 py-1.5 text-xs font-medium text-slate-700 hover:bg-slate-50"
                                    >
                                      <Edit3 className="h-3 w-3" />
                                      Update
                                    </button>
                                  )}
                                </div>
                              </td>
                            </tr>
                          );
                        })
                      )}
                    </tbody>
                  </table>
                </div>
              </div>
            </div>
          )}

          {/* TAB 2: CATEGORIES & EQUIPMENT TYPES */}
          {activeTab === 'catalog' && (
            <div className="grid grid-cols-1 gap-6 lg:grid-cols-12">
              {/* Equipment Categories */}
              <div className="overflow-hidden rounded-xl border border-slate-200 bg-white lg:col-span-5">
                <div className="flex items-center justify-between border-b border-slate-200 px-5 py-3.5">
                  <div>
                    <h2 className="font-display text-sm font-semibold text-slate-900">
                      Equipment Categories
                    </h2>
                    <p className="text-xs text-slate-500">Top-level hardware taxonomy</p>
                  </div>
                  <Layers className="h-4 w-4 text-blue-700" />
                </div>
                <div className="divide-y divide-slate-100">
                  {categories.length === 0 ? (
                    <div className="px-5 py-8 text-center text-xs text-slate-500">
                      No equipment categories defined yet.
                    </div>
                  ) : (
                    categories.map((cat) => (
                      <div key={cat.id} className="flex items-start justify-between gap-3 px-5 py-3.5">
                        <div className="min-w-0">
                          <div className="flex flex-wrap items-center gap-2">
                            <span className="font-mono text-xs font-semibold text-blue-800">
                              {cat.code}
                            </span>
                            <span className="text-xs font-semibold text-slate-900">{cat.name}</span>
                            <span
                              className={`rounded border px-1.5 py-0.5 text-[10px] font-medium ${
                                cat.is_active
                                  ? 'border-emerald-200 bg-emerald-50 text-emerald-700'
                                  : 'border-slate-200 bg-slate-100 text-slate-600'
                              }`}
                            >
                              {cat.is_active ? 'Active' : 'Inactive'}
                            </span>
                          </div>
                          {cat.description && (
                            <p className="mt-1 text-xs text-slate-500">{cat.description}</p>
                          )}
                        </div>
                        {canManageConfig && (
                          <button
                            type="button"
                            onClick={() => openEditCategory(cat)}
                            className="rounded-md border border-slate-200 bg-white px-2.5 py-1 text-xs font-medium text-slate-700 hover:bg-slate-50 shrink-0"
                          >
                            Edit
                          </button>
                        )}
                      </div>
                    ))
                  )}
                </div>
              </div>

              {/* Equipment Types Catalog */}
              <div className="overflow-hidden rounded-xl border border-slate-200 bg-white lg:col-span-7">
                <div className="flex items-center justify-between border-b border-slate-200 px-5 py-3.5">
                  <div>
                    <h2 className="font-display text-sm font-semibold text-slate-900">
                      Registered Equipment Types
                    </h2>
                    <p className="text-xs text-slate-500">
                      Defines tracking mode (serialized vs. quantity accessory) and manufacturer/model specs
                    </p>
                  </div>
                  <Package className="h-4 w-4 text-blue-700" />
                </div>
                <div className="overflow-x-auto">
                  <table className="w-full text-left text-xs">
                    <thead>
                      <tr className="border-b border-slate-200 bg-slate-50/70 text-slate-500">
                        <th className="px-4 py-2.5 font-medium">SKU</th>
                        <th className="px-4 py-2.5 font-medium">Equipment Type</th>
                        <th className="px-4 py-2.5 font-medium">Mode</th>
                        <th className="px-4 py-2.5 font-medium">Status</th>
                        {canManageConfig && <th className="px-4 py-2.5 text-right font-medium">Edit</th>}
                      </tr>
                    </thead>
                    <tbody className="divide-y divide-slate-100">
                      {types.length === 0 ? (
                        <tr>
                          <td colSpan={canManageConfig ? 5 : 4} className="px-4 py-8 text-center text-slate-500">
                            No equipment types registered yet.
                          </td>
                        </tr>
                      ) : (
                        types.map((eqType) => (
                          <tr key={eqType.id} className="hover:bg-slate-50/75">
                            <td className="px-4 py-3 font-mono font-semibold text-slate-800 whitespace-nowrap">
                              {eqType.sku_code}
                            </td>
                            <td className="px-4 py-3">
                              <div className="font-medium text-slate-900">{eqType.name}</div>
                              <div className="text-slate-500">
                                {eqType.manufacturer} · {eqType.model}
                                {eqType.category ? ` · ${eqType.category.name}` : ''}
                              </div>
                            </td>
                            <td className="px-4 py-3 whitespace-nowrap">
                              <span
                                className={`rounded border px-2 py-0.5 text-[11px] font-medium ${
                                  eqType.tracking_mode === 'serialized'
                                    ? 'border-blue-200 bg-blue-50 text-blue-700'
                                    : 'border-slate-200 bg-slate-100 text-slate-700'
                                }`}
                              >
                                {eqType.tracking_mode === 'serialized' ? 'Serialized' : 'Quantity'}
                              </span>
                              {eqType.tracking_mode === 'serialized' && (
                                <div className="mt-1 font-mono text-[10px] text-slate-500">
                                  Req:{' '}
                                  {[
                                    eqType.requires_kit_serial ? 'Kit' : null,
                                    eqType.requires_ut_id ? 'UT' : null,
                                    eqType.requires_router_serial ? 'Router' : null,
                                  ]
                                    .filter(Boolean)
                                    .join('+') || 'Serial'}
                                </div>
                              )}
                            </td>
                            <td className="px-4 py-3 whitespace-nowrap">
                              <span
                                className={`rounded border px-2 py-0.5 text-[11px] font-medium ${
                                  eqType.is_active
                                    ? 'border-emerald-200 bg-emerald-50 text-emerald-700'
                                    : 'border-slate-200 bg-slate-100 text-slate-600'
                                }`}
                              >
                                {eqType.is_active ? 'Active' : 'Inactive'}
                              </span>
                            </td>
                            {canManageConfig && (
                              <td className="px-4 py-3 text-right whitespace-nowrap">
                                <button
                                  type="button"
                                  onClick={() => openEditType(eqType)}
                                  className="rounded-md border border-slate-200 bg-white px-2.5 py-1 text-xs font-medium text-slate-700 hover:bg-slate-50"
                                >
                                  Edit
                                </button>
                              </td>
                            )}
                          </tr>
                        ))
                      )}
                    </tbody>
                  </table>
                </div>
              </div>
            </div>
          )}

          {/* TAB 3: RECENT STOCK MOVEMENTS */}
          {activeTab === 'movements' && (
            <div className="overflow-hidden rounded-xl border border-slate-200 bg-white">
              <div className="border-b border-slate-200 px-5 py-3.5">
                <h2 className="font-display text-sm font-semibold text-slate-900">
                  Recent Stock Movements
                </h2>
                <p className="text-xs text-slate-500">
                  Real-time immutable ledger of receipts, quantity increases, and custody updates. Select any Asset ID to open its Digital Equipment Passport.
                </p>
              </div>
              <div className="overflow-x-auto">
                <table className="w-full text-left text-xs">
                  <thead>
                    <tr className="border-b border-slate-200 bg-slate-50/70 text-slate-500">
                      <th className="px-4 py-3 font-medium">Timestamp</th>
                      <th className="px-4 py-3 font-medium">Asset ID</th>
                      <th className="px-4 py-3 font-medium">Transaction</th>
                      <th className="px-4 py-3 font-medium">State & Location</th>
                      <th className="px-4 py-3 font-medium">Performed By</th>
                      <th className="px-4 py-3 text-right font-medium">Delta</th>
                    </tr>
                  </thead>
                  <tbody className="divide-y divide-slate-100">
                    {(overview?.recentMovements || []).length === 0 ? (
                      <tr>
                        <td colSpan={6} className="px-4 py-10 text-center text-slate-500">
                          No stock movements recorded yet.
                        </td>
                      </tr>
                    ) : (
                      overview?.recentMovements.map((mv) => (
                        <tr key={mv.id} className="hover:bg-slate-50/75">
                          <td className="px-4 py-3 font-mono text-slate-500 tabular-nums whitespace-nowrap">
                            {formatDateTime(mv.created_at)}
                          </td>
                          <td className="px-4 py-3 whitespace-nowrap">
                            <button
                              type="button"
                              onClick={() => setPassportItemId(mv.equipment_item_id)}
                              className="font-mono font-semibold text-blue-700 hover:underline tabular-nums"
                            >
                              {mv.asset_id}
                            </button>
                          </td>
                          <td className="px-4 py-3">
                            <div className="font-mono font-medium text-slate-800">{mv.movement_type}</div>
                            <div className="text-slate-500">{mv.reason}</div>
                          </td>
                          <td className="px-4 py-3 text-slate-700">
                            <div>
                              {mv.previous_status && mv.previous_status !== mv.new_status
                                ? `${mv.previous_status} -> ${mv.new_status}`
                                : mv.new_status}
                            </div>
                            <div className="text-slate-500">{mv.new_location}</div>
                          </td>
                          <td className="px-4 py-3 text-slate-700">
                            <div>{mv.performed_by_email}</div>
                            <div className="text-slate-500">{mv.performed_by_role}</div>
                          </td>
                          <td className="px-4 py-3 text-right font-mono font-semibold tabular-nums whitespace-nowrap">
                            {mv.quantity_delta > 0 ? (
                              <span className="text-emerald-700">
                                +{mv.quantity_delta} ({mv.quantity_after})
                              </span>
                            ) : (
                              <span className="text-slate-500">{mv.quantity_after}</span>
                            )}
                          </td>
                        </tr>
                      ))
                    )}
                  </tbody>
                </table>
              </div>
            </div>
          )}
        </>
      ) : (
        /* REQUESTABLE AVAILABILITY VIEW (Requester, Technician, Security Officer) */
        <div className="space-y-6">
          <section className="grid grid-cols-1 gap-4 sm:grid-cols-2">
            <div className="rounded-xl border border-slate-200 bg-white p-5">
              <p className="text-xs font-medium text-slate-500">Available Requestable Units</p>
              <p className="font-display mt-2 text-2xl font-semibold text-emerald-700 tabular-nums">
                {loading ? '—' : overview?.availableEquipment ?? 0}
              </p>
              <p className="mt-1 text-xs text-slate-500">
                Verified stock currently available for departmental requisitioning
              </p>
            </div>
            <div className="rounded-xl border border-slate-200 bg-white p-5">
              <p className="text-xs font-medium text-slate-500">Active Catalog Equipment Types</p>
              <p className="font-display mt-2 text-2xl font-semibold text-slate-900 tabular-nums">
                {loading ? '—' : overview?.totalEquipmentTypes ?? 0}
              </p>
              <p className="mt-1 text-xs text-slate-500">
                Approved hardware & accessory models across {overview?.totalCategories ?? 0} categories
              </p>
            </div>
          </section>

          <div className="flex flex-col gap-3 rounded-xl border border-slate-200 bg-white p-4 lg:flex-row lg:items-center lg:justify-between">
            <div className="relative flex-1 max-w-md">
              <Search className="pointer-events-none absolute top-1/2 left-3 h-4 w-4 -translate-y-1/2 text-slate-400" />
              <input
                type="search"
                value={search}
                onChange={(e) => setSearch(e.target.value)}
                placeholder="Search equipment name, SKU, manufacturer, or model..."
                className="h-10 w-full rounded-lg border border-slate-200 bg-slate-50 pr-3 pl-9 text-sm text-slate-900 placeholder:text-slate-400 focus:border-blue-600 focus:bg-white focus:outline-none"
              />
            </div>
            <select
              aria-label="Filter catalog by category"
              value={categoryFilter}
              onChange={(e) => setCategoryFilter(e.target.value)}
              className="h-10 rounded-lg border border-slate-200 bg-white px-3 text-xs font-medium text-slate-700 focus:border-blue-600 focus:outline-none"
            >
              <option value="ALL">All Categories</option>
              {categories.map((cat) => (
                <option key={cat.id} value={cat.id}>
                  {cat.name}
                </option>
              ))}
            </select>
          </div>

          <div className="overflow-hidden rounded-xl border border-slate-200 bg-white">
            <div className="overflow-x-auto">
              <table className="w-full text-left text-sm">
                <thead>
                  <tr className="border-b border-slate-200 bg-slate-50/70 text-xs text-slate-500">
                    <th className="px-4 py-3 font-medium">SKU</th>
                    <th className="px-4 py-3 font-medium">Equipment & Model</th>
                    <th className="px-4 py-3 font-medium">Category</th>
                    <th className="px-4 py-3 font-medium">Tracking</th>
                    <th className="px-4 py-3 font-medium">Stock Locations</th>
                    <th className="px-4 py-3 text-right font-medium">Available Units</th>
                  </tr>
                </thead>
                <tbody className="divide-y divide-slate-100">
                  {loading ? (
                    Array.from({ length: 4 }).map((_, idx) => (
                      <tr key={idx}>
                        <td className="px-4 py-3.5"><div className="h-4 w-20 animate-pulse rounded bg-slate-100" /></td>
                        <td className="px-4 py-3.5"><div className="h-4 w-44 animate-pulse rounded bg-slate-100" /></td>
                        <td className="px-4 py-3.5"><div className="h-4 w-28 animate-pulse rounded bg-slate-100" /></td>
                        <td className="px-4 py-3.5"><div className="h-4 w-20 animate-pulse rounded bg-slate-100" /></td>
                        <td className="px-4 py-3.5"><div className="h-4 w-36 animate-pulse rounded bg-slate-100" /></td>
                        <td className="px-4 py-3.5"><div className="ml-auto h-4 w-10 animate-pulse rounded bg-slate-100" /></td>
                      </tr>
                    ))
                  ) : availability.length === 0 ? (
                    <tr>
                      <td colSpan={6} className="px-4 py-10 text-center text-xs text-slate-500">
                        No requestable equipment types match your filter.
                      </td>
                    </tr>
                  ) : (
                    availability.map((row) => (
                      <tr key={row.equipment_type_id} className="hover:bg-slate-50/75">
                        <td className="px-4 py-3 font-mono text-xs font-semibold text-slate-800 whitespace-nowrap">
                          {row.sku_code}
                        </td>
                        <td className="px-4 py-3">
                          <div className="font-medium text-slate-900">{row.equipment_name}</div>
                          <div className="text-xs text-slate-500">
                            {row.manufacturer} · <span className="font-mono">{row.model}</span>
                          </div>
                        </td>
                        <td className="px-4 py-3 text-xs text-slate-700 whitespace-nowrap">
                          {row.category_name}
                        </td>
                        <td className="px-4 py-3 text-xs whitespace-nowrap">
                          <span className="rounded border border-slate-200 bg-slate-50 px-2 py-0.5 text-[11px] text-slate-700">
                            {row.tracking_mode === 'serialized' ? 'Serialized' : 'Quantity'}
                          </span>
                        </td>
                        <td className="px-4 py-3 text-xs text-slate-600">
                          {row.available_locations.length > 0 ? (
                            <span className="inline-flex items-center gap-1">
                              <MapPin className="h-3.5 w-3.5 text-slate-400 shrink-0" />
                              {row.available_locations.join(', ')}
                            </span>
                          ) : (
                            <span className="text-slate-400">Currently out of stock</span>
                          )}
                        </td>
                        <td className="px-4 py-3 text-right font-mono text-xs font-semibold tabular-nums whitespace-nowrap">
                          <span className={row.available_quantity > 0 ? 'text-emerald-700' : 'text-slate-400'}>
                            {row.available_quantity}
                          </span>
                        </td>
                      </tr>
                    ))
                  )}
                </tbody>
              </table>
            </div>
          </div>
        </div>
      )}

      {/* DIGITAL EQUIPMENT PASSPORT MODAL */}
      {passportItemId && (
        <EquipmentPassportModal
          token={token}
          itemId={passportItemId}
          onClose={() => setPassportItemId(null)}
        />
      )}

      {/* BULK IMPORT MODAL */}
      {importOpen && (
        <InventoryImportModal
          token={token}
          onClose={() => setImportOpen(false)}
          onImported={async (msg) => {
            setSuccessMsg(msg);
            await loadInventoryData();
          }}
        />
      )}

      {/* RECEIVE NEW STOCK MODAL */}
      {receiveOpen && (
        <div className="fixed inset-0 z-50 flex items-center justify-center bg-[#060B18]/75 p-4 backdrop-blur-xs" role="dialog" aria-modal="true">
          <div className="max-h-[92vh] w-full max-w-lg overflow-y-auto rounded-xl border border-slate-200 bg-white shadow-2xl">
            <div className="flex items-center justify-between border-b border-slate-200 bg-[#080E1F] px-6 py-4 text-white">
              <div>
                <h2 className="font-display text-base font-semibold">Receive New Stock</h2>
                <p className="text-xs text-slate-300">
                  Assigns a unique Asset ID (TC-AST-XXXXXX) and records receipt movement atomically
                </p>
              </div>
              <button type="button" onClick={() => setReceiveOpen(false)} className="rounded p-1 text-slate-300 hover:bg-white/10 hover:text-white">
                <X className="h-5 w-5" />
              </button>
            </div>

            <form onSubmit={handleReceiveSubmit} className="space-y-4 p-6 text-sm">
              <div>
                <label className="mb-1 block text-xs font-medium text-slate-700">Equipment Type</label>
                <select
                  required
                  value={receiveForm.equipment_type_id}
                  onChange={(e) => {
                    const nextType = types.find((t) => t.id === e.target.value);
                    setReceiveForm({
                      ...receiveForm,
                      equipment_type_id: e.target.value,
                      quantity: nextType?.tracking_mode === 'serialized' ? 1 : receiveForm.quantity,
                    });
                  }}
                  className="h-10 w-full rounded-lg border border-slate-200 bg-white px-3 text-sm focus:border-blue-600 focus:outline-none"
                >
                  {activeTypes.map((eqType) => (
                    <option key={eqType.id} value={eqType.id}>
                      [{eqType.sku_code}] {eqType.name} — {eqType.manufacturer} {eqType.model} ({eqType.tracking_mode})
                    </option>
                  ))}
                </select>
              </div>

              {selectedReceiveType?.tracking_mode === 'serialized' ? (
                <div className="space-y-3 rounded-lg border border-blue-100 bg-blue-50/50 p-3.5">
                  <p className="text-[11px] font-medium text-blue-900">
                    Serialized Asset Identifiers — fields marked * are required for {selectedReceiveType.sku_code}
                  </p>
                  <div className="grid grid-cols-1 gap-3 sm:grid-cols-3">
                    <div>
                      <label className="mb-1 block text-[11px] font-medium text-slate-700">
                        Kit Serial #{selectedReceiveType.requires_kit_serial ? ' *' : ''}
                      </label>
                      <input
                        type="text"
                        required={Boolean(selectedReceiveType.requires_kit_serial)}
                        value={receiveForm.kit_serial_number}
                        onChange={(e) => setReceiveForm({ ...receiveForm, kit_serial_number: e.target.value })}
                        placeholder="KIT-..."
                        className="h-9 w-full rounded-lg border border-slate-200 bg-white px-2.5 font-mono text-xs focus:border-blue-600 focus:outline-none"
                      />
                    </div>
                    <div>
                      <label className="mb-1 block text-[11px] font-medium text-slate-700">
                        UT ID{selectedReceiveType.requires_ut_id ? ' *' : ''}
                      </label>
                      <input
                        type="text"
                        required={Boolean(selectedReceiveType.requires_ut_id)}
                        value={receiveForm.ut_id}
                        onChange={(e) => setReceiveForm({ ...receiveForm, ut_id: e.target.value })}
                        placeholder="UT-..."
                        className="h-9 w-full rounded-lg border border-slate-200 bg-white px-2.5 font-mono text-xs focus:border-blue-600 focus:outline-none"
                      />
                    </div>
                    <div>
                      <label className="mb-1 block text-[11px] font-medium text-slate-700">
                        Router Serial #{selectedReceiveType.requires_router_serial ? ' *' : ''}
                      </label>
                      <input
                        type="text"
                        required={Boolean(selectedReceiveType.requires_router_serial)}
                        value={receiveForm.router_serial_number}
                        onChange={(e) => setReceiveForm({ ...receiveForm, router_serial_number: e.target.value })}
                        placeholder="RTR-..."
                        className="h-9 w-full rounded-lg border border-slate-200 bg-white px-2.5 font-mono text-xs focus:border-blue-600 focus:outline-none"
                      />
                    </div>
                  </div>
                </div>
              ) : (
                <div>
                  <label className="mb-1 block text-xs font-medium text-slate-700">Quantity Received</label>
                  <input
                    type="number"
                    min={1}
                    required
                    value={receiveForm.quantity}
                    onChange={(e) => setReceiveForm({ ...receiveForm, quantity: Math.max(1, Number(e.target.value) || 1) })}
                    className="h-10 w-full rounded-lg border border-slate-200 px-3 font-mono text-sm focus:border-blue-600 focus:outline-none"
                  />
                </div>
              )}

              <div className="grid grid-cols-2 gap-4">
                <div>
                  <label className="mb-1 block text-xs font-medium text-slate-700">Condition</label>
                  <select
                    value={receiveForm.condition}
                    onChange={(e) => setReceiveForm({ ...receiveForm, condition: e.target.value as EquipmentCondition })}
                    className="h-10 w-full rounded-lg border border-slate-200 bg-white px-3 text-sm focus:border-blue-600 focus:outline-none"
                  >
                    {EQUIPMENT_CONDITIONS.map((cond) => (
                      <option key={cond} value={cond}>
                        {cond}
                      </option>
                    ))}
                  </select>
                </div>
                <div>
                  <label className="mb-1 block text-xs font-medium text-slate-700">Initial Status</label>
                  <select
                    value={receiveForm.status}
                    onChange={(e) => setReceiveForm({ ...receiveForm, status: e.target.value as EquipmentStatus })}
                    className="h-10 w-full rounded-lg border border-slate-200 bg-white px-3 text-sm focus:border-blue-600 focus:outline-none"
                  >
                    {MANUAL_OPERATIONAL_STATUSES.map((st) => (
                      <option key={st} value={st}>
                        {st}
                      </option>
                    ))}
                  </select>
                </div>
              </div>

              <div className="grid grid-cols-2 gap-4">
                <div>
                  <label className="mb-1 block text-xs font-medium text-slate-700">Current Location</label>
                  <input
                    type="text"
                    required
                    value={receiveForm.current_location}
                    onChange={(e) => setReceiveForm({ ...receiveForm, current_location: e.target.value })}
                    className="h-10 w-full rounded-lg border border-slate-200 px-3 text-sm focus:border-blue-600 focus:outline-none"
                  />
                </div>
                <div>
                  <label className="mb-1 block text-xs font-medium text-slate-700">Date Received</label>
                  <input
                    type="date"
                    required
                    value={receiveForm.date_received}
                    onChange={(e) => setReceiveForm({ ...receiveForm, date_received: e.target.value })}
                    className="h-10 w-full rounded-lg border border-slate-200 px-3 font-mono text-sm focus:border-blue-600 focus:outline-none"
                  />
                </div>
              </div>

              <div>
                <label className="mb-1 block text-xs font-medium text-slate-700">Additional Notes</label>
                <textarea
                  rows={2}
                  value={receiveForm.notes}
                  onChange={(e) => setReceiveForm({ ...receiveForm, notes: e.target.value })}
                  placeholder="Optional delivery note, PO reference, or inspection observation..."
                  className="w-full rounded-lg border border-slate-200 p-3 text-sm focus:border-blue-600 focus:outline-none"
                />
              </div>

              <div className="flex items-center justify-end gap-3 border-t border-slate-100 pt-4">
                <button
                  type="button"
                  onClick={() => setReceiveOpen(false)}
                  className="rounded-lg border border-slate-200 px-4 py-2 text-xs font-medium text-slate-700 hover:bg-slate-50"
                >
                  Cancel
                </button>
                <button
                  type="submit"
                  disabled={submittingReceive}
                  className="rounded-lg bg-[#2563EB] px-4 py-2 text-xs font-medium text-white hover:bg-[#1D4ED8] disabled:opacity-60"
                >
                  {submittingReceive ? 'Receiving Stock...' : 'Confirm Stock Receipt'}
                </button>
              </div>
            </form>
          </div>
        </div>
      )}

      {/* INCREASE QUANTITY STOCK MODAL */}
      {increaseTarget && (
        <div className="fixed inset-0 z-50 flex items-center justify-center bg-[#060B18]/75 p-4 backdrop-blur-xs" role="dialog" aria-modal="true">
          <div className="w-full max-w-md overflow-hidden rounded-xl border border-slate-200 bg-white shadow-2xl">
            <div className="flex items-center justify-between border-b border-slate-200 bg-[#080E1F] px-6 py-4 text-white">
              <div>
                <h2 className="font-display text-base font-semibold">Increase Stock Quantity</h2>
                <p className="font-mono text-xs text-slate-300">
                  {increaseTarget.asset_id} · Current Qty: {increaseTarget.quantity}
                </p>
              </div>
              <button type="button" onClick={() => setIncreaseTarget(null)} className="rounded p-1 text-slate-300 hover:bg-white/10 hover:text-white">
                <X className="h-5 w-5" />
              </button>
            </div>
            <form onSubmit={handleIncreaseSubmit} className="space-y-4 p-6 text-sm">
              <div>
                <label className="mb-1 block text-xs font-medium text-slate-700">Units to Add</label>
                <input
                  type="number"
                  min={1}
                  required
                  value={increaseForm.added_quantity}
                  onChange={(e) => setIncreaseForm({ ...increaseForm, added_quantity: Math.max(1, Number(e.target.value) || 1) })}
                  className="h-10 w-full rounded-lg border border-slate-200 px-3 font-mono text-sm focus:border-blue-600 focus:outline-none"
                />
              </div>
              <div>
                <label className="mb-1 block text-xs font-medium text-slate-700">Warehouse Location</label>
                <input
                  type="text"
                  required
                  value={increaseForm.current_location}
                  onChange={(e) => setIncreaseForm({ ...increaseForm, current_location: e.target.value })}
                  className="h-10 w-full rounded-lg border border-slate-200 px-3 text-sm focus:border-blue-600 focus:outline-none"
                />
              </div>
              <div>
                <label className="mb-1 block text-xs font-medium text-slate-700">Movement Reason</label>
                <input
                  type="text"
                  required
                  value={increaseForm.reason}
                  onChange={(e) => setIncreaseForm({ ...increaseForm, reason: e.target.value })}
                  className="h-10 w-full rounded-lg border border-slate-200 px-3 text-sm focus:border-blue-600 focus:outline-none"
                />
              </div>
              <div className="flex items-center justify-end gap-3 border-t border-slate-100 pt-4">
                <button
                  type="button"
                  onClick={() => setIncreaseTarget(null)}
                  className="rounded-lg border border-slate-200 px-4 py-2 text-xs font-medium text-slate-700 hover:bg-slate-50"
                >
                  Cancel
                </button>
                <button
                  type="submit"
                  disabled={submittingIncrease}
                  className="rounded-lg bg-emerald-600 px-4 py-2 text-xs font-medium text-white hover:bg-emerald-700 disabled:opacity-60"
                >
                  {submittingIncrease ? 'Adding...' : 'Add Stock Atomically'}
                </button>
              </div>
            </form>
          </div>
        </div>
      )}

      {/* PARTIAL QUANTITY BREAKDOWN ADJUSTMENT MODAL */}
      {adjustTarget && (
        <div className="fixed inset-0 z-50 flex items-center justify-center bg-[#060B18]/75 p-4 backdrop-blur-xs" role="dialog" aria-modal="true">
          <div className="w-full max-w-md overflow-hidden rounded-xl border border-slate-200 bg-white shadow-2xl">
            <div className="flex items-center justify-between border-b border-slate-200 bg-[#080E1F] px-6 py-4 text-white">
              <div>
                <h2 className="font-display text-base font-semibold">Adjust Partial Batch Quantities</h2>
                <p className="font-mono text-xs text-slate-300">
                  {adjustTarget.asset_id} · Avail:{adjustTarget.available_quantity} · Maint:{adjustTarget.under_maintenance_quantity} · Faulty:{adjustTarget.faulty_quantity}
                </p>
              </div>
              <button type="button" onClick={() => setAdjustTarget(null)} className="rounded p-1 text-slate-300 hover:bg-white/10 hover:text-white">
                <X className="h-5 w-5" />
              </button>
            </div>
            <form onSubmit={handleAdjustSubmit} className="space-y-4 p-6 text-sm">
              <p className="rounded-lg border border-blue-100 bg-blue-50/70 px-3 py-2 text-xs text-blue-900">
                Moves selected units between operational states without altering the status of remaining available or allocated stock in this batch.
              </p>
              <div className="grid grid-cols-2 gap-4">
                <div>
                  <label className="mb-1 block text-xs font-medium text-slate-700">From State</label>
                  <select
                    value={adjustForm.from_status}
                    onChange={(e) => setAdjustForm({ ...adjustForm, from_status: e.target.value as EquipmentStatus })}
                    className="h-10 w-full rounded-lg border border-slate-200 bg-white px-3 text-sm focus:border-blue-600 focus:outline-none"
                  >
                    {MANUAL_OPERATIONAL_STATUSES.map((st) => (
                      <option key={st} value={st}>
                        {st}
                      </option>
                    ))}
                  </select>
                </div>
                <div>
                  <label className="mb-1 block text-xs font-medium text-slate-700">To State</label>
                  <select
                    value={adjustForm.to_status}
                    onChange={(e) => setAdjustForm({ ...adjustForm, to_status: e.target.value as EquipmentStatus })}
                    className="h-10 w-full rounded-lg border border-slate-200 bg-white px-3 text-sm focus:border-blue-600 focus:outline-none"
                  >
                    {MANUAL_OPERATIONAL_STATUSES.map((st) => (
                      <option key={st} value={st}>
                        {st}
                      </option>
                    ))}
                  </select>
                </div>
              </div>
              <div className="grid grid-cols-2 gap-4">
                <div>
                  <label className="mb-1 block text-xs font-medium text-slate-700">Units to Move</label>
                  <input
                    type="number"
                    min={1}
                    max={Math.max(1, adjustTarget.quantity)}
                    required
                    value={adjustForm.quantity}
                    onChange={(e) => setAdjustForm({ ...adjustForm, quantity: Math.max(1, Number(e.target.value) || 1) })}
                    className="h-10 w-full rounded-lg border border-slate-200 px-3 font-mono text-sm focus:border-blue-600 focus:outline-none"
                  />
                </div>
                <div>
                  <label className="mb-1 block text-xs font-medium text-slate-700">Location</label>
                  <input
                    type="text"
                    required
                    value={adjustForm.current_location}
                    onChange={(e) => setAdjustForm({ ...adjustForm, current_location: e.target.value })}
                    className="h-10 w-full rounded-lg border border-slate-200 px-3 text-sm focus:border-blue-600 focus:outline-none"
                  />
                </div>
              </div>
              <div>
                <label className="mb-1 block text-xs font-medium text-slate-700">Reason</label>
                <input
                  type="text"
                  required
                  value={adjustForm.reason}
                  onChange={(e) => setAdjustForm({ ...adjustForm, reason: e.target.value })}
                  className="h-10 w-full rounded-lg border border-slate-200 px-3 text-sm focus:border-blue-600 focus:outline-none"
                />
              </div>
              <div className="flex items-center justify-end gap-3 border-t border-slate-100 pt-4">
                <button
                  type="button"
                  onClick={() => setAdjustTarget(null)}
                  className="rounded-lg border border-slate-200 px-4 py-2 text-xs font-medium text-slate-700 hover:bg-slate-50"
                >
                  Cancel
                </button>
                <button
                  type="submit"
                  disabled={submittingAdjust}
                  className="rounded-lg bg-[#2563EB] px-4 py-2 text-xs font-medium text-white hover:bg-[#1D4ED8] disabled:opacity-60"
                >
                  {submittingAdjust ? 'Adjusting...' : 'Confirm Partial Adjustment'}
                </button>
              </div>
            </form>
          </div>
        </div>
      )}

      {/* UPDATE EQUIPMENT STATE MODAL */}
      {editItemTarget && (() => {
        const isWorkflowLocked = (WORKFLOW_LOCKED_STATUSES as readonly string[]).includes(editItemTarget.status);
        const hasAllocatedBatchUnits =
          editItemTarget.tracking_mode === 'quantity' &&
          (editItemTarget.reserved_quantity ?? 0) +
            (editItemTarget.released_quantity ?? 0) +
            (editItemTarget.installed_quantity ?? 0) +
            (editItemTarget.pending_return_quantity ?? 0) >
            0;
        const statusLocked = isWorkflowLocked || hasAllocatedBatchUnits;
        return (
          <div className="fixed inset-0 z-50 flex items-center justify-center bg-[#060B18]/75 p-4 backdrop-blur-xs" role="dialog" aria-modal="true">
            <div className="w-full max-w-md overflow-hidden rounded-xl border border-slate-200 bg-white shadow-2xl">
              <div className="flex items-center justify-between border-b border-slate-200 bg-[#080E1F] px-6 py-4 text-white">
                <div>
                  <h2 className="font-display text-base font-semibold">Update Equipment State</h2>
                  <p className="font-mono text-xs text-slate-300">{editItemTarget.asset_id}</p>
                </div>
                <button type="button" onClick={() => setEditItemTarget(null)} className="rounded p-1 text-slate-300 hover:bg-white/10 hover:text-white">
                  <X className="h-5 w-5" />
                </button>
              </div>
              <form onSubmit={handleEditItemSubmit} className="space-y-4 p-6 text-sm">
                <div className="grid grid-cols-2 gap-4">
                  <div>
                    <label className="mb-1 block text-xs font-medium text-slate-700">Operational Status</label>
                    <select
                      disabled={statusLocked}
                      value={editItemForm.status}
                      onChange={(e) => setEditItemForm({ ...editItemForm, status: e.target.value as EquipmentStatus })}
                      className="h-10 w-full rounded-lg border border-slate-200 bg-white px-3 text-sm disabled:bg-slate-50 disabled:text-slate-500 focus:border-blue-600 focus:outline-none"
                    >
                      {isWorkflowLocked ? (
                        <option value={editItemTarget.status}>{editItemTarget.status}</option>
                      ) : (
                        MANUAL_OPERATIONAL_STATUSES.map((st) => (
                          <option key={st} value={st}>
                            {st}
                          </option>
                        ))
                      )}
                    </select>
                  </div>
                  <div>
                    <label className="mb-1 block text-xs font-medium text-slate-700">Condition</label>
                    <select
                      value={editItemForm.condition}
                      onChange={(e) => setEditItemForm({ ...editItemForm, condition: e.target.value as EquipmentCondition })}
                      className="h-10 w-full rounded-lg border border-slate-200 bg-white px-3 text-sm focus:border-blue-600 focus:outline-none"
                    >
                      {EQUIPMENT_CONDITIONS.map((cond) => (
                        <option key={cond} value={cond}>
                          {cond}
                        </option>
                      ))}
                    </select>
                  </div>
                </div>
                <p className="text-[11px] text-slate-500">
                  {statusLocked
                    ? isWorkflowLocked
                      ? `Status "${editItemTarget.status}" is managed by authorized request/return workflows.`
                      : 'This quantity batch has active allocations; use "Split Qty" to move available units between Available, Under Maintenance, and Faulty.'
                    : 'Manual changes allow Available, Under Maintenance, or Faulty. Reserved, Released, Installed, and Pending Return require authorized workflows.'}
                </p>
                <div>
                  <label className="mb-1 block text-xs font-medium text-slate-700">Current Location</label>
                  <input
                    type="text"
                    required
                    value={editItemForm.current_location}
                    onChange={(e) => setEditItemForm({ ...editItemForm, current_location: e.target.value })}
                    className="h-10 w-full rounded-lg border border-slate-200 px-3 text-sm focus:border-blue-600 focus:outline-none"
                  />
                </div>
                <div>
                  <label className="mb-1 block text-xs font-medium text-slate-700">Notes</label>
                  <textarea
                    rows={2}
                    value={editItemForm.notes}
                    onChange={(e) => setEditItemForm({ ...editItemForm, notes: e.target.value })}
                    className="w-full rounded-lg border border-slate-200 p-3 text-sm focus:border-blue-600 focus:outline-none"
                  />
                </div>
                <div>
                  <label className="mb-1 block text-xs font-medium text-slate-700">Movement Reason</label>
                  <input
                    type="text"
                    required
                    value={editItemForm.reason}
                    onChange={(e) => setEditItemForm({ ...editItemForm, reason: e.target.value })}
                    className="h-10 w-full rounded-lg border border-slate-200 px-3 text-sm focus:border-blue-600 focus:outline-none"
                  />
                </div>
                <div className="flex items-center justify-end gap-3 border-t border-slate-100 pt-4">
                  <button
                    type="button"
                    onClick={() => setEditItemTarget(null)}
                    className="rounded-lg border border-slate-200 px-4 py-2 text-xs font-medium text-slate-700 hover:bg-slate-50"
                  >
                    Cancel
                  </button>
                  <button
                    type="submit"
                    disabled={submittingEditItem}
                    className="rounded-lg bg-[#0F172A] px-4 py-2 text-xs font-medium text-white hover:bg-[#1E293B] disabled:opacity-60"
                  >
                    {submittingEditItem ? 'Updating...' : 'Save State Update'}
                  </button>
                </div>
              </form>
            </div>
          </div>
        );
      })()}

      {/* CATEGORY MODAL */}
      {categoryModalMode && (
        <div className="fixed inset-0 z-50 flex items-center justify-center bg-[#060B18]/75 p-4 backdrop-blur-xs" role="dialog" aria-modal="true">
          <div className="w-full max-w-md overflow-hidden rounded-xl border border-slate-200 bg-white shadow-2xl">
            <div className="flex items-center justify-between border-b border-slate-200 bg-[#080E1F] px-6 py-4 text-white">
              <h2 className="font-display text-base font-semibold">
                {categoryModalMode === 'create' ? 'Create Equipment Category' : 'Edit Equipment Category'}
              </h2>
              <button type="button" onClick={() => setCategoryModalMode(null)} className="rounded p-1 text-slate-300 hover:bg-white/10 hover:text-white">
                <X className="h-5 w-5" />
              </button>
            </div>
            <form onSubmit={handleCategorySubmit} className="space-y-4 p-6 text-sm">
              <div className="grid grid-cols-2 gap-4">
                <div>
                  <label className="mb-1 block text-xs font-medium text-slate-700">Category Code</label>
                  <input
                    type="text"
                    required
                    value={categoryForm.code}
                    onChange={(e) => setCategoryForm({ ...categoryForm, code: e.target.value.toUpperCase() })}
                    placeholder="SAT-KIT"
                    className="h-10 w-full rounded-lg border border-slate-200 px-3 font-mono text-sm focus:border-blue-600 focus:outline-none"
                  />
                </div>
                {categoryModalMode === 'edit' && (
                  <div className="flex items-end pb-2">
                    <label className="inline-flex items-center gap-2 text-xs font-medium text-slate-700">
                      <input
                        type="checkbox"
                        checked={categoryForm.is_active}
                        onChange={(e) => setCategoryForm({ ...categoryForm, is_active: e.target.checked })}
                        className="h-4 w-4 rounded border-slate-300 text-blue-600"
                      />
                      Active Category
                    </label>
                  </div>
                )}
              </div>
              <div>
                <label className="mb-1 block text-xs font-medium text-slate-700">Category Name</label>
                <input
                  type="text"
                  required
                  value={categoryForm.name}
                  onChange={(e) => setCategoryForm({ ...categoryForm, name: e.target.value })}
                  placeholder="Satellite Terminals"
                  className="h-10 w-full rounded-lg border border-slate-200 px-3 text-sm focus:border-blue-600 focus:outline-none"
                />
              </div>
              <div>
                <label className="mb-1 block text-xs font-medium text-slate-700">Description</label>
                <textarea
                  rows={2}
                  value={categoryForm.description}
                  onChange={(e) => setCategoryForm({ ...categoryForm, description: e.target.value })}
                  className="w-full rounded-lg border border-slate-200 p-3 text-sm focus:border-blue-600 focus:outline-none"
                />
              </div>
              <div className="flex items-center justify-end gap-3 border-t border-slate-100 pt-4">
                <button
                  type="button"
                  onClick={() => setCategoryModalMode(null)}
                  className="rounded-lg border border-slate-200 px-4 py-2 text-xs font-medium text-slate-700 hover:bg-slate-50"
                >
                  Cancel
                </button>
                <button
                  type="submit"
                  disabled={submittingCategory}
                  className="rounded-lg bg-[#2563EB] px-4 py-2 text-xs font-medium text-white hover:bg-[#1D4ED8] disabled:opacity-60"
                >
                  {submittingCategory ? 'Saving...' : 'Save Category'}
                </button>
              </div>
            </form>
          </div>
        </div>
      )}

      {/* EQUIPMENT TYPE MODAL */}
      {typeModalMode && (
        <div className="fixed inset-0 z-50 flex items-center justify-center bg-[#060B18]/75 p-4 backdrop-blur-xs" role="dialog" aria-modal="true">
          <div className="w-full max-w-lg overflow-hidden rounded-xl border border-slate-200 bg-white shadow-2xl">
            <div className="flex items-center justify-between border-b border-slate-200 bg-[#080E1F] px-6 py-4 text-white">
              <h2 className="font-display text-base font-semibold">
                {typeModalMode === 'create' ? 'Register Equipment Type' : 'Edit Equipment Type'}
              </h2>
              <button type="button" onClick={() => setTypeModalMode(null)} className="rounded p-1 text-slate-300 hover:bg-white/10 hover:text-white">
                <X className="h-5 w-5" />
              </button>
            </div>
            <form onSubmit={handleTypeSubmit} className="space-y-4 p-6 text-sm">
              <div className="grid grid-cols-2 gap-4">
                <div>
                  <label className="mb-1 block text-xs font-medium text-slate-700">Category</label>
                  <select
                    required
                    value={typeForm.category_id}
                    onChange={(e) => setTypeForm({ ...typeForm, category_id: e.target.value })}
                    className="h-10 w-full rounded-lg border border-slate-200 bg-white px-3 text-sm focus:border-blue-600 focus:outline-none"
                  >
                    {categories.map((cat) => (
                      <option key={cat.id} value={cat.id}>
                        {cat.name} ({cat.code})
                      </option>
                    ))}
                  </select>
                </div>
                <div>
                  <label className="mb-1 block text-xs font-medium text-slate-700">SKU Code</label>
                  <input
                    type="text"
                    required
                    disabled={typeModalMode === 'edit'}
                    value={typeForm.sku_code}
                    onChange={(e) => setTypeForm({ ...typeForm, sku_code: e.target.value.toUpperCase() })}
                    placeholder="TC-SKU-UT01"
                    className="h-10 w-full rounded-lg border border-slate-200 px-3 font-mono text-sm disabled:bg-slate-50 disabled:text-slate-500 focus:border-blue-600 focus:outline-none"
                  />
                </div>
              </div>

              <div>
                <label className="mb-1 block text-xs font-medium text-slate-700">Equipment Name</label>
                <input
                  type="text"
                  required
                  value={typeForm.name}
                  onChange={(e) => setTypeForm({ ...typeForm, name: e.target.value })}
                  placeholder="Enterprise Satellite Terminal Kit"
                  className="h-10 w-full rounded-lg border border-slate-200 px-3 text-sm focus:border-blue-600 focus:outline-none"
                />
              </div>

              <div className="grid grid-cols-2 gap-4">
                <div>
                  <label className="mb-1 block text-xs font-medium text-slate-700">Manufacturer</label>
                  <input
                    type="text"
                    required
                    value={typeForm.manufacturer}
                    onChange={(e) => setTypeForm({ ...typeForm, manufacturer: e.target.value })}
                    placeholder="Starlink / Cisco"
                    className="h-10 w-full rounded-lg border border-slate-200 px-3 text-sm focus:border-blue-600 focus:outline-none"
                  />
                </div>
                <div>
                  <label className="mb-1 block text-xs font-medium text-slate-700">Model</label>
                  <input
                    type="text"
                    required
                    value={typeForm.model}
                    onChange={(e) => setTypeForm({ ...typeForm, model: e.target.value })}
                    placeholder="UT-V4-ENT"
                    className="h-10 w-full rounded-lg border border-slate-200 px-3 font-mono text-sm focus:border-blue-600 focus:outline-none"
                  />
                </div>
              </div>

              <div className="grid grid-cols-2 gap-4">
                <div>
                  <label className="mb-1 block text-xs font-medium text-slate-700">Tracking Mode</label>
                  <select
                    disabled={
                      typeModalMode === 'edit' &&
                      Boolean(editingType && items.some((i) => i.equipment_type_id === editingType.id))
                    }
                    value={typeForm.tracking_mode}
                    onChange={(e) => setTypeForm({ ...typeForm, tracking_mode: e.target.value as EquipmentTrackingMode })}
                    className="h-10 w-full rounded-lg border border-slate-200 bg-white px-3 text-sm disabled:bg-slate-50 disabled:text-slate-500 focus:border-blue-600 focus:outline-none"
                  >
                    {EQUIPMENT_TRACKING_MODES.map((m) => (
                      <option key={m} value={m}>
                        {m === 'serialized' ? 'Individually Serialized' : 'Quantity-Based Accessory'}
                      </option>
                    ))}
                  </select>
                  {typeModalMode === 'edit' &&
                    editingType &&
                    items.some((i) => i.equipment_type_id === editingType.id) && (
                      <p className="mt-1 text-[11px] text-slate-500">Locked because stock exists.</p>
                    )}
                </div>
                {typeModalMode === 'edit' && (
                  <div className="flex items-end pb-2">
                    <label className="inline-flex items-center gap-2 text-xs font-medium text-slate-700">
                      <input
                        type="checkbox"
                        checked={typeForm.is_active}
                        onChange={(e) => setTypeForm({ ...typeForm, is_active: e.target.checked })}
                        className="h-4 w-4 rounded border-slate-300 text-blue-600"
                      />
                      Active Equipment Type
                    </label>
                  </div>
                )}
              </div>

              {typeForm.tracking_mode === 'serialized' && (
                <div className="rounded-lg border border-blue-100 bg-blue-50/50 p-3.5">
                  <p className="text-[11px] font-medium text-blue-950">
                    Required Serial Identifiers (select at least one)
                  </p>
                  <div className="mt-2.5 flex flex-wrap gap-4 text-xs text-slate-700">
                    <label className="inline-flex items-center gap-2">
                      <input
                        type="checkbox"
                        checked={typeForm.requires_kit_serial}
                        onChange={(e) => setTypeForm({ ...typeForm, requires_kit_serial: e.target.checked })}
                        className="h-4 w-4 rounded border-slate-300 text-blue-600"
                      />
                      Kit Serial Number
                    </label>
                    <label className="inline-flex items-center gap-2">
                      <input
                        type="checkbox"
                        checked={typeForm.requires_ut_id}
                        onChange={(e) => setTypeForm({ ...typeForm, requires_ut_id: e.target.checked })}
                        className="h-4 w-4 rounded border-slate-300 text-blue-600"
                      />
                      UT ID
                    </label>
                    <label className="inline-flex items-center gap-2">
                      <input
                        type="checkbox"
                        checked={typeForm.requires_router_serial}
                        onChange={(e) => setTypeForm({ ...typeForm, requires_router_serial: e.target.checked })}
                        className="h-4 w-4 rounded border-slate-300 text-blue-600"
                      />
                      Router Serial Number
                    </label>
                  </div>
                </div>
              )}

              <div>
                <label className="mb-1 block text-xs font-medium text-slate-700">Description</label>
                <textarea
                  rows={2}
                  value={typeForm.description}
                  onChange={(e) => setTypeForm({ ...typeForm, description: e.target.value })}
                  className="w-full rounded-lg border border-slate-200 p-3 text-sm focus:border-blue-600 focus:outline-none"
                />
              </div>

              <div className="flex items-center justify-end gap-3 border-t border-slate-100 pt-4">
                <button
                  type="button"
                  onClick={() => setTypeModalMode(null)}
                  className="rounded-lg border border-slate-200 px-4 py-2 text-xs font-medium text-slate-700 hover:bg-slate-50"
                >
                  Cancel
                </button>
                <button
                  type="submit"
                  disabled={submittingType}
                  className="rounded-lg bg-[#0F172A] px-4 py-2 text-xs font-medium text-white hover:bg-[#1E293B] disabled:opacity-60"
                >
                  {submittingType ? 'Saving...' : 'Save Equipment Type'}
                </button>
              </div>
            </form>
          </div>
        </div>
      )}
    </motion.div>
  );
};
