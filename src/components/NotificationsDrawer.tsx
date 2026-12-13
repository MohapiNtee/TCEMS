import React from 'react';
import { Bell, CheckCheck, Mail, MessageSquare, X } from 'lucide-react';
import { formatDateTime } from '../lib/roles';
import type {
  ActiveRoute,
  Employee,
  NotificationIntegrationStatus,
  TcemsNotification,
} from '../types/tcems';

interface NotificationsDrawerProps {
  open: boolean;
  onClose: () => void;
  currentUser: Employee;
  notifications: TcemsNotification[];
  integrations: NotificationIntegrationStatus | null;
  onMarkRead: (id: string) => Promise<void>;
  onMarkAllRead: () => Promise<void>;
  onNavigate: (route: ActiveRoute) => void;
}

export const NotificationsDrawer: React.FC<NotificationsDrawerProps> = ({
  open,
  onClose,
  currentUser,
  notifications,
  integrations,
  onMarkRead,
  onMarkAllRead,
  onNavigate,
}) => {
  if (!open) return null;

  const unreadCount = notifications.filter((n) => !n.is_read).length;

  const handleOpenNotification = async (item: TcemsNotification) => {
    if (!item.is_read) {
      await onMarkRead(item.id);
    }
    if (
      item.return_id ||
      item.type === 'RETURN_INITIATED' ||
      item.type === 'RETURN_CANCELLED' ||
      item.type === 'RETURN_SECURITY_VERIFIED' ||
      item.type === 'RETURN_COMPLETED' ||
      item.type === 'RETURN_DISCREPANCY' ||
      item.type === 'RETURN_DISCREPANCY_RESOLVED'
    ) {
      onNavigate('returns');
    } else if (
      item.installation_id ||
      item.type === 'EQUIPMENT_INSTALLED' ||
      item.type === 'EQUIPMENT_ACTIVATED'
    ) {
      onNavigate('installations');
    } else if (item.type === 'RETURN_OVERDUE') {
      onNavigate('outstanding-equipment');
    } else if (item.gate_pass_id && (item.type === 'MD_APPROVED_GATE_PASS' || item.type === 'EQUIPMENT_RELEASED')) {
      onNavigate('gate-passes');
    } else {
      onNavigate('requests');
    }
    onClose();
  };

  return (
    <div className="tcems-notification-drawer fixed inset-0 z-50 flex justify-end bg-[#060B18]/60 backdrop-blur-xs" role="dialog" aria-modal="true" aria-label="Notifications">
      <div className="flex h-full w-full max-w-md flex-col border-l border-slate-200 bg-white shadow-2xl">
        <div className="flex items-center justify-between border-b border-slate-200 bg-[#14243C] px-5 py-4 text-white">
          <div className="flex items-center gap-2.5">
            <Bell className="h-4 w-4 text-[#FFC397]" />
            <div>
              <h2 className="font-display text-sm font-semibold">Notifications</h2>
              <p className="text-[11px] text-slate-300 tabular-nums">
                {unreadCount} unread alert{unreadCount === 1 ? '' : 's'}
              </p>
            </div>
          </div>
          <div className="flex items-center gap-2">
            {unreadCount > 0 && (
              <button
                type="button"
                onClick={onMarkAllRead}
                className="inline-flex items-center gap-1 rounded-md border border-white/15 bg-white/10 px-2.5 py-1 text-[11px] font-medium text-white hover:bg-white/15"
              >
                <CheckCheck className="h-3.5 w-3.5" />
                Mark all read
              </button>
            )}
            <button
              type="button"
              onClick={onClose}
              className="rounded p-1 text-slate-300 hover:bg-white/10 hover:text-white"
              aria-label="Close notifications"
            >
              <X className="h-4 w-4" />
            </button>
          </div>
        </div>

        <div className="flex-1 overflow-y-auto divide-y divide-slate-100">
          {notifications.length === 0 ? (
            <div className="p-8 text-center text-xs text-slate-500">
              No workflow notifications yet. Request submissions, approvals, rejections, and gate releases appear here.
            </div>
          ) : (
            notifications.map((item) => (
              <button
                key={item.id}
                type="button"
                onClick={() => handleOpenNotification(item)}
                className={`block w-full px-5 py-4 text-left transition-colors hover:bg-slate-50 ${
                  item.is_read ? 'bg-white' : 'bg-[#FFF4E9]'
                }`}
              >
                <div className="flex items-start justify-between gap-2">
                  <p className={`text-xs ${item.is_read ? 'font-medium text-slate-800' : 'font-semibold text-slate-900'}`}>
                    {item.title}
                  </p>
                  {!item.is_read && (
                    <span className="shrink-0 font-mono text-[10px] font-semibold text-[#B94A10]">NEW</span>
                  )}
                </div>
                <p className="mt-1 text-xs leading-relaxed text-slate-600">{item.message}</p>
                <p className="mt-1.5 font-mono text-[10px] text-slate-400 tabular-nums">
                  {formatDateTime(item.created_at)}
                </p>
              </button>
            ))
          )}
        </div>

        {/* External Notification Channel Interfaces (Admin Visibility Only, Never Simulated) */}
        {currentUser.role === 'Administrator' && integrations && (
          <div className="border-t border-slate-200 bg-slate-50 p-4 text-xs">
            <p className="font-semibold text-slate-900">External Channel Integration Readiness</p>
            <div className="mt-2.5 space-y-2">
              <div className="rounded-md border border-slate-200 bg-white p-2.5">
                <div className="flex items-center justify-between">
                  <span className="inline-flex items-center gap-1.5 font-medium text-slate-800">
                    <Mail className="h-3.5 w-3.5 text-slate-500" />
                    Corporate Email Relay
                  </span>
                  <span className={integrations.email.configured ? 'font-medium text-emerald-700' : 'font-medium text-amber-700'}>
                    {integrations.email.configured ? 'Configured' : 'Not Configured'}
                  </span>
                </div>
                <p className="mt-1 text-[11px] text-slate-500">{integrations.email.statusMessage}</p>
              </div>

              <div className="rounded-md border border-slate-200 bg-white p-2.5">
                <div className="flex items-center justify-between">
                  <span className="inline-flex items-center gap-1.5 font-medium text-slate-800">
                    <MessageSquare className="h-3.5 w-3.5 text-slate-500" />
                    Slack Workspace Alerting
                  </span>
                  <span className={integrations.slack.configured ? 'font-medium text-emerald-700' : 'font-medium text-amber-700'}>
                    {integrations.slack.configured ? 'Configured' : 'Not Configured'}
                  </span>
                </div>
                <p className="mt-1 text-[11px] text-slate-500">{integrations.slack.statusMessage}</p>
              </div>
            </div>
          </div>
        )}
      </div>
    </div>
  );
};
