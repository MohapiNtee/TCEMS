# TCEMS Deployment Guide

Follow this sequence to deploy **T-Connect Equipment Management System (TCEMS)** to staging or production.

---

## 1. Prerequisites
- Node.js 20+ (or Bun runtime)
- Dedicated Supabase project (PostgreSQL + Auth enabled)
- Optional corporate Email SMTP / HTTPS Email API credentials and Slack Webhook / Bot Token

---

## 2. Environment Variables
Configure the following variables on the server runtime (see `.env.example`):

### Required
- `SUPABASE_URL`: Supabase project URL
- `SUPABASE_ANON_KEY`: Supabase publishable/anon key
- `VITE_SUPABASE_URL`: Same Supabase project URL for client initialization
- `VITE_SUPABASE_ANON_KEY`: Same Supabase publishable/anon key
- `APP_URL`: Public URL of the deployed TCEMS application (e.g., `https://tcems.t-connect.co.ls`)

### Required for Privileged Admin Operations & Background Retries
- `SUPABASE_SERVICE_ROLE_KEY`: Server-side only; never expose with `VITE_`

### Optional External Notifications (Server-Side Only)
If omitted, TCEMS continues operating normally with in-app notifications and records `not_configured` in the delivery ledger:
- **Email via SMTP**: `TCEMS_SMTP_HOST`, `TCEMS_SMTP_PORT` (`587`), `TCEMS_SMTP_SECURE` (`false`/`true`), `TCEMS_SMTP_USER`, `TCEMS_SMTP_PASS`, `TCEMS_SMTP_FROM`
- **Email via HTTPS API**: `TCEMS_EMAIL_API_KEY`, `TCEMS_EMAIL_API_URL`, `TCEMS_SMTP_FROM`
- **Slack**: `TCEMS_SLACK_WEBHOOK_URL` (`https://hooks.slack.com/services/...`) **or** `TCEMS_SLACK_BOT_TOKEN` + `TCEMS_SLACK_CHANNEL_ID`

---

## 3. Apply Database Migrations (`001` → `011`)
Execute migrations strictly in order inside **Supabase Dashboard → SQL Editor** (or via `supabase db push` if linked to Supabase CLI):

1. `supabase/migrations/001_tcems_phase1_schema.sql`
2. `supabase/migrations/002_department_lifecycle.sql`
3. `supabase/migrations/003_inventory_management.sql`
4. `supabase/migrations/004_equipment_requests_and_gate_pass.sql`
5. `supabase/migrations/005_equipment_returns_and_closeout.sql`
6. `supabase/migrations/006_fix_gate_exit_custody.sql`
7. `supabase/migrations/007_reporting_and_analytics.sql`
8. `supabase/migrations/008_reporting_corrections.sql`
9. `supabase/migrations/009_phase5_notifications_settings_hardening.sql`
10. `supabase/migrations/010_phase5_settings_and_cleanup_alignment.sql`
11. `supabase/migrations/011_phase5_schema_reconciliation.sql`

> Each migration is additive and preserves existing employee, department, inventory, request, gate pass, return, installation, and audit records.

---

## 4. Run Non-Destructive Database Verification Tests
Before opening the environment to employees, run the schema preflight check and SQL verification suites in Supabase SQL Editor. All test scripts wrap fixtures in `BEGIN; ... ROLLBACK;` so no test data persists:
- `supabase/tests/000_phase5_schema_preflight.sql` (read-only Phase 5 schema, constraint, privilege, and RPC check)
- `supabase/tests/004_returns_and_closeout_tests.sql`
- `supabase/tests/005_reporting_and_analytics_tests.sql`
- `supabase/tests/006_phase5_security_and_settings_tests.sql`

---

## 5. Configure Auth Redirects & First Administrator
1. In **Supabase Dashboard → Authentication → URL Configuration**, add your production `APP_URL` and password-reset callback URL to **Redirect URLs**.
2. Provision the first `Administrator` using either:
   - CLI script: `npx tsx scripts/create-first-admin.ts`
   - Or Supabase Dashboard + `SELECT tcems_private.bootstrap_first_administrator(...)` (see `docs/SUPABASE_SETUP.md`).

---

## 6. Build & Start Production Server
```bash
npm install
npm run build
NODE_ENV=production npm start
```
Verify `/api/health` returns `status: "ok"` and confirm Administrators can sign in and access **System Settings**.
