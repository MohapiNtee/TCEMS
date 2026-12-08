# TCEMS Test Data Cleanup Runbook (Administrator Only)

TCEMS **never** automatically deletes employees, inventory, requests, gate passes, returns, installations, or audit history during upgrades or deployments. When transitioning a staging database to clean production records, an **Administrator** may explicitly execute a controlled pre-launch cleanup.

---

## 1. What Cleanup Removes vs. Preserves

### Removed (Operational & Test Fixtures)
- Non-Administrator employee profiles (and corresponding Auth accounts when `SUPABASE_SERVICE_ROLE_KEY` is configured)
- All `equipment_items` and `stock_movements`
- All `equipment_requests`, `equipment_request_lines`, `equipment_request_allocations`, and `digital_gate_passes`
- All `equipment_installations`, `equipment_returns`, `return_discrepancies`, and security verification records
- All `notifications` and `notification_deliveries`

### Strictly Preserved
- **All active Administrator accounts**
- **All Departments** (with `can_request_equipment = true`)
- **All `system_settings`** (corporate branding, timezone, notification preferences)
- **Complete `audit_logs` ledger** (plus an immutable `TEST_DATA_CLEANUP_EXECUTED` record recording who cleared test records and exact row counts)

---

## 2. Recommended Cleanup Procedure (UI Console)
1. **Take a full database backup first** (`docs/BACKUP_AND_RESTORE.md`).
2. Sign in as an active **Administrator** and open **System Settings → Data Readiness & Cleanup**.
3. Review the **Dry-Run Preview** table showing exact counts of records to be removed vs. preserved.
4. Click **Run Controlled Cleanup**, review the confirmation modal summary, type the exact required confirmation phrase:
   `DELETE_TEST_DATA_CONFIRMED`
5. Confirm execution and verify the success summary and new entry in **Audit Logs**.

---

## 3. Cleanup Guardrails
- Only an active **Administrator** can preview or execute cleanup.
- The backend and PostgreSQL RPC (`public.admin_execute_test_data_cleanup_phase5`) both validate the exact confirmation phrase `DELETE_TEST_DATA_CONFIRMED` and fail closed if mismatched.
- Cleanup is intended solely for pre-production test-fixture clearing — **never** run cleanup on a live production environment with real customer/equipment custody records.
