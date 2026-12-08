# T-Connect Equipment Management System (TCEMS) — Production Readiness Overview

This document summarizes the production architecture, security posture, configuration model, and operational readiness controls of the **T-Connect Equipment Management System (TCEMS)**.

---

## 1. System Architecture
- **Frontend**: React, TypeScript, Tailwind CSS, and Lucide icons delivered via Vite, using business-function navigation (`Overview`, `Employees`, `Departments`, `Inventory & Stock`, `Equipment Requests`, `Digital Gate Passes`, `Equipment Returns`, `Installations`, `Outstanding Equipment`, `Reports & Intelligence`, `Audit Logs`, `System Settings`, and `My Profile`).
- **Backend API**: Node.js + Express (`server.ts` and modular routers in `server/`), serving authenticated endpoints, server-side CSV/Excel/PDF report exports, runtime Supabase bootstrap checks, and outbound notification dispatchers.
- **Database & Auth**: Supabase PostgreSQL + Supabase Auth + Row Level Security (RLS) enforced across all operational tables via ordered SQL migrations `001` through `009`.
- **Default Timezone**: `Africa/Maseru` (configurable by Administrators in **System Settings → Branding & Localization**).

---

## 2. Core Functional Capabilities
1. **Identity, Employees & Departments**: Role-based access control across 7 corporate roles (`Administrator`, `Requester`, `Technician`, `Stock Controller`, `Finance Manager`, `Managing Director`, `Security Officer`), universal departmental request eligibility (`can_request_equipment = true`), immediate account deactivation enforcement, and first-administrator single-use bootstrap.
2. **Inventory Custody & Bulk Intake**: Serialized (`KIT` / `UT` / `Router`) and quantity-batch warehouse stock, Digital Equipment Passports, immutable stock movement logs, and strict bulk `.csv` / `.xlsx` import validation.
3. **Equipment Requests & Sequential Release Governance**: Multi-line requests with **mandatory sequential approval chain**:
   - `Stock Controller` stock verification & atomic reservation (`Reserved`)
   - `Finance Manager` approval
   - `Managing Director` final release sign-off & automatic Digital Gate Pass issuance (`Issued`)
   - `Security Officer` QR-verified gate exit (`Exited` / `Released`)
4. **Equipment Returns, Installations & Custody Reconciliation**:
   - Field installation & activation close-out by `Technician`
   - Sequential returns: Initiation (`Requester` / `Technician`) → Physical Gate Verification (`Security Officer`) → Warehouse Intake Inspection & multi-bucket condition/location partitioning (`Stock Controller`)
   - Controlled discrepancy tracking & reconciliation (permanent equipment write-offs remain disabled until authorized by future corporate policy)
   - Automated overdue return alerts (`Finance Manager` and `Managing Director` receive completed-return and discrepancy notifications while never approving/confirming returns)
5. **Reporting, Management Intelligence & Exports**:
   - Interactive management dashboard with date/department filters and drilldowns
   - 7 parameterized server-side reporting datasets with real-time CSV, Excel (`.xlsx`), and corporate-branded PDF exports
6. **System Settings & External Notifications**:
   - Corporate branding, safe logo validation, report headers/footers, and timezone management
   - Real outbound Email (SMTP or HTTPS Email API) and Slack (Webhook or Bot API) notifications backed by a persistent `notification_deliveries` ledger, exponential retry backoff, and non-blocking failure handling
   - Guarded Administrator test-data cleanup preview and typed-confirmation execution

---

## 3. Production Hardening Controls
- **No Exposed Secrets**: `SUPABASE_SERVICE_ROLE_KEY`, SMTP passwords, Email API keys, and Slack tokens/webhooks remain exclusively in server-side `process.env`.
- **HTTP Security Headers**: `x-powered-by` disabled; `X-Content-Type-Options: nosniff`, `Referrer-Policy: strict-origin-when-cross-origin`, `X-DNS-Prefetch-Control: off`, and `Permissions-Policy` enforced on all responses.
- **Database Integrity & Least Privilege**: Strict PostgreSQL RLS, `SECURITY DEFINER` RPCs with role/context guards, append-only `audit_logs`, and `system_settings` write-protection triggers.
- **Export & Upload Safety**: Formula-injection neutralization across CSV and Excel exports; in-memory `.xlsx` parsing with row/size caps; strict raster-only logo validation blocking `svg`, `javascript:`, and unsafe hosts.
