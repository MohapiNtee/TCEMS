# T-Connect Equipment Management System (TCEMS) — Supabase & First-Admin Setup

This guide explains how to connect **TCEMS Phase 1** to a Supabase PostgreSQL database, apply Row Level Security (RLS), and securely provision the very first **Administrator** account without exposing public admin registration or hardcoded credentials.

---

## 1. Create a Supabase Project & Configure Environment Variables

1. Create a free project at [supabase.com](https://supabase.com).
2. In **Project Settings → API**, copy:
   - **Project URL** (`SUPABASE_URL` & `VITE_SUPABASE_URL`)
   - **Publishable / Anon Key** (`SUPABASE_ANON_KEY` & `VITE_SUPABASE_ANON_KEY`)
   - **Service Role Key** (`SUPABASE_SERVICE_ROLE_KEY` — *optional during initial setup; server-side only, required to unlock privileged account-management operations*)
3. Set these variables in your environment (or AI Studio **Secrets** panel):
   ```env
   SUPABASE_URL="https://your-project-ref.supabase.co"
   SUPABASE_ANON_KEY="your-publishable-or-anon-key"
   VITE_SUPABASE_URL="https://your-project-ref.supabase.co"
   VITE_SUPABASE_ANON_KEY="your-publishable-or-anon-key"
   # Optional during initial setup (required for admin employee registration/editing/deactivation):
   SUPABASE_SERVICE_ROLE_KEY="your-service-role-key"
   APP_URL="http://localhost:3000"
   ```

---

## 2. Apply the PostgreSQL Schema & Row Level Security Migration

1. Open **SQL Editor** in your Supabase Dashboard (or run via Supabase CLI).
2. Paste and execute the contents of:
   `supabase/migrations/001_tcems_phase1_schema.sql`
3. This creates:
   - `public.departments` (with database-level constraint ensuring `can_request_equipment = true` for every department)
   - `public.employees` (linked 1:1 with `auth.users`, enforcing roles and `active` / `deactivated` status)
   - `public.audit_logs` (append-only, protected by an immutability trigger preventing updates or deletions)
   - Strict **Row Level Security (RLS)** policies and a privilege-escalation trigger blocking non-administrators from modifying their own role, department, or status.

---

## 3. Configure Password Reset Redirect URL

In **Supabase Dashboard → Authentication → URL Configuration**:
- Add your application URL (e.g., `http://localhost:3000` or your Cloud Run URL) to **Redirect URLs** so password recovery links return cleanly to TCEMS.

---

## 4. Securely Provision the First Administrator

Because TCEMS prohibits public administrator registration and hardcoded passwords, provision the first Administrator using **one** of these two secure methods:

### Option A: Interactive CLI Bootstrap (Recommended)
Run the server-side script from your terminal (requires `SUPABASE_SERVICE_ROLE_KEY`):
```bash
npx tsx scripts/create-first-admin.ts
```
The script verifies that zero administrators exist, prompts for the administrator's name, email, employee ID, and a strong password, creates the verified Auth user, inserts the `Administrator` record in `public.employees`, and writes the initial `EMPLOYEE_REGISTERED` audit log. Once one administrator exists, the bootstrap script permanently locks itself.

### Option B: Secure Supabase Dashboard + SQL Editor (No Service Role Key Required)
1. In **Authentication → Users**, click **Add User → Create New User** with the administrator's corporate email and a strong password (check **Auto Confirm User**). Copy the generated `User UID`.
2. In **SQL Editor**, run the single-use bootstrap helper (replacing the placeholders):
   ```sql
   SELECT tcems_private.bootstrap_first_administrator(
     'PASTE_AUTH_USER_UUID_HERE'::uuid,
     'TC-1001',
     'Initial Administrator',
     'Systems Administrator',
     'IT-SYS'
   );
   ```
   This helper automatically pulls the verified email from `auth.users`, inserts the active `Administrator` record into `public.employees`, triggers the initial `EMPLOYEE_REGISTERED` audit entry, and permanently locks once an Administrator exists.
3. Sign in on the TCEMS login page with that account. Once `SUPABASE_SERVICE_ROLE_KEY` is configured on the server, the Administrator can register additional employees, assign roles, manage departments, and activate or deactivate accounts directly from TCEMS.
