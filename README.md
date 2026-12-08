# T-Connect Equipment Management System (TCEMS)

Enterprise equipment lifecycle governance, custody tracking, sequential approvals, field commissioning, returns reconciliation, management intelligence, and security auditing built with **React**, **TypeScript**, **Tailwind CSS**, **Express**, and **Supabase (PostgreSQL + Auth + Row Level Security)**.

---

## Key Capabilities
- **Identity, RBAC & Department Governance**: 7 corporate roles (`Administrator`, `Requester`, `Technician`, `Stock Controller`, `Finance Manager`, `Managing Director`, `Security Officer`), universal departmental equipment request eligibility, immediate deactivation enforcement, and immutable security audit logs.
- **Inventory & Digital Equipment Passports**: Serialized (`KIT` / `UT` / `Router`) and quantity-batch warehouse stock, full lifecycle movement history, and validated `.csv`/`.xlsx` bulk imports.
- **Sequential Request & Release Governance**: Multi-line requests requiring Stock Controller reservation, Finance Manager approval, Managing Director sign-off, automatic **Digital Gate Pass** issuance, and Security Officer QR-verified exit release.
- **Field Commissioning & Sequential Returns**: Technician installation/activation close-out, Security Officer incoming verification, Stock Controller multi-bucket inspection (`Available` / `Under Maintenance` / `Faulty`), discrepancy reconciliation, and automated overdue return tracking.
- **Management Dashboard, Reports & Exports**: Interactive analytics with date/department filters, 7 reporting views, and formatted CSV, Excel (`.xlsx`), and corporate-branded PDF exports.
- **System Settings & Real Notifications**: Dynamic corporate branding, timezone configuration (`Africa/Maseru` default), real Email (SMTP / HTTPS API) & Slack (Webhook / Bot API) notifications with delivery ledger and retries, plus guarded pre-launch test-data cleanup.

---

## Documentation
- [`docs/SUPABASE_SETUP.md`](docs/SUPABASE_SETUP.md) — Initial Supabase setup & first Administrator provisioning
- [`docs/PRODUCTION_READINESS.md`](docs/PRODUCTION_READINESS.md) — Architecture and production readiness overview
- [`docs/DEPLOYMENT_GUIDE.md`](docs/DEPLOYMENT_GUIDE.md) — Ordered migrations (`001`–`009`), verification tests, and startup
- [`docs/BACKUP_AND_RESTORE.md`](docs/BACKUP_AND_RESTORE.md) — Database backup, restore drills, and key rotation
- [`docs/ADMIN_ONBOARDING_GUIDE.md`](docs/ADMIN_ONBOARDING_GUIDE.md) — Administrator setup, branding, and notifications
- [`docs/EMPLOYEE_USER_GUIDE.md`](docs/EMPLOYEE_USER_GUIDE.md) — End-user guide across all operational workflows
- [`docs/ROLE_PERMISSION_MATRIX.md`](docs/ROLE_PERMISSION_MATRIX.md) — Role-by-role permissions reference
- [`docs/TEST_DATA_CLEANUP_RUNBOOK.md`](docs/TEST_DATA_CLEANUP_RUNBOOK.md) — Guarded pre-launch test fixture cleanup
- [`docs/PRE_DEPLOYMENT_ACCEPTANCE_CHECKLIST.md`](docs/PRE_DEPLOYMENT_ACCEPTANCE_CHECKLIST.md) — Go-live verification checklist

---

## Quick Start
```bash
npm install
npx tsx scripts/create-first-admin.ts
npm run build
npm start
```
For local development, run `npm run dev` (Express + Vite middleware on port `3000`).
