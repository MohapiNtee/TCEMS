# TCEMS Phase 6B — Scheduled overdue reminders

## Scope and decisions

- Reuses Phase 3's released-outstanding quantity and temporary installed-equipment rules. A completed permanent installation is not overdue. Due dates are compared with the current calendar date in `system_settings.system_timezone` (normally Africa/Maseru).
- Reminder cycles notify the active requester and Stock Controllers. One management escalation per request revision and due date notifies active Finance Managers and Managing Directors after the configured threshold. Reminders repeat at the configured frequency; management escalation is not a return approval.
- An advisory transaction lock serializes scheduled and manual runs across processes. State, notification inserts, immutable audit entries and external outbox rows are committed together. External delivery uses Phase 6A's exclusive claims. The scheduler does not impersonate an employee. The legacy manual RPC remains authenticated and uses the same state. Page loads no longer trigger notification writes.
- Existing alert timestamps seed reminder state. Management may receive a new escalation when the configured threshold has been reached, even if a previous version already sent a management alert. Disabled channels are not queued; skipped cycles are not replayed when a channel is re-enabled. No new notifications are generated while reminders are disabled. Before sending a scheduled external message, the worker checks current settings, request eligibility and active email recipient/role. Provider delivery cannot be guaranteed exactly once and an in-flight send cannot be cancelled atomically with a later return.
- Scheduler is **opt-in**, server-only, one tick at startup and every 60 seconds while the deployment is running. No user login is required. A stopped/sleeping host cannot run it; run on a continuously available server. No automatic catch-up flood: one overdue cycle per eligible request per run. Outbox retries require the existing Phase 6A worker and credentials. Slack is the configured shared corporate channel, not a private message per role; review membership before enabling.

## Install and test (test database first)

1. Back up the database, keep the Phase 6A Git branch, stop older TCEMS server instances (especially Google AI Studio previews) before applying the migration. Avoid running the old notification implementation against the new queue. Keep external integration credentials unconfigured during verification.
2. Copy patch files into the project. Run `npm.cmd run lint` and `npm.cmd run build`.
3. Apply migration `013_overdue_scheduler.sql` in SQL Editor after 012. It adds two private RLS-protected tables and replaces the legacy overdue sync RPC; no equipment records are deleted. The migration is transactional. Do not apply migrations 001–012 again.
4. Execute `008_overdue_scheduler_tests.sql` in SQL Editor. This is the complete Phase 3 lifecycle fixture suite extended with scheduler-specific assertions, wrapped in BEGIN/ROLLBACK. Verify successful execution, not simply a displayed test notice. The fixture changes scheduler settings and creates synthetic notification queue entries inside the transaction; nothing is intended to persist. Test on an isolated database rather than real company records.
5. Run existing Phase 5 and Phase 6A regression tests as appropriate before deployment. Do not merge or deploy without checking live results.
6. On the approved always-on deployment, set `TCEMS_OVERDUE_SCHEDULER_ENABLED=true` as a server environment variable and configure the existing server-side Supabase secret. Restart the server. Do not put a secret into Git or a client-side `VITE_` variable. Verify the following query in SQL Editor after startup and again after at least one tick:

```sql
SELECT last_success_at, last_cycle_count, enabled_at_last_run, last_run_source,
       clock_timestamp() - last_success_at AS age
FROM tcems_private.overdue_scheduler_health WHERE id=1;
```

A recent timestamp with `last_run_source='scheduled'` proves successful scheduling, not external delivery. Investigate stale timestamps, server logs and delivery ledger. Settings may be disabled while ticks still succeed. Set the flag to false and restart to stop automatic ticks. Manual sync remains available and respects the reminder master setting. Disable reminders in System Settings if all reminder production must stop.

## Separate concurrent-session acceptance test

Use an isolated database only, and hold the scheduler lock in SQL Editor session A:

```sql
BEGIN;
SELECT pg_advisory_xact_lock(672431,13001);
-- keep this transaction open via a persistent database client (not a pooled SQL Editor request)
```

In independent session B:

```sql
BEGIN;
SET LOCAL ROLE service_role;
SELECT public.run_overdue_scheduler_phase6(); -- returns 0 while A owns lock
ROLLBACK;
```

Then `ROLLBACK` in session A. Repeat B without the held lock in a controlled fixture database to confirm the scheduler can run; rollback unless intentionally testing persisted results. This tests scheduler serialization, not the separate Phase 6A simultaneous external delivery claim test. Real external delivery, actual hosting uptime, and multi-session checks remain production acceptance requirements.
