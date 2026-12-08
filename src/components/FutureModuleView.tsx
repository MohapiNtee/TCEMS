import React, { useState } from 'react';
import { motion } from 'motion/react';
import { CalendarClock, CheckCircle2, Layers } from 'lucide-react';
import type { Employee, FutureModuleSpec } from '../types/tcems';

interface FutureModuleViewProps {
  moduleSpec: FutureModuleSpec;
  currentUser: Employee;
}

export const FutureModuleView: React.FC<FutureModuleViewProps> = ({
  moduleSpec,
  currentUser,
}) => {
  const [imgFailed, setImgFailed] = useState(false);

  return (
    <motion.div
      key={moduleSpec.id}
      initial={{ opacity: 0, y: 6 }}
      animate={{ opacity: 1, y: 0 }}
      transition={{ duration: 0.25, ease: [0.16, 1, 0.3, 1] }}
      className="space-y-6"
    >
      <div className="overflow-hidden rounded-xl border border-slate-200 bg-white">
        <div className="grid grid-cols-1 lg:grid-cols-12 lg:items-stretch">
          <div className="space-y-4 p-6 sm:p-8 lg:col-span-7">
            <div className="flex items-center gap-2 text-xs text-slate-500">
              <CalendarClock className="h-4 w-4 text-blue-700" />
              <span className="font-mono font-medium text-blue-700">{moduleSpec.phase}</span>
              <span aria-hidden="true">·</span>
              <span>Prepared Navigation</span>
            </div>

            <h1 className="font-display text-2xl font-semibold tracking-tight text-slate-900">
              {moduleSpec.title}
            </h1>

            <p className="text-sm leading-relaxed text-slate-600">
              {moduleSpec.summary}
            </p>

            <div className="border-t border-slate-100 pt-4">
              <h2 className="text-xs font-semibold tracking-wide text-slate-500 uppercase">
                Planned Functional Scope
              </h2>
              <ul className="mt-3 space-y-2.5 text-sm text-slate-700">
                {moduleSpec.capabilities.map((cap) => (
                  <li key={cap} className="flex items-start gap-2.5">
                    <CheckCircle2 className="mt-0.5 h-4 w-4 shrink-0 text-blue-600" />
                    <span>{cap}</span>
                  </li>
                ))}
              </ul>
            </div>

            <div className="border-t border-slate-100 pt-4 text-xs text-slate-600">
              <span className="font-medium text-slate-900">Primary Operational Roles: </span>
              <span>{moduleSpec.intendedRoles.join(' · ')}</span>
            </div>

            <div className="rounded-lg border border-slate-200 bg-slate-50 p-3.5 text-xs text-slate-600">
              <Layers className="mb-1 inline-block h-3.5 w-3.5 text-blue-700" />{' '}
              Core TCEMS identity, inventory custody, request approvals, and gate pass workflows ({currentUser.department?.name || 'Active Department'}) provide the foundation before enabling {moduleSpec.title}.
            </div>
          </div>

          <div className="relative min-h-[240px] bg-[#0B1326] lg:col-span-5">
            {!imgFailed ? (
              <img
                src="/src/assets/images/equipment_network_hero_1796380594723.jpg"
                alt="T-Connect enterprise hardware infrastructure"
                referrerPolicy="no-referrer"
                onError={() => setImgFailed(true)}
                className="h-full w-full object-cover"
              />
            ) : (
              <div className="bg-enterprise-grid flex h-full w-full items-center justify-center p-8 text-xs text-slate-400">
                T-Connect Infrastructure Module
              </div>
            )}
            <div
              aria-hidden="true"
              className="pointer-events-none absolute inset-0 bg-gradient-to-t from-[#080E1F]/70 via-transparent to-transparent"
            />
          </div>
        </div>
      </div>
    </motion.div>
  );
};
