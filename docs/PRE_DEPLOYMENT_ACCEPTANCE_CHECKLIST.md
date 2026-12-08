# TCEMS Pre-Deployment Acceptance Checklist

Complete and verify every item below before authorizing production launch.

---

## 1. Database & Migration Readiness
- [ ] All migrations `001` through `011` applied in sequence in Supabase SQL Editor.
- [ ] `supabase/tests/000_phase5_schema_preflight.sql` executed with 0 mismatches.
- [ ] `supabase/tests/004_returns_and_closeout_tests.sql` executed and rolled back with 0 errors.
- [ ] `supabase/tests/005_reporting_and_analytics_tests.sql` executed and rolled back with 0 errors.
- [ ] `supabase/tests/006_phase5_security_and_settings_tests.sql` executed and rolled back with 0 errors.
- [ ] Automated Supabase backups enabled and manual pre-launch snapshot recorded.

## 2. Environment & Secrets Security
- [ ] `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `VITE_SUPABASE_URL`, `VITE_SUPABASE_ANON_KEY`, `SUPABASE_SERVICE_ROLE_KEY`, and `APP_URL` set in production environment.
- [ ] `SUPABASE_SERVICE_ROLE_KEY`, SMTP password, Email API key, and Slack secrets verified absent from `VITE_*` client build variables.
- [ ] Supabase Auth **Redirect URLs** match production `APP_URL`.
- [ ] At least one active **Administrator** account provisioned and tested.

## 3. Corporate Branding & Notifications
- [ ] Company name, short name, contact details, timezone (`Africa/Maseru` or configured corporate zone), and PDF header/footer saved in **System Settings**.
- [ ] Email and/or Slack credentials verified via **Send Test Notification** and confirmed in **Delivery Ledger** (or explicitly acknowledged as intentionally unconfigured without blocking app operations).
- [ ] Overdue reminder cadence and notification event matrix reviewed with Finance & Operations.

## 4. End-to-End Business Workflow Sign-Off
- [ ] Department eligibility verified (`can_request_equipment = true`).
- [ ] Inventory intake + `.xlsx` bulk import validated.
- [ ] End-to-end request flow verified (`Requester` → `Stock Controller` → `Finance Manager` → `Managing Director` → Gate Pass PDF → `Security Officer` Exit).
- [ ] Field commissioning (`Technician` Installation) and return lifecycle (`Initiate` → `Security Entry` → `Stock Receipt` + multi-bucket condition/storage) verified.
- [ ] Reports Center CSV, Excel (`.xlsx`), and PDF exports verified cleanly formatted with zero clipped headers or formula issues.
- [ ] Production build (`npm run build`) and security checks verified cleanly.
