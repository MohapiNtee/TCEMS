# TCEMS Backup, Restore & Disaster Recovery Procedures

Protecting T-Connect's custody records, serialized hardware inventory, digital gate pass history, and immutable audit logs requires routine PostgreSQL backups and verified restore procedures.

---

## 1. Automated & Manual Backups
1. **Supabase Managed Backups**:
   - Enable daily automated backups (and Point-in-Time Recovery if on a Supabase Pro/Enterprise plan) in **Supabase Dashboard → Database → Backups**.
2. **Pre-Migration / Pre-Cleanup Logical Snapshot**:
   Before applying any new SQL migration or executing test-data cleanup, capture a full logical backup:
   ```bash
   pg_dump "$SUPABASE_DB_URL" \
     --format=custom \
     --no-owner \
     --no-acl \
     --file="tcems_backup_$(date -u +%Y%m%dT%H%M%SZ).dump"
   ```
   Include both `public` and `auth` / `tcems_private` schemas when running full database backups.

---

## 2. Critical Tables Included in Backups
- Identity & Governance: `public.employees`, `public.departments`, `public.audit_logs`, `public.system_settings`
- Inventory Custody: `public.equipment_categories`, `public.equipment_types`, `public.equipment_items`, `public.stock_movements`
- Requests & Gate Passes: `public.equipment_requests`, `public.equipment_request_lines`, `public.equipment_request_allocations`, `public.digital_gate_passes`, `public.gate_pass_security_verifications`, `public.gate_pass_security_id_records`
- Returns & Field Commissioning: `public.equipment_installations`, `public.equipment_installation_items`, `public.equipment_returns`, `public.equipment_return_items`, `public.return_security_verifications`, `public.return_security_id_records`, `public.return_discrepancies`
- Notifications: `public.notifications`, `public.notification_deliveries`

---

## 3. Restore Verification Drill
1. Restore into a **staging** Supabase/PostgreSQL instance first — never overwrite production directly without verification:
   ```bash
   pg_restore --clean --if-exists --no-owner --no-acl -d "$STAGING_DB_URL" tcems_backup_<timestamp>.dump
   ```
2. Verify row counts across `employees`, `equipment_items`, `equipment_requests`, `digital_gate_passes`, `equipment_returns`, and `audit_logs`.
3. Verify `SELECT public.get_system_branding_phase5();` returns expected branding and timezone.
4. Confirm non-admin accounts and RLS checks pass using `supabase/tests/006_phase5_security_and_settings_tests.sql`.

---

## 4. Incident & Credential Rotation Procedure
If `SUPABASE_SERVICE_ROLE_KEY`, SMTP credentials, Email API keys, or Slack tokens are ever suspected of exposure:
1. Rotate the compromised key immediately in Supabase / SMTP provider / Slack App Console.
2. Update the server environment variable and restart the Node.js server (`npm start`).
3. Review **Audit Logs** and **System Settings → Delivery Ledger** for unexpected activity.
