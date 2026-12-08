-- ============================================================================
-- T-Connect Equipment Management System (TCEMS)
-- Incremental Migration 011: Phase 5 Comprehensive Schema Reconciliation
-- ============================================================================
-- Purpose:
--   Idempotently reconciles live PostgreSQL schemas for Phase 5 against the
--   frontend, backend, RPC contracts, and verification suite without altering
--   migrations 001 through 010 or any existing operational data.
--
-- Reconciles:
--   1. public.audit_action_type enum values for Phase 5 governance & tests.
--   2. public.notification_deliveries columns (record_ref, title, summary,
--      plus canonical 009 columns), NOT NULL/DEFAULT alignment, safe backfill
--      from legacy request_ref/subject columns, CHECK constraints, and indexes.
--   3. public.system_settings columns (company_short_name, company_website,
--      overdue_reminder_frequency_hours, overdue_escalation_days,
--      updated_by_email), date_format constraint supporting 'MMM D, YYYY'
--      alongside 'YYYY-MM-DD', 'DD/MM/YYYY', and 'MM/DD/YYYY', and structured
--      {in_app, email, slack} notification_event_preferences normalization.
--   4. Trigger functions & bindings (enforce_system_settings_write_guard,
--      enforce_notification_write_guard, audit_event_category, URL validators).
--   5. Public Phase 5 RPC signatures & contracts (p_updates on
--      update_system_settings_phase5, branding, settings, cleanup preview/exec).
--   6. Least-privilege RLS policies and explicit REVOKE/GRANT privileges.
--
-- Safe to re-run repeatedly; preserves all existing records and audit logs.
-- ============================================================================

-- 1. Safely ensure all Phase 5 audit_action_type enum values exist (top-level)
ALTER TYPE public.audit_action_type ADD VALUE IF NOT EXISTS 'SYSTEM_SETTINGS_UPDATED';
ALTER TYPE public.audit_action_type ADD VALUE IF NOT EXISTS 'NOTIFICATION_TEST_SENT';
ALTER TYPE public.audit_action_type ADD VALUE IF NOT EXISTS 'NOTIFICATION_DELIVERY_RETRIED';
ALTER TYPE public.audit_action_type ADD VALUE IF NOT EXISTS 'AUTHORIZED_TEST_DATA_CLEANUP';

-- 2. Reconcile public.system_settings schema, constraints, and defaults
CREATE TABLE IF NOT EXISTS public.system_settings (
  id integer PRIMARY KEY DEFAULT 1 CHECK (id = 1),
  company_name text NOT NULL DEFAULT 'T-Connect Equipment Management System',
  company_short_name text NOT NULL DEFAULT 'T-Connect (TCEMS)',
  company_tagline text NOT NULL DEFAULT 'Equipment Management System',
  company_logo_url text NOT NULL DEFAULT '',
  company_email text NOT NULL DEFAULT 'operations@t-connect.co.ls',
  company_phone text NOT NULL DEFAULT '+266 2200 0000',
  company_address text NOT NULL DEFAULT 'Maseru, Lesotho',
  company_website text NOT NULL DEFAULT '',
  document_header_subtitle text NOT NULL DEFAULT 'Corporate Equipment Governance & Custody Register',
  document_footer_text text NOT NULL DEFAULT 'T-Connect Equipment Management System · Official Operational Record · Confidential',
  include_logo_in_documents boolean NOT NULL DEFAULT false,
  system_timezone text NOT NULL DEFAULT 'Africa/Maseru',
  date_format text NOT NULL DEFAULT 'YYYY-MM-DD',
  email_notifications_enabled boolean NOT NULL DEFAULT true,
  slack_notifications_enabled boolean NOT NULL DEFAULT true,
  notification_event_preferences jsonb NOT NULL DEFAULT '{}'::jsonb,
  overdue_reminder_enabled boolean NOT NULL DEFAULT true,
  overdue_reminder_interval_hours integer NOT NULL DEFAULT 24,
  overdue_reminder_frequency_hours integer NOT NULL DEFAULT 24,
  overdue_escalation_days integer NOT NULL DEFAULT 7,
  overdue_due_soon_days integer NOT NULL DEFAULT 3,
  updated_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  updated_by_name text NOT NULL DEFAULT 'System Seed',
  updated_by_email text NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.system_settings
  ADD COLUMN IF NOT EXISTS company_short_name text NOT NULL DEFAULT 'T-Connect (TCEMS)',
  ADD COLUMN IF NOT EXISTS company_tagline text NOT NULL DEFAULT 'Equipment Management System',
  ADD COLUMN IF NOT EXISTS company_logo_url text NOT NULL DEFAULT '',
  ADD COLUMN IF NOT EXISTS company_email text NOT NULL DEFAULT 'operations@t-connect.co.ls',
  ADD COLUMN IF NOT EXISTS company_phone text NOT NULL DEFAULT '+266 2200 0000',
  ADD COLUMN IF NOT EXISTS company_address text NOT NULL DEFAULT 'Maseru, Lesotho',
  ADD COLUMN IF NOT EXISTS company_website text NOT NULL DEFAULT '',
  ADD COLUMN IF NOT EXISTS document_header_subtitle text NOT NULL DEFAULT 'Corporate Equipment Governance & Custody Register',
  ADD COLUMN IF NOT EXISTS document_footer_text text NOT NULL DEFAULT 'T-Connect Equipment Management System · Official Operational Record · Confidential',
  ADD COLUMN IF NOT EXISTS include_logo_in_documents boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS system_timezone text NOT NULL DEFAULT 'Africa/Maseru',
  ADD COLUMN IF NOT EXISTS date_format text NOT NULL DEFAULT 'YYYY-MM-DD',
  ADD COLUMN IF NOT EXISTS email_notifications_enabled boolean NOT NULL DEFAULT true,
  ADD COLUMN IF NOT EXISTS slack_notifications_enabled boolean NOT NULL DEFAULT true,
  ADD COLUMN IF NOT EXISTS notification_event_preferences jsonb NOT NULL DEFAULT '{}'::jsonb,
  ADD COLUMN IF NOT EXISTS overdue_reminder_enabled boolean NOT NULL DEFAULT true,
  ADD COLUMN IF NOT EXISTS overdue_reminder_interval_hours integer NOT NULL DEFAULT 24,
  ADD COLUMN IF NOT EXISTS overdue_reminder_frequency_hours integer NOT NULL DEFAULT 24,
  ADD COLUMN IF NOT EXISTS overdue_escalation_days integer NOT NULL DEFAULT 7,
  ADD COLUMN IF NOT EXISTS overdue_due_soon_days integer NOT NULL DEFAULT 3,
  ADD COLUMN IF NOT EXISTS updated_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS updated_by_name text NOT NULL DEFAULT 'System Seed',
  ADD COLUMN IF NOT EXISTS updated_by_email text NOT NULL DEFAULT '',
  ADD COLUMN IF NOT EXISTS created_at timestamptz NOT NULL DEFAULT now(),
  ADD COLUMN IF NOT EXISTS updated_at timestamptz NOT NULL DEFAULT now();

ALTER TABLE public.system_settings
  ALTER COLUMN notification_event_preferences SET DEFAULT '{
    "REQUEST_SUBMITTED": {"in_app": true, "email": true, "slack": true},
    "STOCK_VERIFIED": {"in_app": true, "email": true, "slack": true},
    "FINANCE_APPROVED": {"in_app": true, "email": true, "slack": true},
    "MD_APPROVED_GATE_PASS": {"in_app": true, "email": true, "slack": true},
    "REQUEST_REJECTED": {"in_app": true, "email": true, "slack": true},
    "REQUEST_CANCELLED": {"in_app": true, "email": true, "slack": true},
    "EQUIPMENT_RELEASED": {"in_app": true, "email": true, "slack": true},
    "ALTERNATE_APPROVER_REQUIRED": {"in_app": true, "email": true, "slack": true},
    "RETURN_INITIATED": {"in_app": true, "email": true, "slack": true},
    "RETURN_CANCELLED": {"in_app": true, "email": true, "slack": true},
    "RETURN_SECURITY_VERIFIED": {"in_app": true, "email": true, "slack": true},
    "RETURN_COMPLETED": {"in_app": true, "email": true, "slack": true},
    "RETURN_DISCREPANCY": {"in_app": true, "email": true, "slack": true},
    "RETURN_DISCREPANCY_RESOLVED": {"in_app": true, "email": true, "slack": true},
    "EQUIPMENT_INSTALLED": {"in_app": true, "email": true, "slack": true},
    "EQUIPMENT_ACTIVATED": {"in_app": true, "email": true, "slack": true},
    "RETURN_OVERDUE": {"in_app": true, "email": true, "slack": true}
  }'::jsonb;

-- Reconcile date_format & numeric range CHECK constraints dynamically and idempotently
DO $$
DECLARE
  v_con record;
BEGIN
  FOR v_con IN
    SELECT conname
    FROM pg_constraint
    WHERE conrelid = 'public.system_settings'::regclass
      AND contype = 'c'
      AND pg_get_constraintdef(oid) ILIKE '%date_format%'
  LOOP
    EXECUTE format('ALTER TABLE public.system_settings DROP CONSTRAINT IF EXISTS %I', v_con.conname);
  END LOOP;

  ALTER TABLE public.system_settings
    ADD CONSTRAINT system_settings_date_format_check
    CHECK (date_format IN ('YYYY-MM-DD', 'DD/MM/YYYY', 'MM/DD/YYYY', 'MMM D, YYYY'));

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.system_settings'::regclass
      AND contype = 'c'
      AND pg_get_constraintdef(oid) ILIKE '%overdue_reminder_frequency_hours%'
  ) THEN
    ALTER TABLE public.system_settings
      ADD CONSTRAINT system_settings_overdue_reminder_frequency_hours_check
      CHECK (overdue_reminder_frequency_hours BETWEEN 1 AND 720);
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.system_settings'::regclass
      AND contype = 'c'
      AND pg_get_constraintdef(oid) ILIKE '%overdue_reminder_interval_hours%'
  ) THEN
    ALTER TABLE public.system_settings
      ADD CONSTRAINT system_settings_overdue_reminder_interval_hours_check
      CHECK (overdue_reminder_interval_hours BETWEEN 1 AND 720);
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.system_settings'::regclass
      AND contype = 'c'
      AND pg_get_constraintdef(oid) ILIKE '%overdue_escalation_days%'
  ) THEN
    ALTER TABLE public.system_settings
      ADD CONSTRAINT system_settings_overdue_escalation_days_check
      CHECK (overdue_escalation_days BETWEEN 1 AND 90);
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.system_settings'::regclass
      AND contype = 'c'
      AND pg_get_constraintdef(oid) ILIKE '%overdue_due_soon_days%'
  ) THEN
    ALTER TABLE public.system_settings
      ADD CONSTRAINT system_settings_overdue_due_soon_days_check
      CHECK (overdue_due_soon_days BETWEEN 0 AND 30);
  END IF;
END $$;

-- 3. Reconcile public.notification_deliveries schema, backfill, constraints, and indexes
CREATE TABLE IF NOT EXISTS public.notification_deliveries (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  dedupe_key text NOT NULL UNIQUE,
  notification_id uuid REFERENCES public.notifications(id) ON DELETE SET NULL,
  event_type text NOT NULL,
  channel text NOT NULL,
  request_id uuid REFERENCES public.equipment_requests(id) ON DELETE SET NULL,
  request_ref text,
  record_ref text NOT NULL DEFAULT '',
  gate_pass_number text,
  recipient_summary text NOT NULL DEFAULT '',
  subject text NOT NULL DEFAULT '',
  title text NOT NULL DEFAULT '',
  summary text NOT NULL DEFAULT '',
  payload jsonb NOT NULL DEFAULT '{}'::jsonb,
  status text NOT NULL DEFAULT 'pending',
  attempts integer NOT NULL DEFAULT 0,
  max_attempts integer NOT NULL DEFAULT 4,
  last_attempt_at timestamptz,
  next_retry_at timestamptz,
  delivered_at timestamptz,
  last_error text,
  provider_message_id text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.notification_deliveries
  ADD COLUMN IF NOT EXISTS notification_id uuid REFERENCES public.notifications(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS request_id uuid REFERENCES public.equipment_requests(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS request_ref text,
  ADD COLUMN IF NOT EXISTS record_ref text NOT NULL DEFAULT '',
  ADD COLUMN IF NOT EXISTS gate_pass_number text,
  ADD COLUMN IF NOT EXISTS recipient_summary text NOT NULL DEFAULT '',
  ADD COLUMN IF NOT EXISTS subject text NOT NULL DEFAULT '',
  ADD COLUMN IF NOT EXISTS title text NOT NULL DEFAULT '',
  ADD COLUMN IF NOT EXISTS summary text NOT NULL DEFAULT '',
  ADD COLUMN IF NOT EXISTS payload jsonb NOT NULL DEFAULT '{}'::jsonb,
  ADD COLUMN IF NOT EXISTS status text NOT NULL DEFAULT 'pending',
  ADD COLUMN IF NOT EXISTS attempts integer NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS max_attempts integer NOT NULL DEFAULT 4,
  ADD COLUMN IF NOT EXISTS last_attempt_at timestamptz,
  ADD COLUMN IF NOT EXISTS next_retry_at timestamptz,
  ADD COLUMN IF NOT EXISTS delivered_at timestamptz,
  ADD COLUMN IF NOT EXISTS last_error text,
  ADD COLUMN IF NOT EXISTS provider_message_id text,
  ADD COLUMN IF NOT EXISTS created_at timestamptz NOT NULL DEFAULT now(),
  ADD COLUMN IF NOT EXISTS updated_at timestamptz NOT NULL DEFAULT now();

-- Safe idempotent backfill between legacy (request_ref/subject) and canonical (record_ref/title/summary) columns
UPDATE public.notification_deliveries
SET record_ref = COALESCE(NULLIF(record_ref, ''), NULLIF(request_ref, ''), ''),
    request_ref = COALESCE(NULLIF(request_ref, ''), NULLIF(record_ref, '')),
    title = COALESCE(NULLIF(title, ''), NULLIF(subject, ''), ''),
    subject = COALESCE(NULLIF(subject, ''), NULLIF(title, ''), ''),
    summary = COALESCE(summary, ''),
    recipient_summary = COALESCE(recipient_summary, ''),
    payload = COALESCE(payload, '{}'::jsonb),
    attempts = COALESCE(attempts, 0),
    max_attempts = COALESCE(max_attempts, 4)
WHERE record_ref IS NULL
   OR record_ref = ''
   OR (request_ref IS NULL AND NULLIF(record_ref, '') IS NOT NULL)
   OR title IS NULL
   OR title = ''
   OR subject IS NULL
   OR (subject = '' AND NULLIF(title, '') IS NOT NULL)
   OR summary IS NULL
   OR recipient_summary IS NULL
   OR payload IS NULL
   OR attempts IS NULL
   OR max_attempts IS NULL;

ALTER TABLE public.notification_deliveries
  ALTER COLUMN record_ref SET DEFAULT '',
  ALTER COLUMN record_ref SET NOT NULL,
  ALTER COLUMN title SET DEFAULT '',
  ALTER COLUMN title SET NOT NULL,
  ALTER COLUMN summary SET DEFAULT '',
  ALTER COLUMN summary SET NOT NULL,
  ALTER COLUMN subject SET DEFAULT '',
  ALTER COLUMN subject SET NOT NULL,
  ALTER COLUMN recipient_summary SET DEFAULT '',
  ALTER COLUMN recipient_summary SET NOT NULL,
  ALTER COLUMN payload SET DEFAULT '{}'::jsonb,
  ALTER COLUMN payload SET NOT NULL,
  ALTER COLUMN status SET DEFAULT 'pending',
  ALTER COLUMN status SET NOT NULL,
  ALTER COLUMN attempts SET DEFAULT 0,
  ALTER COLUMN attempts SET NOT NULL,
  ALTER COLUMN max_attempts SET DEFAULT 4,
  ALTER COLUMN max_attempts SET NOT NULL;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.notification_deliveries'::regclass
      AND contype = 'u'
      AND pg_get_constraintdef(oid) ILIKE '%dedupe_key%'
  ) THEN
    ALTER TABLE public.notification_deliveries
      ADD CONSTRAINT notification_deliveries_dedupe_key_key UNIQUE (dedupe_key);
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.notification_deliveries'::regclass
      AND contype = 'c'
      AND pg_get_constraintdef(oid) ILIKE '%channel%'
  ) THEN
    ALTER TABLE public.notification_deliveries
      ADD CONSTRAINT notification_deliveries_channel_check
      CHECK (channel IN ('email', 'slack'));
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.notification_deliveries'::regclass
      AND contype = 'c'
      AND pg_get_constraintdef(oid) ILIKE '%status%'
  ) THEN
    ALTER TABLE public.notification_deliveries
      ADD CONSTRAINT notification_deliveries_status_check
      CHECK (status IN ('pending', 'retrying', 'delivered', 'failed', 'not_configured', 'skipped_disabled'));
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.notification_deliveries'::regclass
      AND contype = 'c'
      AND pg_get_constraintdef(oid) ILIKE '%attempts >= 0%'
  ) THEN
    ALTER TABLE public.notification_deliveries
      ADD CONSTRAINT notification_deliveries_attempts_check
      CHECK (attempts >= 0);
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.notification_deliveries'::regclass
      AND contype = 'c'
      AND pg_get_constraintdef(oid) ILIKE '%max_attempts%'
  ) THEN
    ALTER TABLE public.notification_deliveries
      ADD CONSTRAINT notification_deliveries_max_attempts_check
      CHECK (max_attempts BETWEEN 1 AND 10);
  END IF;
END $$;

CREATE INDEX IF NOT EXISTS idx_notification_deliveries_status_retry
  ON public.notification_deliveries(status, next_retry_at)
  WHERE status IN ('pending', 'retrying', 'failed');

CREATE INDEX IF NOT EXISTS idx_notification_deliveries_created_at
  ON public.notification_deliveries(created_at DESC);

CREATE INDEX IF NOT EXISTS idx_notification_deliveries_event_channel
  ON public.notification_deliveries(event_type, channel, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_notification_deliveries_record_ref
  ON public.notification_deliveries(record_ref, created_at DESC);

-- 4. Reconcile Private Validation, Write-Guard & Audit Categorization Helpers
CREATE OR REPLACE FUNCTION tcems_private.is_safe_logo_url(p_url text)
RETURNS boolean
LANGUAGE sql
IMMUTABLE
SET search_path = tcems_private, public
AS $$
  SELECT CASE
    WHEN p_url IS NULL OR trim(p_url) = '' THEN true
    WHEN length(p_url) > 262144 THEN false
    WHEN lower(trim(p_url)) ~ '^https://[a-z0-9._~:/?#\[\]@!$&''()*+,;=%-]+$' THEN true
    WHEN lower(trim(p_url)) ~ '^/assets/[a-z0-9._/-]+$' THEN true
    WHEN trim(p_url) ~ '^data:image/(png|jpeg|jpg|webp);base64,[A-Za-z0-9+/=]+$' THEN true
    ELSE false
  END;
$$;

CREATE OR REPLACE FUNCTION tcems_private.is_safe_website_url(p_url text)
RETURNS boolean
LANGUAGE sql
IMMUTABLE
SET search_path = tcems_private, public
AS $$
  SELECT CASE
    WHEN p_url IS NULL OR trim(p_url) = '' THEN true
    WHEN length(p_url) > 2048 THEN false
    WHEN lower(trim(p_url)) ~ '^https?://[a-z0-9._~:/?#\[\]@!$&''()*+,;=%-]+$' THEN true
    ELSE false
  END;
$$;

CREATE OR REPLACE FUNCTION tcems_private.enforce_system_settings_write_guard()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = tcems_private, public
AS $$
BEGIN
  IF NULLIF(current_setting('tcems.settings_rpc_active', true), '') IS DISTINCT FROM 'true'
     AND NULLIF(auth.role(), '') IS DISTINCT FROM 'service_role' THEN
    RAISE EXCEPTION 'Direct writes to system_settings are prohibited. Use update_system_settings_phase5 RPC.';
  END IF;

  IF TG_OP = 'DELETE' THEN
    IF OLD.id = 1 THEN
      RAISE EXCEPTION 'Direct writes to system_settings are prohibited. Singleton system_settings record cannot be deleted.';
    END IF;
    RETURN OLD;
  END IF;

  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION tcems_private.enforce_notification_write_guard()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_rpc_name text;
BEGIN
  SELECT rpc_name INTO v_rpc_name
  FROM tcems_private.workflow_tx_context
  WHERE pid = pg_backend_pid() AND xid = txid_current();

  IF v_rpc_name IS NOT NULL THEN
    IF TG_OP = 'DELETE' THEN
      RETURN OLD;
    END IF;
    RETURN NEW;
  END IF;

  IF TG_OP = 'UPDATE'
     AND auth.uid() IS NOT NULL
     AND tcems_private.is_active_employee()
     AND OLD.recipient_id = auth.uid()
     AND NEW.id IS NOT DISTINCT FROM OLD.id
     AND NEW.recipient_id IS NOT DISTINCT FROM OLD.recipient_id
     AND NEW.type IS NOT DISTINCT FROM OLD.type
     AND NEW.title IS NOT DISTINCT FROM OLD.title
     AND NEW.message IS NOT DISTINCT FROM OLD.message
     AND NEW.request_id IS NOT DISTINCT FROM OLD.request_id
     AND NEW.gate_pass_id IS NOT DISTINCT FROM OLD.gate_pass_id
     AND NEW.created_at IS NOT DISTINCT FROM OLD.created_at THEN
    IF NEW.is_read = true AND OLD.is_read = false THEN
      NEW.read_at := COALESCE(NEW.read_at, now());
    ELSIF NEW.is_read = false THEN
      NEW.read_at := NULL;
    END IF;
    RETURN NEW;
  END IF;

  RAISE EXCEPTION 'Direct notification mutations are prohibited.';
END;
$$;

CREATE OR REPLACE FUNCTION tcems_private.audit_event_category(p_action text)
RETURNS text
LANGUAGE sql
IMMUTABLE
SET search_path = tcems_private, public
AS $$
  SELECT CASE
    WHEN p_action IN (
      'EMPLOYEE_REGISTERED', 'ROLE_CHANGED', 'DEPARTMENT_CHANGED',
      'ACCOUNT_ACTIVATED', 'ACCOUNT_DEACTIVATED', 'PROFILE_UPDATED'
    ) THEN 'Identity & Roles'
    WHEN p_action IN (
      'DEPARTMENT_CREATED', 'DEPARTMENT_UPDATED',
      'DEPARTMENT_DEACTIVATED', 'DEPARTMENT_REACTIVATED'
    ) THEN 'Departments'
    WHEN p_action IN (
      'PASSWORD_RESET_REQUESTED', 'PASSWORD_UPDATED', 'LOGIN_BLOCKED_DEACTIVATED'
    ) THEN 'Security & Auth'
    WHEN p_action IN (
      'INVENTORY_CATEGORY_CREATED', 'INVENTORY_CATEGORY_UPDATED',
      'EQUIPMENT_TYPE_CREATED', 'EQUIPMENT_TYPE_UPDATED',
      'INVENTORY_STOCK_RECEIVED', 'INVENTORY_STOCK_INCREASED',
      'INVENTORY_ITEM_UPDATED', 'INVENTORY_BULK_IMPORTED'
    ) THEN 'Inventory & Stock'
    WHEN p_action IN (
      'EQUIPMENT_REQUEST_CREATED', 'EQUIPMENT_REQUEST_UPDATED',
      'EQUIPMENT_REQUEST_SUBMITTED', 'EQUIPMENT_REQUEST_STOCK_VERIFIED',
      'EQUIPMENT_REQUEST_FINANCE_APPROVED', 'EQUIPMENT_REQUEST_MD_APPROVED',
      'EQUIPMENT_REQUEST_REJECTED', 'EQUIPMENT_REQUEST_CANCELLED',
      'EQUIPMENT_REQUEST_REOPENED'
    ) THEN 'Requests & Approvals'
    WHEN p_action IN (
      'GATE_PASS_GENERATED', 'GATE_PASS_VOIDED', 'GATE_PASS_EXIT_VERIFIED'
    ) THEN 'Gate Passes & Security'
    WHEN p_action IN (
      'EQUIPMENT_RETURN_INITIATED', 'EQUIPMENT_RETURN_CANCELLED',
      'RETURN_SECURITY_VERIFIED', 'RETURN_STOCK_CONFIRMED',
      'RETURN_DISCREPANCY_RECORDED', 'RETURN_DISCREPANCY_RESOLVED',
      'OVERDUE_RETURN_ALERTED'
    ) THEN 'Returns & Discrepancies'
    WHEN p_action IN (
      'EQUIPMENT_INSTALLED', 'EQUIPMENT_ACTIVATED'
    ) THEN 'Installations & Lifecycle'
    WHEN p_action IN (
      'SYSTEM_SETTINGS_UPDATED', 'NOTIFICATION_TEST_SENT',
      'NOTIFICATION_DELIVERY_RETRIED', 'AUTHORIZED_TEST_DATA_CLEANUP'
    ) THEN 'System Administration'
    ELSE 'System Governance'
  END;
$$;

DROP TRIGGER IF EXISTS trg_system_settings_updated_at ON public.system_settings;
CREATE TRIGGER trg_system_settings_updated_at
  BEFORE UPDATE ON public.system_settings
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.set_updated_at();

DROP TRIGGER IF EXISTS trg_guard_system_settings_write ON public.system_settings;
CREATE TRIGGER trg_guard_system_settings_write
  BEFORE INSERT OR UPDATE OR DELETE ON public.system_settings
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.enforce_system_settings_write_guard();

DROP TRIGGER IF EXISTS trg_notification_deliveries_updated_at ON public.notification_deliveries;
CREATE TRIGGER trg_notification_deliveries_updated_at
  BEFORE UPDATE ON public.notification_deliveries
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.set_updated_at();

DROP TRIGGER IF EXISTS trg_notifications_write_guard ON public.notifications;
CREATE TRIGGER trg_notifications_write_guard
  BEFORE INSERT OR UPDATE OR DELETE ON public.notifications
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.enforce_notification_write_guard();

-- Safely seed / normalize singleton row id = 1 without overwriting customized admin settings
DO $$
DECLARE
  v_row public.system_settings;
  v_prefs jsonb := '{}'::jsonb;
  v_norm jsonb := '{}'::jsonb;
  v_event_keys text[] := ARRAY[
    'REQUEST_SUBMITTED', 'STOCK_VERIFIED', 'FINANCE_APPROVED',
    'MD_APPROVED_GATE_PASS', 'REQUEST_REJECTED', 'REQUEST_CANCELLED',
    'EQUIPMENT_RELEASED', 'ALTERNATE_APPROVER_REQUIRED',
    'RETURN_INITIATED', 'RETURN_CANCELLED', 'RETURN_SECURITY_VERIFIED',
    'RETURN_COMPLETED', 'RETURN_DISCREPANCY', 'RETURN_DISCREPANCY_RESOLVED',
    'EQUIPMENT_INSTALLED', 'EQUIPMENT_ACTIVATED', 'RETURN_OVERDUE'
  ];
  v_k text;
  v_v jsonb;
  v_resolved_email text;
BEGIN
  PERFORM set_config('tcems.settings_rpc_active', 'true', true);

  INSERT INTO public.system_settings (id)
  VALUES (1)
  ON CONFLICT (id) DO NOTHING;

  SELECT * INTO v_row
  FROM public.system_settings
  WHERE id = 1
  FOR UPDATE;

  v_prefs := COALESCE(v_row.notification_event_preferences, '{}'::jsonb);

  -- Normalize existing keys first (boolean -> {in_app, email, slack} object)
  FOR v_k, v_v IN SELECT key, value FROM jsonb_each(v_prefs)
  LOOP
    IF jsonb_typeof(v_v) = 'boolean' THEN
      v_norm := jsonb_set(
        v_norm,
        ARRAY[v_k],
        jsonb_build_object(
          'in_app', (v_v #>> '{}')::boolean,
          'email', (v_v #>> '{}')::boolean,
          'slack', (v_v #>> '{}')::boolean
        ),
        true
      );
    ELSIF jsonb_typeof(v_v) = 'object' THEN
      v_norm := jsonb_set(
        v_norm,
        ARRAY[v_k],
        jsonb_build_object(
          'in_app', COALESCE((v_v->>'in_app')::boolean, true),
          'email', COALESCE((v_v->>'email')::boolean, true),
          'slack', COALESCE((v_v->>'slack')::boolean, true)
        ),
        true
      );
    END IF;
  END LOOP;

  -- Backfill any missing canonical event keys cleanly
  FOREACH v_k IN ARRAY v_event_keys
  LOOP
    IF NOT (v_norm ? v_k) THEN
      v_norm := jsonb_set(
        v_norm,
        ARRAY[v_k],
        jsonb_build_object('in_app', true, 'email', true, 'slack', true),
        true
      );
    END IF;
  END LOOP;

  v_resolved_email := COALESCE(NULLIF(trim(v_row.updated_by_email), ''), '');
  IF v_resolved_email = '' AND v_row.updated_by IS NOT NULL THEN
    SELECT email INTO v_resolved_email FROM public.employees WHERE id = v_row.updated_by;
    IF v_resolved_email IS NULL THEN
      SELECT email INTO v_resolved_email FROM auth.users WHERE id = v_row.updated_by;
    END IF;
  END IF;

  UPDATE public.system_settings
  SET company_short_name = COALESCE(NULLIF(trim(company_short_name), ''), 'T-Connect (TCEMS)'),
      company_website = COALESCE(company_website, ''),
      overdue_reminder_frequency_hours = COALESCE(overdue_reminder_frequency_hours, overdue_reminder_interval_hours, 24),
      overdue_reminder_interval_hours = COALESCE(overdue_reminder_interval_hours, overdue_reminder_frequency_hours, 24),
      overdue_escalation_days = COALESCE(overdue_escalation_days, 7),
      updated_by_email = COALESCE(v_resolved_email, ''),
      notification_event_preferences = v_norm
  WHERE id = 1;

  PERFORM set_config('tcems.settings_rpc_active', '', true);
EXCEPTION
  WHEN OTHERS THEN
    PERFORM set_config('tcems.settings_rpc_active', '', true);
    RAISE;
END $$;

-- 5. Reconcile Public Phase 5 RPC Signatures & Implementations
CREATE OR REPLACE FUNCTION public.get_system_branding_phase5()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_row public.system_settings;
BEGIN
  SELECT * INTO v_row FROM public.system_settings WHERE id = 1;

  IF v_row IS NULL THEN
    RETURN jsonb_build_object(
      'company_name', 'T-Connect Equipment Management System',
      'company_short_name', 'T-Connect (TCEMS)',
      'company_tagline', 'Equipment Management System',
      'company_logo_url', '',
      'company_email', 'operations@t-connect.co.ls',
      'company_phone', '+266 2200 0000',
      'company_address', 'Maseru, Lesotho',
      'company_website', '',
      'document_header_subtitle', 'Corporate Equipment Governance & Custody Register',
      'document_footer_text', 'T-Connect Equipment Management System · Official Operational Record · Confidential',
      'include_logo_in_documents', false,
      'system_timezone', 'Africa/Maseru',
      'date_format', 'YYYY-MM-DD'
    );
  END IF;

  RETURN jsonb_build_object(
    'company_name', v_row.company_name,
    'company_short_name', v_row.company_short_name,
    'company_tagline', v_row.company_tagline,
    'company_logo_url', v_row.company_logo_url,
    'company_email', v_row.company_email,
    'company_phone', v_row.company_phone,
    'company_address', v_row.company_address,
    'company_website', v_row.company_website,
    'document_header_subtitle', v_row.document_header_subtitle,
    'document_footer_text', v_row.document_footer_text,
    'include_logo_in_documents', v_row.include_logo_in_documents,
    'system_timezone', v_row.system_timezone,
    'date_format', v_row.date_format
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.get_system_settings_phase5()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_actor public.employees;
  v_row public.system_settings;
BEGIN
  v_actor := tcems_private.assert_authenticated_employee_context();

  IF v_actor.role <> 'Administrator' THEN
    RAISE EXCEPTION 'Permission denied: system settings management is restricted to Administrators.';
  END IF;

  SELECT * INTO v_row FROM public.system_settings WHERE id = 1;

  IF v_row IS NULL THEN
    RAISE EXCEPTION 'System settings singleton record (id = 1) is missing.';
  END IF;

  RETURN jsonb_build_object(
    'id', v_row.id,
    'company_name', v_row.company_name,
    'company_short_name', v_row.company_short_name,
    'company_tagline', v_row.company_tagline,
    'company_logo_url', v_row.company_logo_url,
    'company_email', v_row.company_email,
    'company_phone', v_row.company_phone,
    'company_address', v_row.company_address,
    'company_website', v_row.company_website,
    'document_header_subtitle', v_row.document_header_subtitle,
    'document_footer_text', v_row.document_footer_text,
    'include_logo_in_documents', v_row.include_logo_in_documents,
    'system_timezone', v_row.system_timezone,
    'date_format', v_row.date_format,
    'email_notifications_enabled', v_row.email_notifications_enabled,
    'slack_notifications_enabled', v_row.slack_notifications_enabled,
    'notification_event_preferences', v_row.notification_event_preferences,
    'overdue_reminder_enabled', v_row.overdue_reminder_enabled,
    'overdue_reminder_frequency_hours', v_row.overdue_reminder_frequency_hours,
    'overdue_reminder_interval_hours', v_row.overdue_reminder_interval_hours,
    'overdue_escalation_days', v_row.overdue_escalation_days,
    'overdue_due_soon_days', v_row.overdue_due_soon_days,
    'updated_by', v_row.updated_by,
    'updated_by_name', v_row.updated_by_name,
    'updated_by_email', NULLIF(v_row.updated_by_email, ''),
    'created_at', v_row.created_at,
    'updated_at', v_row.updated_at
  );
END;
$$;

DROP FUNCTION IF EXISTS public.update_system_settings_phase5(jsonb);
CREATE OR REPLACE FUNCTION public.update_system_settings_phase5(p_updates jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_actor public.employees;
  v_old public.system_settings;
  v_new public.system_settings;
  v_payload jsonb := COALESCE(p_updates, '{}'::jsonb);

  v_company_name text;
  v_company_short_name text;
  v_company_tagline text;
  v_company_logo_url text;
  v_company_email text;
  v_company_phone text;
  v_company_address text;
  v_company_website text;
  v_doc_subtitle text;
  v_doc_footer text;
  v_include_logo boolean;
  v_timezone text;
  v_date_format text;
  v_email_enabled boolean;
  v_slack_enabled boolean;
  v_event_prefs jsonb;
  v_overdue_enabled boolean;
  v_freq_hours integer;
  v_escalation_days integer;
  v_due_soon_days integer;
  v_pref_key text;
  v_pref_val jsonb;
  v_chan_key text;
  v_chan_val jsonb;
  v_existing_pref jsonb;
BEGIN
  v_actor := tcems_private.assert_authenticated_employee_context();

  IF v_actor.role <> 'Administrator' THEN
    RAISE EXCEPTION 'Permission denied: only Administrators can update system settings.';
  END IF;

  IF jsonb_typeof(v_payload) <> 'object' THEN
    RAISE EXCEPTION 'Settings update payload must be a JSON object.';
  END IF;

  SELECT * INTO v_old
  FROM public.system_settings
  WHERE id = 1
  FOR UPDATE;

  IF v_old IS NULL THEN
    PERFORM set_config('tcems.settings_rpc_active', 'true', true);
    INSERT INTO public.system_settings (id) VALUES (1) ON CONFLICT (id) DO NOTHING;
    SELECT * INTO v_old FROM public.system_settings WHERE id = 1 FOR UPDATE;
    PERFORM set_config('tcems.settings_rpc_active', '', true);
  END IF;

  v_company_name := trim(COALESCE(v_payload->>'company_name', v_old.company_name));
  v_company_short_name := trim(COALESCE(v_payload->>'company_short_name', v_old.company_short_name));
  v_company_tagline := trim(COALESCE(v_payload->>'company_tagline', v_old.company_tagline));
  v_company_logo_url := trim(COALESCE(v_payload->>'company_logo_url', v_old.company_logo_url));
  v_company_email := trim(COALESCE(v_payload->>'company_email', v_old.company_email));
  v_company_phone := trim(COALESCE(v_payload->>'company_phone', v_old.company_phone));
  v_company_address := trim(COALESCE(v_payload->>'company_address', v_old.company_address));
  v_company_website := trim(COALESCE(v_payload->>'company_website', v_old.company_website));
  v_doc_subtitle := trim(COALESCE(v_payload->>'document_header_subtitle', v_old.document_header_subtitle));
  v_doc_footer := trim(COALESCE(v_payload->>'document_footer_text', v_old.document_footer_text));

  v_include_logo := CASE
    WHEN v_payload ? 'include_logo_in_documents' AND jsonb_typeof(v_payload->'include_logo_in_documents') = 'boolean'
      THEN (v_payload->>'include_logo_in_documents')::boolean
    WHEN v_payload ? 'include_logo_in_documents' AND jsonb_typeof(v_payload->'include_logo_in_documents') <> 'null'
      THEN NULL
    ELSE v_old.include_logo_in_documents
  END;
  IF v_include_logo IS NULL THEN
    RAISE EXCEPTION 'include_logo_in_documents must be boolean.';
  END IF;

  v_timezone := trim(COALESCE(v_payload->>'system_timezone', v_old.system_timezone));
  v_date_format := trim(COALESCE(v_payload->>'date_format', v_old.date_format));

  v_email_enabled := CASE
    WHEN v_payload ? 'email_notifications_enabled' AND jsonb_typeof(v_payload->'email_notifications_enabled') = 'boolean'
      THEN (v_payload->>'email_notifications_enabled')::boolean
    WHEN v_payload ? 'email_notifications_enabled' AND jsonb_typeof(v_payload->'email_notifications_enabled') <> 'null'
      THEN NULL
    ELSE v_old.email_notifications_enabled
  END;
  IF v_email_enabled IS NULL THEN
    RAISE EXCEPTION 'email_notifications_enabled must be boolean.';
  END IF;

  v_slack_enabled := CASE
    WHEN v_payload ? 'slack_notifications_enabled' AND jsonb_typeof(v_payload->'slack_notifications_enabled') = 'boolean'
      THEN (v_payload->>'slack_notifications_enabled')::boolean
    WHEN v_payload ? 'slack_notifications_enabled' AND jsonb_typeof(v_payload->'slack_notifications_enabled') <> 'null'
      THEN NULL
    ELSE v_old.slack_notifications_enabled
  END;
  IF v_slack_enabled IS NULL THEN
    RAISE EXCEPTION 'slack_notifications_enabled must be boolean.';
  END IF;

  v_overdue_enabled := CASE
    WHEN v_payload ? 'overdue_reminder_enabled' AND jsonb_typeof(v_payload->'overdue_reminder_enabled') = 'boolean'
      THEN (v_payload->>'overdue_reminder_enabled')::boolean
    WHEN v_payload ? 'overdue_reminder_enabled' AND jsonb_typeof(v_payload->'overdue_reminder_enabled') <> 'null'
      THEN NULL
    ELSE v_old.overdue_reminder_enabled
  END;
  IF v_overdue_enabled IS NULL THEN
    RAISE EXCEPTION 'overdue_reminder_enabled must be boolean.';
  END IF;

  v_freq_hours := COALESCE(
    NULLIF(trim(COALESCE(v_payload->>'overdue_reminder_frequency_hours', '')), '')::integer,
    NULLIF(trim(COALESCE(v_payload->>'overdue_reminder_interval_hours', '')), '')::integer,
    v_old.overdue_reminder_frequency_hours
  );
  v_escalation_days := COALESCE(
    NULLIF(trim(COALESCE(v_payload->>'overdue_escalation_days', '')), '')::integer,
    v_old.overdue_escalation_days
  );
  v_due_soon_days := COALESCE(
    NULLIF(trim(COALESCE(v_payload->>'overdue_due_soon_days', '')), '')::integer,
    v_old.overdue_due_soon_days
  );

  IF length(v_company_name) < 2 OR length(v_company_name) > 120 THEN
    RAISE EXCEPTION 'Company name must be between 2 and 120 characters.';
  END IF;
  IF length(v_company_short_name) < 2 OR length(v_company_short_name) > 40 THEN
    RAISE EXCEPTION 'Company short name must be between 2 and 40 characters.';
  END IF;
  IF length(v_company_tagline) < 2 OR length(v_company_tagline) > 140 THEN
    RAISE EXCEPTION 'Company tagline must be between 2 and 140 characters.';
  END IF;
  IF NOT tcems_private.is_safe_logo_url(v_company_logo_url) THEN
    RAISE EXCEPTION 'Invalid company logo URL. Use a safe HTTPS image URL, /assets/ path, or raster PNG/JPEG/WEBP data URL (SVG and scriptable URLs are blocked).';
  END IF;
  IF NOT tcems_private.is_safe_website_url(v_company_website) THEN
    RAISE EXCEPTION 'Invalid company website URL. Use an http:// or https:// URL.';
  END IF;
  IF length(v_company_email) > 160 OR (length(v_company_email) > 0 AND v_company_email !~* '^[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}$') THEN
    RAISE EXCEPTION 'Company contact email format is invalid.';
  END IF;
  IF length(v_company_phone) > 60 OR length(v_company_address) > 200 THEN
    RAISE EXCEPTION 'Company contact phone or address exceeds maximum length.';
  END IF;
  IF length(v_doc_subtitle) > 180 OR length(v_doc_footer) > 400 THEN
    RAISE EXCEPTION 'Document header subtitle or footer text exceeds maximum length.';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_timezone_names WHERE name = v_timezone) THEN
    RAISE EXCEPTION 'Invalid IANA system timezone: %', v_timezone;
  END IF;
  IF v_date_format NOT IN ('YYYY-MM-DD', 'DD/MM/YYYY', 'MM/DD/YYYY', 'MMM D, YYYY') THEN
    RAISE EXCEPTION 'Unsupported date format: %. Allowed: YYYY-MM-DD, DD/MM/YYYY, MM/DD/YYYY, MMM D, YYYY.', v_date_format;
  END IF;
  IF v_freq_hours < 1 OR v_freq_hours > 720 THEN
    RAISE EXCEPTION 'Overdue reminder interval must be between 1 and 720 hours.';
  END IF;
  IF v_escalation_days < 1 OR v_escalation_days > 90 THEN
    RAISE EXCEPTION 'Overdue escalation days must be between 1 and 90 days.';
  END IF;
  IF v_due_soon_days < 0 OR v_due_soon_days > 30 THEN
    RAISE EXCEPTION 'Due-soon lead time must be between 0 and 30 days.';
  END IF;

  v_event_prefs := COALESCE(v_old.notification_event_preferences, '{}'::jsonb);
  IF v_payload ? 'notification_event_preferences' THEN
    IF jsonb_typeof(v_payload->'notification_event_preferences') <> 'object' THEN
      RAISE EXCEPTION 'notification_event_preferences must be a JSON object.';
    END IF;
    FOR v_pref_key, v_pref_val IN
      SELECT key, value FROM jsonb_each(v_payload->'notification_event_preferences')
    LOOP
      IF v_pref_key NOT IN (
        'REQUEST_SUBMITTED', 'STOCK_VERIFIED', 'FINANCE_APPROVED',
        'MD_APPROVED_GATE_PASS', 'REQUEST_REJECTED', 'REQUEST_CANCELLED',
        'EQUIPMENT_RELEASED', 'ALTERNATE_APPROVER_REQUIRED',
        'RETURN_INITIATED', 'RETURN_CANCELLED', 'RETURN_SECURITY_VERIFIED',
        'RETURN_COMPLETED', 'RETURN_DISCREPANCY', 'RETURN_DISCREPANCY_RESOLVED',
        'EQUIPMENT_INSTALLED', 'EQUIPMENT_ACTIVATED', 'RETURN_OVERDUE'
      ) THEN
        RAISE EXCEPTION 'Unsupported notification event preference key: %', v_pref_key;
      END IF;

      IF jsonb_typeof(v_pref_val) = 'boolean' THEN
        v_event_prefs := jsonb_set(
          v_event_prefs,
          ARRAY[v_pref_key],
          jsonb_build_object(
            'in_app', (v_pref_val #>> '{}')::boolean,
            'email', (v_pref_val #>> '{}')::boolean,
            'slack', (v_pref_val #>> '{}')::boolean
          ),
          true
        );
      ELSIF jsonb_typeof(v_pref_val) = 'object' THEN
        v_existing_pref := CASE
          WHEN jsonb_typeof(v_event_prefs->v_pref_key) = 'object' THEN v_event_prefs->v_pref_key
          ELSE jsonb_build_object('in_app', true, 'email', true, 'slack', true)
        END;
        FOR v_chan_key, v_chan_val IN SELECT key, value FROM jsonb_each(v_pref_val)
        LOOP
          IF v_chan_key NOT IN ('in_app', 'email', 'slack') THEN
            RAISE EXCEPTION 'Unsupported notification channel key % for %.', v_chan_key, v_pref_key;
          END IF;
          IF jsonb_typeof(v_chan_val) <> 'boolean' THEN
            RAISE EXCEPTION 'Notification preference value for %.% must be boolean.', v_pref_key, v_chan_key;
          END IF;
          v_existing_pref := jsonb_set(v_existing_pref, ARRAY[v_chan_key], v_chan_val, true);
        END LOOP;
        v_event_prefs := jsonb_set(v_event_prefs, ARRAY[v_pref_key], v_existing_pref, true);
      ELSE
        RAISE EXCEPTION 'Notification preference value for % must be a boolean or channel-preference object.', v_pref_key;
      END IF;
    END LOOP;
  END IF;

  PERFORM set_config('tcems.settings_rpc_active', 'true', true);
  BEGIN
    UPDATE public.system_settings
    SET company_name = v_company_name,
        company_short_name = v_company_short_name,
        company_tagline = v_company_tagline,
        company_logo_url = v_company_logo_url,
        company_email = v_company_email,
        company_phone = v_company_phone,
        company_address = v_company_address,
        company_website = v_company_website,
        document_header_subtitle = v_doc_subtitle,
        document_footer_text = v_doc_footer,
        include_logo_in_documents = v_include_logo,
        system_timezone = v_timezone,
        date_format = v_date_format,
        email_notifications_enabled = v_email_enabled,
        slack_notifications_enabled = v_slack_enabled,
        notification_event_preferences = v_event_prefs,
        overdue_reminder_enabled = v_overdue_enabled,
        overdue_reminder_frequency_hours = v_freq_hours,
        overdue_reminder_interval_hours = v_freq_hours,
        overdue_escalation_days = v_escalation_days,
        overdue_due_soon_days = v_due_soon_days,
        updated_by = v_actor.id,
        updated_by_name = v_actor.full_name,
        updated_by_email = v_actor.email
    WHERE id = 1
    RETURNING * INTO v_new;

    INSERT INTO public.audit_logs (
      actor_id,
      actor_email,
      actor_role,
      target_department_id,
      action,
      summary,
      previous_values,
      new_values
    ) VALUES (
      v_actor.id,
      v_actor.email,
      v_actor.role::text,
      v_actor.department_id,
      'SYSTEM_SETTINGS_UPDATED',
      format('Updated corporate system settings (Timezone: %s, Date: %s, Email: %s, Slack: %s).', v_timezone, v_date_format, v_email_enabled, v_slack_enabled),
      jsonb_build_object(
        'company_name', v_old.company_name,
        'company_short_name', v_old.company_short_name,
        'system_timezone', v_old.system_timezone,
        'date_format', v_old.date_format,
        'email_notifications_enabled', v_old.email_notifications_enabled,
        'slack_notifications_enabled', v_old.slack_notifications_enabled,
        'overdue_reminder_frequency_hours', v_old.overdue_reminder_frequency_hours,
        'overdue_escalation_days', v_old.overdue_escalation_days
      ),
      jsonb_build_object(
        'company_name', v_new.company_name,
        'company_short_name', v_new.company_short_name,
        'system_timezone', v_new.system_timezone,
        'date_format', v_new.date_format,
        'email_notifications_enabled', v_new.email_notifications_enabled,
        'slack_notifications_enabled', v_new.slack_notifications_enabled,
        'overdue_reminder_frequency_hours', v_new.overdue_reminder_frequency_hours,
        'overdue_escalation_days', v_new.overdue_escalation_days
      )
    );

    PERFORM set_config('tcems.settings_rpc_active', '', true);
  EXCEPTION
    WHEN OTHERS THEN
      PERFORM set_config('tcems.settings_rpc_active', '', true);
      RAISE;
  END;

  RETURN jsonb_build_object(
    'id', v_new.id,
    'company_name', v_new.company_name,
    'company_short_name', v_new.company_short_name,
    'company_tagline', v_new.company_tagline,
    'company_logo_url', v_new.company_logo_url,
    'company_email', v_new.company_email,
    'company_phone', v_new.company_phone,
    'company_address', v_new.company_address,
    'company_website', v_new.company_website,
    'document_header_subtitle', v_new.document_header_subtitle,
    'document_footer_text', v_new.document_footer_text,
    'include_logo_in_documents', v_new.include_logo_in_documents,
    'system_timezone', v_new.system_timezone,
    'date_format', v_new.date_format,
    'email_notifications_enabled', v_new.email_notifications_enabled,
    'slack_notifications_enabled', v_new.slack_notifications_enabled,
    'notification_event_preferences', v_new.notification_event_preferences,
    'overdue_reminder_enabled', v_new.overdue_reminder_enabled,
    'overdue_reminder_frequency_hours', v_new.overdue_reminder_frequency_hours,
    'overdue_reminder_interval_hours', v_new.overdue_reminder_interval_hours,
    'overdue_escalation_days', v_new.overdue_escalation_days,
    'overdue_due_soon_days', v_new.overdue_due_soon_days,
    'updated_by', v_new.updated_by,
    'updated_by_name', v_new.updated_by_name,
    'updated_by_email', NULLIF(v_new.updated_by_email, ''),
    'created_at', v_new.created_at,
    'updated_at', v_new.updated_at
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_preview_test_data_cleanup_phase5()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_actor public.employees;
  v_test_employees integer := 0;
  v_test_equipment_items integer := 0;
  v_test_requests integer := 0;
  v_test_gate_passes integer := 0;
  v_test_returns integer := 0;
  v_test_installations integer := 0;
  v_test_deliveries integer := 0;
  v_test_notifications integer := 0;
  v_preserved_admins integer := 0;
  v_preserved_depts integer := 0;
  v_preserved_audits integer := 0;
BEGIN
  v_actor := tcems_private.assert_authenticated_employee_context();

  IF v_actor.role <> 'Administrator' THEN
    RAISE EXCEPTION 'Permission denied: cleanup inspection is restricted to Administrators.';
  END IF;

  SELECT COUNT(*)::integer INTO v_test_employees
  FROM public.employees e
  WHERE e.role <> 'Administrator'
    AND e.id IS DISTINCT FROM v_actor.id
    AND e.id IS DISTINCT FROM auth.uid()
    AND e.status = 'active'
    AND (
      e.email ~* '(@tcems-test\.local$|@test\.local$)'
      OR e.employee_code ~* '^(TEST-[0-9A-Z_-]+|TST-[0-9A-Z_-]+|P[1-5]-(ADM|REQ|TCH|TECH|STK|FIN|MD|SEC|GRW|COM|OFF)-[0-9]+)$'
    );

  SELECT COUNT(*)::integer INTO v_test_equipment_items
  FROM public.equipment_items ei
  WHERE ei.kit_serial_number ~* '^(TEST-[0-9A-Z_-]+|KIT-P[0-9]-|P[0-9]-TEST)'
     OR ei.notes ~* '\[TEST_FIXTURE\]';

  SELECT COUNT(*)::integer INTO v_test_requests
  FROM public.equipment_requests r
  WHERE r.client_or_recipient ~* '^(TEST[-_ :#]|\[TEST_FIXTURE\]|Test Fixture|Phase [0-9] Verification)'
     OR r.additional_notes ~* '\[TEST_FIXTURE\]';

  SELECT COUNT(*)::integer INTO v_test_gate_passes
  FROM public.digital_gate_passes g
  JOIN public.equipment_requests r ON r.id = g.request_id
  WHERE r.client_or_recipient ~* '^(TEST[-_ :#]|\[TEST_FIXTURE\]|Test Fixture|Phase [0-9] Verification)'
     OR r.additional_notes ~* '\[TEST_FIXTURE\]';

  SELECT COUNT(*)::integer INTO v_test_returns
  FROM public.equipment_returns er
  JOIN public.equipment_requests r ON r.id = er.request_id
  WHERE r.client_or_recipient ~* '^(TEST[-_ :#]|\[TEST_FIXTURE\]|Test Fixture|Phase [0-9] Verification)'
     OR r.additional_notes ~* '\[TEST_FIXTURE\]';

  SELECT COUNT(*)::integer INTO v_test_installations
  FROM public.equipment_installations inst
  JOIN public.equipment_requests r ON r.id = inst.request_id
  WHERE r.client_or_recipient ~* '^(TEST[-_ :#]|\[TEST_FIXTURE\]|Test Fixture|Phase [0-9] Verification)'
     OR r.additional_notes ~* '\[TEST_FIXTURE\]';

  SELECT COUNT(*)::integer INTO v_test_deliveries
  FROM public.notification_deliveries nd
  WHERE nd.event_type IN ('TEST_DELIVERY', 'NOTIFICATION_TEST_SENT')
     OR (
       jsonb_typeof(nd.payload->'is_test') = 'boolean'
       AND (nd.payload->'is_test')::boolean IS TRUE
     );

  SELECT COUNT(*)::integer INTO v_test_notifications
  FROM public.notifications n
  WHERE n.is_read = true
    AND n.title ILIKE '[TEST]%';

  SELECT COUNT(*)::integer INTO v_preserved_admins
  FROM public.employees
  WHERE role = 'Administrator' AND status = 'active';

  SELECT COUNT(*)::integer INTO v_preserved_depts
  FROM public.departments;

  SELECT COUNT(*)::integer INTO v_preserved_audits
  FROM public.audit_logs;

  RETURN jsonb_build_object(
    'matched_test_employees', v_test_employees,
    'matched_test_equipment_items', v_test_equipment_items,
    'matched_test_requests', v_test_requests,
    'matched_test_gate_passes', v_test_gate_passes,
    'matched_test_returns', v_test_returns,
    'matched_test_installations', v_test_installations,
    'matched_test_deliveries', v_test_deliveries,
    'matched_read_test_notifications', v_test_notifications,
    'eligible_non_admin_employees', v_test_employees,
    'equipment_items_count', v_test_equipment_items,
    'stock_movements_count', 0,
    'equipment_requests_count', v_test_requests,
    'digital_gate_passes_count', v_test_gate_passes,
    'equipment_returns_count', v_test_returns,
    'equipment_installations_count', v_test_installations,
    'return_discrepancies_count', 0,
    'notifications_count', v_test_notifications,
    'notification_deliveries_count', v_test_deliveries,
    'preserved_administrators', v_preserved_admins,
    'preserved_departments', v_preserved_depts,
    'preserved_audit_logs', v_preserved_audits,
    'required_confirmation_phrase', 'DELETE_TEST_DATA_CONFIRMED',
    'preserves_departments', true,
    'preserves_administrators', true,
    'preserves_immutable_audit_logs', true
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_execute_test_data_cleanup_phase5(
  p_confirmation_phrase text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_actor public.employees;
  v_deleted_deliveries integer := 0;
  v_deleted_notifications integer := 0;
  v_deactivated_test_employees integer := 0;
  v_preserved_admins integer := 0;
  v_preserved_depts integer := 0;
  v_preserved_audits integer := 0;
BEGIN
  v_actor := tcems_private.assert_authenticated_employee_context();

  IF v_actor.role <> 'Administrator' THEN
    RAISE EXCEPTION 'Permission denied: only Administrators can execute authorized test-data cleanup.';
  END IF;

  IF p_confirmation_phrase IS DISTINCT FROM 'DELETE_TEST_DATA_CONFIRMED' THEN
    RAISE EXCEPTION 'Cleanup aborted: exact authorization phrase DELETE_TEST_DATA_CONFIRMED is required.';
  END IF;

  DELETE FROM public.notification_deliveries
  WHERE event_type IN ('TEST_DELIVERY', 'NOTIFICATION_TEST_SENT')
     OR (
       jsonb_typeof(payload->'is_test') = 'boolean'
       AND (payload->'is_test')::boolean IS TRUE
     );
  GET DIAGNOSTICS v_deleted_deliveries = ROW_COUNT;

  PERFORM tcems_private.enter_workflow_rpc('admin_execute_test_data_cleanup_phase5');
  BEGIN
    DELETE FROM public.notifications
    WHERE is_read = true
      AND title ILIKE '[TEST]%';
    GET DIAGNOSTICS v_deleted_notifications = ROW_COUNT;

    PERFORM tcems_private.exit_workflow_rpc();
  EXCEPTION
    WHEN OTHERS THEN
      PERFORM tcems_private.exit_workflow_rpc();
      RAISE;
  END;

  UPDATE public.employees
  SET status = 'deactivated',
      deactivated_at = now(),
      deactivated_by = v_actor.id
  WHERE role <> 'Administrator'
    AND id IS DISTINCT FROM v_actor.id
    AND id IS DISTINCT FROM auth.uid()
    AND status = 'active'
    AND (
      email ~* '(@tcems-test\.local$|@test\.local$)'
      OR employee_code ~* '^(TEST-[0-9A-Z_-]+|TST-[0-9A-Z_-]+|P[1-5]-(ADM|REQ|TCH|TECH|STK|FIN|MD|SEC|GRW|COM|OFF)-[0-9]+)$'
    );
  GET DIAGNOSTICS v_deactivated_test_employees = ROW_COUNT;

  INSERT INTO public.audit_logs (
    actor_id,
    actor_email,
    actor_role,
    target_department_id,
    action,
    summary,
    new_values
  ) VALUES (
    v_actor.id,
    v_actor.email,
    v_actor.role::text,
    v_actor.department_id,
    'AUTHORIZED_TEST_DATA_CLEANUP',
    format(
      'Authorized test cleanup executed: %s test delivery log(s), %s read test alert(s), %s sandbox account(s) deactivated.',
      v_deleted_deliveries,
      v_deleted_notifications,
      v_deactivated_test_employees
    ),
    jsonb_build_object(
      'deleted_test_deliveries', v_deleted_deliveries,
      'deleted_read_test_notifications', v_deleted_notifications,
      'deactivated_test_accounts', v_deactivated_test_employees,
      'audit_logs_preserved', true
    )
  );

  SELECT COUNT(*)::integer INTO v_preserved_admins
  FROM public.employees
  WHERE role = 'Administrator' AND status = 'active';

  SELECT COUNT(*)::integer INTO v_preserved_depts
  FROM public.departments;

  SELECT COUNT(*)::integer INTO v_preserved_audits
  FROM public.audit_logs;

  RETURN jsonb_build_object(
    'executed_by', v_actor.email,
    'executed_at', now(),
    'deleted_test_deliveries', v_deleted_deliveries,
    'deleted_read_test_notifications', v_deleted_notifications,
    'deactivated_test_accounts', v_deactivated_test_employees,
    'deleted_non_admin_employees', v_deactivated_test_employees,
    'deleted_equipment_items', 0,
    'deleted_requests', 0,
    'deleted_returns', 0,
    'deleted_installations', 0,
    'preserved_administrators', v_preserved_admins,
    'preserved_departments', v_preserved_depts,
    'preserved_audit_logs', v_preserved_audits,
    'audit_logs_preserved', true
  );
END;
$$;

-- 6. Reconcile Row Level Security Policies & Strict Least-Privilege Grants
ALTER TABLE public.system_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.notification_deliveries ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Active employees can read system settings" ON public.system_settings;
CREATE POLICY "Active employees can read system settings"
  ON public.system_settings
  FOR SELECT
  TO authenticated
  USING (tcems_private.is_active_employee());

DROP POLICY IF EXISTS "Block direct client inserts to system settings" ON public.system_settings;
CREATE POLICY "Block direct client inserts to system settings"
  ON public.system_settings
  FOR INSERT
  TO authenticated
  WITH CHECK (false);

DROP POLICY IF EXISTS "Block direct client updates to system settings" ON public.system_settings;
CREATE POLICY "Block direct client updates to system settings"
  ON public.system_settings
  FOR UPDATE
  TO authenticated
  USING (false)
  WITH CHECK (false);

DROP POLICY IF EXISTS "Block direct client deletes to system settings" ON public.system_settings;
CREATE POLICY "Block direct client deletes to system settings"
  ON public.system_settings
  FOR DELETE
  TO authenticated
  USING (false);

DROP POLICY IF EXISTS "Administrators can read notification deliveries" ON public.notification_deliveries;
CREATE POLICY "Administrators can read notification deliveries"
  ON public.notification_deliveries
  FOR SELECT
  TO authenticated
  USING (tcems_private.is_admin());

DROP POLICY IF EXISTS "Block direct client inserts to notification deliveries" ON public.notification_deliveries;
CREATE POLICY "Block direct client inserts to notification deliveries"
  ON public.notification_deliveries
  FOR INSERT
  TO authenticated
  WITH CHECK (false);

DROP POLICY IF EXISTS "Block direct client updates to notification deliveries" ON public.notification_deliveries;
CREATE POLICY "Block direct client updates to notification deliveries"
  ON public.notification_deliveries
  FOR UPDATE
  TO authenticated
  USING (false)
  WITH CHECK (false);

DROP POLICY IF EXISTS "Block direct client deletes to notification deliveries" ON public.notification_deliveries;
CREATE POLICY "Block direct client deletes to notification deliveries"
  ON public.notification_deliveries
  FOR DELETE
  TO authenticated
  USING (false);

REVOKE ALL ON public.system_settings FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.system_settings TO authenticated;
GRANT ALL ON public.system_settings TO service_role;

REVOKE ALL ON public.notification_deliveries FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.notification_deliveries TO authenticated;
GRANT ALL ON public.notification_deliveries TO service_role;

REVOKE ALL ON FUNCTION tcems_private.is_safe_logo_url(text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION tcems_private.is_safe_website_url(text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION tcems_private.enforce_system_settings_write_guard() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION tcems_private.enforce_notification_write_guard() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION tcems_private.audit_event_category(text) FROM PUBLIC, anon, authenticated;

REVOKE ALL ON FUNCTION public.get_system_branding_phase5() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_system_branding_phase5() TO anon, authenticated, service_role;

REVOKE ALL ON FUNCTION public.get_system_settings_phase5() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_system_settings_phase5() TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.update_system_settings_phase5(jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.update_system_settings_phase5(jsonb) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.admin_preview_test_data_cleanup_phase5() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_preview_test_data_cleanup_phase5() TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.admin_execute_test_data_cleanup_phase5(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_execute_test_data_cleanup_phase5(text) TO authenticated, service_role;
