import React, { useEffect, useState } from 'react';
import {
  BarChart3,
  Bell,
  Building2,
  ClipboardList,
  Clock,
  Cpu,
  FileSearch,
  LayoutDashboard,
  LogOut,
  Menu,
  Package,
  PanelLeftClose,
  PanelLeftOpen,
  QrCode,
  RotateCcw,
  Settings,
  ShieldCheck,
  UserCircle2,
  Wallet,
  Wrench,
  X,
} from 'lucide-react';
import { BrandMark } from './BrandMark';
import { FUTURE_MODULES } from '../lib/roles';
import type { ActiveRoute, Employee, SystemBranding } from '../types/tcems';

interface WorkspaceShellProps {
  employee: Employee;
  branding?: SystemBranding | null;
  activeRoute: ActiveRoute;
  onNavigate: (route: ActiveRoute) => void;
  onSignOut: () => Promise<void>;
  unreadNotificationsCount?: number;
  actionRequiredCount?: number;
  onOpenNotifications?: () => void;
  children: React.ReactNode;
}

interface NavItemDef {
  id: ActiveRoute;
  label: string;
  icon: React.ComponentType<{ className?: string }>;
  badge?: number;
}

const SIDEBAR_STORAGE_KEY = 'tcems_sidebar_collapsed';

export const WorkspaceShell: React.FC<WorkspaceShellProps> = ({
  employee,
  branding,
  activeRoute,
  onNavigate,
  onSignOut,
  unreadNotificationsCount = 0,
  actionRequiredCount = 0,
  onOpenNotifications,
  children,
}) => {
  const [mobileMenuOpen, setMobileMenuOpen] = useState(false);
  const [collapsed, setCollapsed] = useState<boolean>(() => {
    try {
      return localStorage.getItem(SIDEBAR_STORAGE_KEY) === 'true';
    } catch {
      return false;
    }
  });

  useEffect(() => {
    try {
      localStorage.setItem(SIDEBAR_STORAGE_KEY, String(collapsed));
    } catch {
      // Ignore storage errors
    }
  }, [collapsed]);

  useEffect(() => {
    if (!mobileMenuOpen) return;
    const onKeyDown = (event: KeyboardEvent) => {
      if (event.key === 'Escape') setMobileMenuOpen(false);
    };
    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, [mobileMenuOpen]);

  const isAdmin = employee.role === 'Administrator';
  const isRequester = employee.role === 'Requester';
  const canViewAuditLogs = employee.role === 'Administrator' || employee.role === 'Security Officer';

  const overviewItems: NavItemDef[] = [
    { id: 'overview', label: 'Dashboard', icon: LayoutDashboard },
    { id: 'reports', label: 'Reports & Insights', icon: BarChart3 },
  ];

  const operationsItems: NavItemDef[] = [
    {
      id: 'requests',
      label: 'Requests & Approvals',
      icon: ClipboardList,
      badge: actionRequiredCount > 0 ? actionRequiredCount : undefined,
    },
    { id: 'gate-passes', label: 'Gate Pass & Security', icon: QrCode },
    { id: 'returns', label: 'Equipment Returns', icon: RotateCcw },
    { id: 'installations', label: 'Installations', icon: Cpu },
    { id: 'outstanding-equipment', label: 'Outstanding Equipment', icon: Clock },
  ];

  const warehouseOrgItems: NavItemDef[] = [
    { id: 'inventory', label: isRequester ? 'Equipment Catalog' : 'Inventory & Stock', icon: Package },
    ...(!isRequester ? [
      { id: 'employees' as const, label: 'Employees', icon: UserCircle2 },
      { id: 'departments' as const, label: 'Departments', icon: Building2 },
    ] : []),
  ];

  const governanceItems: NavItemDef[] = [
    ...(canViewAuditLogs ? [{ id: 'audit-logs' as const, label: 'Audit Trail', icon: FileSearch }] : []),
    ...(isAdmin ? [{ id: 'system-settings' as const, label: 'System Settings', icon: Settings }] : []),
    { id: 'profile', label: 'My Account', icon: ShieldCheck },
  ];

  const futureIcons: Record<string, React.ComponentType<{ className?: string }>> = {
    'future-maintenance': Wrench,
    'future-procurement': Wallet,
  };

  const allItems = [
    ...overviewItems,
    ...operationsItems,
    ...warehouseOrgItems,
    ...governanceItems,
  ];

  const activeTitle =
    allItems.find((i) => i.id === activeRoute)?.label ||
    FUTURE_MODULES.find((m) => m.id === activeRoute)?.title ||
    'Dashboard';

  const companyTitle = branding?.company_short_name || 'T-Connect';
  const logoUrl = branding?.include_logo_in_documents ? branding.company_logo_url : undefined;

  const handleNavClick = (route: ActiveRoute) => {
    onNavigate(route);
    setMobileMenuOpen(false);
  };

  const renderSection = (title: string, items: NavItemDef[], isCompact: boolean) => (
    <div>
      {!isCompact && (
        <p className="px-3 text-[11px] font-semibold tracking-wider text-slate-400 uppercase">
          {title}
        </p>
      )}
      <div className={`${isCompact ? '' : 'mt-2 '}space-y-1`}>
        {items.map((item) => {
          const Icon = item.icon;
          const isActive = activeRoute === item.id;
          return (
            <button
              key={item.id}
              type="button"
              title={isCompact ? item.label : undefined}
              onClick={() => handleNavClick(item.id)}
              aria-current={isActive ? 'page' : undefined}
              aria-label={item.label}
              className={`flex w-full items-center ${
                isCompact ? 'justify-center px-2' : 'justify-between gap-2 px-3'
              } rounded-xl py-2.5 text-left text-[13px] font-medium transition-colors whitespace-nowrap focus-visible:outline-2 focus-visible:outline-[#F47B20] ${
                isActive
                  ? 'bg-[#F47B20]/15 text-white ring-1 ring-inset ring-[#F47B20]/40'
                  : 'text-slate-300 hover:bg-white/6 hover:text-white'
              }`}
            >
              <span className={`flex min-w-0 items-center ${isCompact ? '' : 'gap-3'}`}>
                <Icon className={`h-4 w-4 shrink-0 ${isActive ? 'text-[#FFB27C]' : 'text-slate-400'}`} />
                {!isCompact && <span className="truncate">{item.label}</span>}
              </span>
              {!isCompact && item.badge !== undefined && (
                <span className="rounded bg-[#F47B20]/25 px-1.5 py-0.5 font-mono text-[10px] font-semibold text-[#FFD8BD] tabular-nums shrink-0">
                  {item.badge}
                </span>
              )}
            </button>
          );
        })}
      </div>
    </div>
  );

  const renderSidebarContent = (isCompact: boolean) => (
    <div className="flex h-full flex-col bg-[#14243C] text-slate-200 tcems-sidebar">
      {/* Brand Header */}
      <div className={`flex items-center ${isCompact ? 'justify-center px-2' : 'justify-between px-4'} border-b border-white/10 py-4`}>
        <div className="flex min-w-0 items-center gap-3">
          <BrandMark tone="light" size={30} logoUrl={logoUrl} alt={companyTitle} />
          {!isCompact && (
            <div className="min-w-0">
              <span className="font-display block truncate text-sm font-semibold tracking-tight text-white">
                {companyTitle}
              </span>
              <span className="block truncate text-[11px] text-[#FFD8BD]/75">
                Equipment Management
              </span>
            </div>
          )}
        </div>
        {!isCompact && (
          <button
            type="button"
            onClick={() => setMobileMenuOpen(false)}
            className="rounded p-1 text-slate-400 hover:text-white lg:hidden"
            aria-label="Close navigation"
          >
            <X className="h-5 w-5" />
          </button>
        )}
      </div>

      {/* Business-Function Navigation */}
      <nav className={`flex-1 space-y-5 overflow-y-auto ${isCompact ? 'px-2' : 'px-3'} py-5`} aria-label="Primary Navigation">
        {renderSection('Overview', overviewItems, isCompact)}
        {renderSection('Equipment workflows', operationsItems, isCompact)}
        {renderSection(isRequester ? 'Equipment' : 'People & stock', warehouseOrgItems, isCompact)}
        {renderSection('Account & settings', governanceItems, isCompact)}

        {FUTURE_MODULES.some((mod) => mod.intendedRoles.includes(employee.role)) && <div>
          {!isCompact && (
            <p className="px-3 text-[11px] font-semibold tracking-wider text-slate-400 uppercase">
              Planned Modules
            </p>
          )}
          <div className={`${isCompact ? '' : 'mt-2 '}space-y-1`}>
            {FUTURE_MODULES.filter((mod) => mod.intendedRoles.includes(employee.role)).map((mod) => {
              const Icon = futureIcons[mod.id] || Wrench;
              const isActive = activeRoute === mod.id;
              return (
                <button
                  key={mod.id}
                  type="button"
                  title={isCompact ? mod.title : undefined}
                  onClick={() => handleNavClick(mod.id)}
                  className={`flex w-full items-center ${
                    isCompact ? 'justify-center px-2' : 'justify-between gap-2 px-3'
                  } rounded-lg py-2 text-left text-xs transition-colors whitespace-nowrap ${
                    isActive
                      ? 'bg-white/10 text-white'
                      : 'text-slate-400 hover:bg-white/5 hover:text-slate-200'
                  }`}
                >
                  <span className={`flex min-w-0 items-center ${isCompact ? '' : 'gap-3'}`}>
                    <Icon className="h-4 w-4 shrink-0 text-slate-500" />
                    {!isCompact && <span className="truncate">{mod.title}</span>}
                  </span>
                </button>
              );
            })}
          </div>
        </div>}
      </nav>

      {/* Signed-in Employee Card */}
      <div className="border-t border-white/10 p-3">
        {!isCompact && (
          <div className="mb-3 min-w-0 px-1">
            <p className="truncate text-xs font-medium text-white">{employee.full_name}</p>
            <p className="mt-0.5 truncate text-[11px] text-[#FFC397]">{employee.role}</p>
            <p className="mt-0.5 truncate font-mono text-[11px] text-slate-400">
              {employee.employee_code} · {employee.department?.code || 'DEPT'}
            </p>
          </div>
        )}
        <button
          type="button"
          title={isCompact ? 'Sign Out' : undefined}
          onClick={onSignOut}
          className="flex w-full items-center justify-center gap-2 rounded-lg border border-white/12 bg-white/5 px-3 py-2 text-xs font-medium text-slate-200 transition-colors hover:bg-white/10 hover:text-white whitespace-nowrap"
        >
          <LogOut className="h-3.5 w-3.5 shrink-0" />
          {!isCompact && <span>Sign Out</span>}
        </button>
      </div>
    </div>
  );

  return (
    <div className="tcems-workspace flex min-h-screen w-full min-w-0 bg-[#F4F6FA] text-slate-900">
      {/* Persistent Collapsible Desktop Sidebar */}
      <aside
        className={`hidden shrink-0 border-r border-slate-200 transition-[width] duration-200 lg:block ${
          collapsed ? 'w-[72px]' : 'w-[264px]'
        }`}
      >
        <div className="sticky top-0 h-dvh">{renderSidebarContent(collapsed)}</div>
      </aside>

      {/* Mobile Drawer */}
      {mobileMenuOpen && (
        <div className="fixed inset-0 z-50 flex lg:hidden">
          <div
            className="fixed inset-0 bg-[#060B18]/70 backdrop-blur-xs"
            onClick={() => setMobileMenuOpen(false)}
          />
          <aside className="relative z-10 w-[264px] max-w-[85vw]">{renderSidebarContent(false)}</aside>
        </div>
      )}

      {/* Main Content Viewport */}
      <div className="flex min-w-0 flex-1 flex-col">
        <header className="sticky top-0 z-30 flex h-16 items-center justify-between gap-2 border-b border-slate-200 bg-white/95 px-3 sm:gap-4 backdrop-blur-xs sm:px-8">
          <div className="flex min-w-0 items-center gap-3">
            <button
              type="button"
              onClick={() => setMobileMenuOpen(true)}
              className="rounded-lg border border-slate-200 p-2 text-slate-600 hover:bg-slate-50 lg:hidden"
              aria-label="Open navigation menu" aria-expanded={mobileMenuOpen}
            >
              <Menu className="h-4 w-4" />
            </button>
            <button
              type="button"
              onClick={() => setCollapsed((prev) => !prev)}
              className="hidden rounded-lg border border-slate-200 p-2 text-slate-600 hover:bg-slate-50 lg:inline-flex"
              aria-label={collapsed ? 'Expand sidebar navigation' : 'Collapse sidebar navigation'}
              title={collapsed ? 'Expand sidebar' : 'Collapse sidebar'}
            >
              {collapsed ? (
                <PanelLeftOpen className="h-4 w-4" />
              ) : (
                <PanelLeftClose className="h-4 w-4" />
              )}
            </button>
            <div className="flex min-w-0 items-center gap-2 text-sm">
              <span className="hidden font-display font-semibold text-slate-900 whitespace-nowrap shrink-0 md:inline">
                {companyTitle}
              </span>
              <span className="hidden text-slate-300 md:inline" aria-hidden="true">/</span>
              <span className="truncate font-medium text-slate-600">{activeTitle}</span>
            </div>
          </div>

          <div className="flex items-center gap-2 shrink-0 sm:gap-3">
            {branding?.system_timezone && (
              <span className="hidden rounded-md border border-slate-200 bg-slate-50 px-2 py-1 font-mono text-[11px] text-slate-600 xl:inline-block">
                {branding.system_timezone}
              </span>
            )}

            {onOpenNotifications && (
              <button
                type="button"
                onClick={onOpenNotifications}
                aria-label="Open workflow notifications"
                className="relative inline-flex h-9 w-9 items-center justify-center rounded-lg border border-slate-200 bg-white text-slate-700 transition-colors hover:bg-slate-50"
              >
                <Bell className="h-4 w-4" />
                {unreadNotificationsCount > 0 && (
                  <span className="absolute -top-1 -right-1 flex h-4 min-w-4 items-center justify-center rounded-full bg-[#B94A10] px-1 font-mono text-[10px] font-semibold text-white tabular-nums">
                    {unreadNotificationsCount > 99 ? '99+' : unreadNotificationsCount}
                  </span>
                )}
              </button>
            )}

            <div className="hidden text-right xl:block">
              <p className="text-xs font-medium text-slate-900 whitespace-nowrap">{employee.full_name}</p>
              <p className="text-[11px] text-slate-500 whitespace-nowrap">{employee.department?.name}</p>
            </div>
            <button
              type="button"
              onClick={onSignOut}
              className="inline-flex items-center gap-1.5 rounded-lg border border-slate-200 bg-white px-3 py-1.5 text-xs font-medium text-slate-700 transition-colors hover:bg-slate-50 whitespace-nowrap shrink-0"
            >
              <LogOut className="h-3.5 w-3.5" />
              Sign Out
            </button>
          </div>
        </header>

        <main className="tcems-main mx-auto w-full min-w-0 max-w-[1600px] flex-1 px-3 py-5 sm:px-6 sm:py-7">
          {children}
        </main>
      </div>
    </div>
  );
};
