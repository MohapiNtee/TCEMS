import { useCallback, useEffect, useMemo, useState } from 'react';
import type { Session } from '@supabase/supabase-js';
import { tcemsApi } from './lib/api';
import { getOrCreateSupabaseClient } from './lib/supabase';
import { FUTURE_MODULES, setSystemBranding, setSystemTimezone } from './lib/roles';
import { LoginView, type AuthScreenMode } from './components/LoginView';
import { WorkspaceShell } from './components/WorkspaceShell';
import { RoleDashboardView } from './components/RoleDashboardView';
import { EmployeesView } from './components/EmployeesView';
import { DepartmentsView } from './components/DepartmentsView';
import { InventoryView } from './components/InventoryView';
import { RequestsView } from './components/RequestsView';
import { GatePassesView } from './components/GatePassesView';
import { ReturnsView } from './components/ReturnsView';
import { InstallationsView } from './components/InstallationsView';
import { OutstandingEquipmentView } from './components/OutstandingEquipmentView';
import { ReportsCenterView } from './components/ReportsCenterView';
import { SystemSettingsView } from './components/SystemSettingsView';
import { EquipmentPassportModal } from './components/EquipmentPassportModal';
import { NotificationsDrawer } from './components/NotificationsDrawer';
import { AuditLogsView } from './components/AuditLogsView';
import { ProfileView } from './components/ProfileView';
import { FutureModuleView } from './components/FutureModuleView';
import type {
  ActiveRoute,
  DashboardSummary,
  Department,
  Employee,
  NotificationIntegrationStatus,
  PublicSystemConfig,
  ReportFilterState,
  ReportKey,
  RequestWorkflowSummary,
  SystemBranding,
  TcemsNotification,
} from './types/tcems';

export default function App() {
  const [config, setConfig] = useState<PublicSystemConfig | null>(null);
  const [bootLoading, setBootLoading] = useState(true);
  const [session, setSession] = useState<Session | null>(null);
  const [authMode, setAuthMode] = useState<AuthScreenMode>('login');
  const [authError, setAuthError] = useState<string | null>(null);

  const [currentEmployee, setCurrentEmployee] = useState<Employee | null>(null);
  const [selectedRoute, setActiveRoute] = useState<ActiveRoute>(() => {
    const params = new URLSearchParams(window.location.search);
    return params.get('gatePassToken') ? 'gate-passes' : 'overview';
  });

  const activeRoute: ActiveRoute = currentEmployee?.role === 'Requester' && (selectedRoute === 'employees' || selectedRoute === 'departments') ? 'overview' : selectedRoute;

  const [summary, setSummary] = useState<DashboardSummary | null>(null);
  const [requestSummary, setRequestSummary] = useState<RequestWorkflowSummary | null>(null);
  const [employees, setEmployees] = useState<Employee[]>([]);
  const [departments, setDepartments] = useState<Department[]>([]);
  const [notifications, setNotifications] = useState<TcemsNotification[]>([]);
  const [unreadCount, setUnreadCount] = useState(0);
  const [notificationIntegrations, setNotificationIntegrations] =
    useState<NotificationIntegrationStatus | null>(null);
  const [notificationsOpen, setNotificationsOpen] = useState(false);
  const [passportItemId, setPassportItemId] = useState<string | null>(null);
  const [reportDrilldown, setReportDrilldown] = useState<{
    tab?: 'reports' | 'intelligence';
    reportKey?: ReportKey;
    filters?: ReportFilterState;
  } | null>(null);
  const [dataLoading, setDataLoading] = useState(false);
  const [branding, setBranding] = useState<SystemBranding | null>(null);

  const loadSystemBranding = useCallback(async () => {
    try {
      const res = await tcemsApi.getSystemBranding();
      if (res.branding) {
        setBranding(res.branding);
        setSystemBranding(res.branding);
        setSystemTimezone(res.branding.system_timezone);
      }
    } catch {
      // Safe fallback to defaults
    }
  }, []);

  // 1. Load runtime Supabase config and corporate branding from backend
  useEffect(() => {
    let active = true;
    tcemsApi
      .getPublicConfig()
      .then((cfg) => {
        if (active) setConfig(cfg);
      })
      .catch(() => {
        if (active) {
          setConfig({
            configured: false,
            privilegedConfigured: false,
            missingKeys: ['SUPABASE_URL', 'SUPABASE_ANON_KEY'],
            supabaseUrl: null,
            supabaseAnonKey: null,
            hasAnyAdmin: null,
          });
        }
      })
      .finally(() => {
        if (active) setBootLoading(false);
      });
    loadSystemBranding();
    return () => {
      active = false;
    };
  }, [loadSystemBranding]);

  const supabase = useMemo(() => getOrCreateSupabaseClient(config), [config]);

  // 2. Subscribe to Supabase Auth state changes
  useEffect(() => {
    if (!supabase) return;

    supabase.auth.getSession().then(({ data }) => {
      setSession(data.session ?? null);
    });

    const { data: listener } = supabase.auth.onAuthStateChange((event, nextSession) => {
      setSession(nextSession);
      if (event === 'PASSWORD_RECOVERY') {
        setAuthMode('update-password');
      } else if (event === 'SIGNED_OUT') {
        setCurrentEmployee(null);
        setSummary(null);
        setRequestSummary(null);
        setEmployees([]);
        setDepartments([]);
        setNotifications([]);
        setUnreadCount(0);
        setNotificationIntegrations(null);
        setNotificationsOpen(false);
        setActiveRoute('overview');
      }
    });

    return () => {
      listener.subscription.unsubscribe();
    };
  }, [supabase]);

  const loadWorkflowIndicators = useCallback(async (accessToken: string) => {
    const [reqSumRes, notifRes] = await Promise.all([
      tcemsApi.getRequestsSummary(accessToken).catch(() => null),
      tcemsApi.getNotifications(accessToken).catch(() => null),
    ]);
    if (reqSumRes) {
      setRequestSummary(reqSumRes);
    }
    if (notifRes) {
      setNotifications(notifRes.notifications || []);
      setUnreadCount(notifRes.unreadCount || 0);
      setNotificationIntegrations(notifRes.integrations || null);
    }
  }, []);

  // 3. Load authenticated employee + role data from server (enforces active status & RBAC)
  const loadWorkspaceData = useCallback(
    async (accessToken: string) => {
      setDataLoading(true);
      try {
        const meRes = await tcemsApi.getCurrentEmployee(accessToken);
        setCurrentEmployee(meRes.employee);
        setAuthError(null);

        if (meRes.employee.role === 'Requester') {
          setSummary(null);
          setEmployees([]);
          setDepartments([]);
        } else {
          const [summaryRes, empRes, deptRes] = await Promise.all([
            tcemsApi.getDashboardSummary(accessToken),
            tcemsApi.getEmployees(accessToken),
            tcemsApi.getDepartments(accessToken),
          ]);
          setSummary(summaryRes);
          setEmployees(empRes.employees);
          setDepartments(deptRes.departments);
        }

        await loadWorkflowIndicators(accessToken);
      } catch (err) {
        const message = err instanceof Error ? err.message : 'Unable to verify employee session.';
        setAuthError(message);
        setCurrentEmployee(null);
        if (supabase) {
          await supabase.auth.signOut();
        }
      } finally {
        setDataLoading(false);
      }
    },
    [supabase, loadWorkflowIndicators]
  );

  useEffect(() => {
    if (session?.access_token && authMode !== 'update-password') {
      loadWorkspaceData(session.access_token);
    }
  }, [session?.access_token, authMode, loadWorkspaceData]);

  const handleSignOut = async () => {
    if (supabase) {
      await supabase.auth.signOut();
    }
    setCurrentEmployee(null);
    setAuthMode('login');
  };

  const handleRecoveryPasswordUpdated = async () => {
    let auditWarning = false;
    if (session?.access_token) {
      try { await tcemsApi.auditPasswordUpdated(session.access_token); } catch { auditWarning = true; }
    } else { auditWarning = true; }
    if (auditWarning) window.alert('Password updated, but the security audit report could not be recorded. Contact your administrator.');
    setAuthMode('login');
    if (session?.access_token) {
      await loadWorkspaceData(session.access_token);
    }
  };

  if (bootLoading) {
    return (
      <div className="flex min-h-screen items-center justify-center bg-[#080E1F] text-sm text-slate-300">
        Initializing T-Connect Equipment Management System...
      </div>
    );
  }

  // Unauthenticated, password recovery, or deactivated lockout screen
  if (!session || !currentEmployee || authMode === 'update-password') {
    return (
      <LoginView
        supabase={supabase}
        config={config}
        branding={branding}
        mode={authMode}
        onModeChange={setAuthMode}
        externalError={authError}
        onClearExternalError={() => setAuthError(null)}
        onPasswordUpdated={handleRecoveryPasswordUpdated}
      />
    );
  }

  const refreshData = async () => {
    if (session?.access_token) {
      await loadWorkspaceData(session.access_token);
    }
  };

  const refreshWorkflowIndicators = async () => {
    if (session?.access_token) {
      await loadWorkflowIndicators(session.access_token);
    }
  };

  const handleMarkNotificationRead = async (id: string) => {
    if (!session?.access_token) return;
    await tcemsApi.markNotificationRead(session.access_token, id).catch(() => undefined);
    await refreshWorkflowIndicators();
  };

  const handleMarkAllNotificationsRead = async () => {
    if (!session?.access_token) return;
    await tcemsApi.markAllNotificationsRead(session.access_token).catch(() => undefined);
    await refreshWorkflowIndicators();
  };

  const canViewAuditLogs =
    currentEmployee.role === 'Administrator' || currentEmployee.role === 'Security Officer';

  const futureModule = FUTURE_MODULES.find((m) => m.id === activeRoute);

  return (
    <>
      <WorkspaceShell
        employee={currentEmployee}
        branding={branding}
        activeRoute={activeRoute}
        onNavigate={setActiveRoute}
        onSignOut={handleSignOut}
        unreadNotificationsCount={unreadCount}
        actionRequiredCount={requestSummary?.myActionRequiredCount ?? 0}
        onOpenNotifications={() => {
          setNotificationsOpen(true);
          refreshWorkflowIndicators();
        }}
      >
        {activeRoute === 'overview' && (
          <RoleDashboardView
            token={session.access_token}
            employee={currentEmployee}
            departments={departments}
            summary={summary}
            requestSummary={requestSummary}
            loading={dataLoading}
            onNavigate={setActiveRoute}
            onOpenReport={(reportKey, filters, tab) => {
              setReportDrilldown({ reportKey, filters, tab });
              setActiveRoute('reports');
            }}
          />
        )}

        {activeRoute === 'employees' && (
          <EmployeesView
            token={session.access_token}
            currentUser={currentEmployee}
            employees={employees}
            departments={departments}
            loading={dataLoading}
            privilegedConfigured={Boolean(config?.privilegedConfigured)}
            onRefresh={refreshData}
          />
        )}

        {activeRoute === 'departments' && (
          <DepartmentsView
            token={session.access_token}
            currentUser={currentEmployee}
            departments={departments}
            loading={dataLoading}
            onRefresh={refreshData}
          />
        )}

        {activeRoute === 'inventory' && (
          <InventoryView token={session.access_token} currentUser={currentEmployee} />
        )}

        {activeRoute === 'requests' && (
          <RequestsView
            token={session.access_token}
            currentUser={currentEmployee}
            onWorkflowUpdated={refreshWorkflowIndicators}
          />
        )}

        {activeRoute === 'gate-passes' && (
          <GatePassesView token={session.access_token} currentUser={currentEmployee} />
        )}

        {activeRoute === 'returns' && (
          <ReturnsView
            token={session.access_token}
            currentUser={currentEmployee}
            onWorkflowUpdated={refreshWorkflowIndicators}
            onOpenPassport={(id) => setPassportItemId(id)}
          />
        )}

        {activeRoute === 'installations' && (
          <InstallationsView
            token={session.access_token}
            currentUser={currentEmployee}
            onWorkflowUpdated={refreshWorkflowIndicators}
            onOpenPassport={(id) => setPassportItemId(id)}
          />
        )}

        {activeRoute === 'outstanding-equipment' && (
          <OutstandingEquipmentView
            token={session.access_token}
            currentUser={currentEmployee}
            onNavigate={setActiveRoute}
            onWorkflowUpdated={refreshWorkflowIndicators}
            onOpenPassport={(id) => setPassportItemId(id)}
          />
        )}

        {activeRoute === 'reports' && (
          <ReportsCenterView
            token={session.access_token}
            currentUser={currentEmployee}
            departments={departments}
            initialTab={reportDrilldown?.tab}
            initialReportKey={reportDrilldown?.reportKey}
            initialFilters={reportDrilldown?.filters}
          />
        )}

        {activeRoute === 'audit-logs' && canViewAuditLogs && (
          <AuditLogsView token={session.access_token} departments={departments} />
        )}

        {activeRoute === 'audit-logs' && !canViewAuditLogs && (
          <div className="rounded-xl border border-red-200 bg-red-50 p-6 text-sm text-red-800">
            Access denied. Audit logs are restricted to Administrators and Security Officers.
          </div>
        )}

        {activeRoute === 'system-settings' && currentEmployee.role === 'Administrator' && (
          <SystemSettingsView
            token={session.access_token}
            currentUser={currentEmployee}
            onBrandingUpdated={loadSystemBranding}
          />
        )}

        {activeRoute === 'system-settings' && currentEmployee.role !== 'Administrator' && (
          <div className="rounded-xl border border-red-200 bg-red-50 p-6 text-sm text-red-800">
            Access denied. System Settings and notification configuration are restricted to Administrators.
          </div>
        )}

        {activeRoute === 'profile' && supabase && (
          <ProfileView
            supabase={supabase}
            token={session.access_token}
            employee={currentEmployee}
          />
        )}

        {futureModule && (
          <FutureModuleView
            moduleSpec={futureModule}
            currentUser={currentEmployee}
          />
        )}
      </WorkspaceShell>

      <NotificationsDrawer
        open={notificationsOpen}
        onClose={() => setNotificationsOpen(false)}
        currentUser={currentEmployee}
        notifications={notifications}
        integrations={notificationIntegrations}
        onMarkRead={handleMarkNotificationRead}
        onMarkAllRead={handleMarkAllNotificationsRead}
        onNavigate={setActiveRoute}
      />

      {passportItemId && (
        <EquipmentPassportModal
          token={session.access_token}
          itemId={passportItemId}
          onClose={() => setPassportItemId(null)}
        />
      )}
    </>
  );
}
