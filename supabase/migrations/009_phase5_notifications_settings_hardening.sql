-- ============================================================================
-- T-Connect Equipment Management System (TCEMS)
-- Incremental Migration 009: Phase 5 System Settings, Notification Delivery
-- Reliability, Overdue Reminder Controls & Security Hardening
-- ============================================================================
-- Preserves all existing Phase 1, 2A, 2B, 3, and 4 schemas, tables,
-- employees, departments, inventory records, quantity buckets, requests,
-- gate passes, returns, installations, custody fields, RLS policies, and
-- immutable audit logs. Never modifies migrations 001 through 008.
--
-- Supabase SQL Editor safe: all ALTER TYPE ... ADD VALUE IF NOT EXISTS
-- statements execute at top level outside any transaction / DO block.
-- ============================================================================

-- 1. Safely extend audit_action_type enum outside transaction blocks
ALTER TYPE public.audit_action_type ADD VALUE IF NOT EXISTS 'SYSTEM_SETTINGS_UPDATED';
ALTER TYPE public.audit_action_type ADD VALUE IF NOT EXISTS 'NOTIFICATION_TEST_SENT';
ALTER TYPE public.audit_action_type ADD VALUE IF NOT EXISTS 'NOTIFICATION_DELIVERY_RETRIED';
ALTER TYPE public.audit_action_type ADD VALUE IF NOT EXISTS 'AUTHORIZED_TEST_DATA_CLEANUP';

-- 2. Corporate System Settings (Singleton Table — Zero Secrets Stored)
--    All SMTP passwords, email API keys, Slack tokens, and webhook secrets
--    remain strictly in server environment variables and are NEVER stored here.
CREATE TABLE IF NOT EXISTS public.system_settings (
  id integer PRIMARY KEY DEFAULT 1 CHECK (id = 1),
  company_name text NOT NULL DEFAULT 'T-Connect (Pty) Ltd',
  company_tagline text NOT NULL DEFAULT 'Equipment Management System',
  company_logo_url text NOT NULL DEFAULT '',
  company_email text NOT NULL DEFAULT 'operations@tconnect.co.ls',
  company_phone text NOT NULL DEFAULT '+266 2231 0000',
  company_address text NOT NULL DEFAULT 'Maseru, Lesotho',
  document_header_subtitle text NOT NULL DEFAULT 'Authorized Corporate Asset & Custody Ledger',
  document_footer_text text NOT NULL DEFAULT 'Confidential — T-Connect Equipment Management System (TCEMS). Verify authenticity before gate release.',
  include_logo_in_documents boolean NOT NULL DEFAULT true,
  system_timezone text NOT NULL DEFAULT 'Africa/Maseru',
  date_format text NOT NULL DEFAULT 'YYYY-MM-DD' CHECK (date_format IN ('YYYY-MM-DD', 'DD/MM/YYYY', 'MM/DD/YYYY')),
  email_notifications_enabled boolean NOT NULL DEFAULT true,
  slack_notifications_enabled boolean NOT NULL DEFAULT true,
  notification_event_preferences jsonb NOT NULL DEFAULT '{
    "REQUEST_SUBMITTED": true,
    "STOCK_VERIFIED": true,
    "FINANCE_APPROVED": true,
    "MD_APPROVED_GATE_PASS": true,
    "REQUEST_REJECTED": true,
    "REQUEST_CANCELLED": true,
    "EQUIPMENT_RELEASED": true,
    "ALTERNATE_APPROVER_REQUIRED": true,
    "RETURN_INITIATED": true,
    "RETURN_CANCELLED": true,
    "RETURN_SECURITY_VERIFIED": true,
    "RETURN_COMPLETED": true,
    "RETURN_DISCREPANCY": true,
    "RETURN_DISCREPANCY_RESOLVED": true,
    "EQUIPMENT_INSTALLED": true,
    "EQUIPMENT_ACTIVATED": true,
    "RETURN_OVERDUE": true
  }'::jsonb,
  overdue_reminder_enabled boolean NOT NULL DEFAULT true,
  overdue_reminder_interval_hours integer NOT NULL DEFAULT 24 CHECK (overdue_reminder_interval_hours BETWEEN 1 AND 720),
  overdue_due_soon_days integer NOT NULL DEFAULT 3 CHECK (overdue_due_soon_days BETWEEN 0 AND 30),
  updated_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  updated_by_name text NOT NULL DEFAULT 'System Seed',
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

INSERT INTO public.system_settings (id)
VALUES (1)
ON CONFLICT (id) DO NOTHING;

DROP TRIGGER IF EXISTS trg_system_settings_updated_at ON public.system_settings;
CREATE TRIGGER trg_system_settings_updated_at
  BEFORE UPDATE ON public.system_settings
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.set_updated_at();

-- 3. Persistent External Notification Delivery Ledger (Email & Slack)
CREATE TABLE IF NOT EXISTS public.notification_deliveries (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  dedupe_key text NOT NULL UNIQUE,
  notification_id uuid REFERENCES public.notifications(id) ON DELETE SET NULL,
  event_type text NOT NULL,
  channel text NOT NULL CHECK (channel IN ('email', 'slack')),
  request_id uuid REFERENCES public.equipment_requests(id) ON DELETE SET NULL,
  request_ref text,
  gate_pass_number text,
  recipient_summary text NOT NULL DEFAULT '',
  subject text NOT NULL DEFAULT '',
  payload jsonb NOT NULL DEFAULT '{}'::jsonb,
  status text NOT NULL DEFAULT 'pending' CHECK (
    status IN ('pending', 'retrying', 'delivered', 'failed', 'not_configured', 'skipped_disabled')
  ),
  attempts integer NOT NULL DEFAULT 0 CHECK (attempts >= 0),
  max_attempts integer NOT NULL DEFAULT 4 CHECK (max_attempts BETWEEN 1 AND 10),
  last_attempt_at timestamptz,
  next_retry_at timestamptz,
  delivered_at timestamptz,
  last_error text,
  provider_message_id text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_notification_deliveries_status_retry
  ON public.notification_deliveries(status, next_retry_at)
  WHERE status IN ('pending', 'retrying', 'failed');

CREATE INDEX IF NOT EXISTS idx_notification_deliveries_created_at
  ON public.notification_deliveries(created_at DESC);

CREATE INDEX IF NOT EXISTS idx_notification_deliveries_event_channel
  ON public.notification_deliveries(event_type, channel, created_at DESC);

DROP TRIGGER IF EXISTS trg_notification_deliveries_updated_at ON public.notification_deliveries;
CREATE TRIGGER trg_notification_deliveries_updated_at
  BEFORE UPDATE ON public.notification_deliveries
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.set_updated_at();

-- 4. Validation & Security Helpers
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

-- Write-protection context for system_settings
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
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_guard_system_settings_write ON public.system_settings;
CREATE TRIGGER trg_guard_system_settings_write
  BEFORE INSERT OR UPDATE OR DELETE ON public.system_settings
  FOR EACH ROW
  EXECUTE FUNCTION tcems_private.enforce_system_settings_write_guard();

-- 5. Safe Public / Active-Employee Branding Reader & Admin Settings RPCs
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
      'company_name', 'T-Connect (Pty) Ltd',
      'company_tagline', 'Equipment Management System',
      'company_logo_url', '',
      'company_email', 'operations@tconnect.co.ls',
      'company_phone', '+266 2231 0000',
      'company_address', 'Maseru, Lesotho',
      'document_header_subtitle', 'Authorized Corporate Asset & Custody Ledger',
      'document_footer_text', 'Confidential — T-Connect Equipment Management System (TCEMS). Verify authenticity before gate release.',
      'include_logo_in_documents', true,
      'system_timezone', 'Africa/Maseru',
      'date_format', 'YYYY-MM-DD'
    );
  END IF;

  RETURN jsonb_build_object(
    'company_name', v_row.company_name,
    'company_tagline', v_row.company_tagline,
    'company_logo_url', v_row.company_logo_url,
    'company_email', v_row.company_email,
    'company_phone', v_row.company_phone,
    'company_address', v_row.company_address,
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

  RETURN jsonb_build_object(
    'id', v_row.id,
    'company_name', v_row.company_name,
    'company_tagline', v_row.company_tagline,
    'company_logo_url', v_row.company_logo_url,
    'company_email', v_row.company_email,
    'company_phone', v_row.company_phone,
    'company_address', v_row.company_address,
    'document_header_subtitle', v_row.document_header_subtitle,
    'document_footer_text', v_row.document_footer_text,
    'include_logo_in_documents', v_row.include_logo_in_documents,
    'system_timezone', v_row.system_timezone,
    'date_format', v_row.date_format,
    'email_notifications_enabled', v_row.email_notifications_enabled,
    'slack_notifications_enabled', v_row.slack_notifications_enabled,
    'notification_event_preferences', v_row.notification_event_preferences,
    'overdue_reminder_enabled', v_row.overdue_reminder_enabled,
    'overdue_reminder_interval_hours', v_row.overdue_reminder_interval_hours,
    'overdue_due_soon_days', v_row.overdue_due_soon_days,
    'updated_by', v_row.updated_by,
    'updated_by_name', v_row.updated_by_name,
    'updated_at', v_row.updated_at
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.update_system_settings_phase5(p_payload jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = tcems_private, public
AS $$
DECLARE
  v_actor public.employees;
  v_old public.system_settings;
  v_new public.system_settings;
  v_payload jsonb := COALESCE(p_payload, '{}'::jsonb);

  v_company_name text;
  v_company_tagline text;
  v_company_logo_url text;
  v_company_email text;
  v_company_phone text;
  v_company_address text;
  v_doc_subtitle text;
  v_doc_footer text;
  v_include_logo boolean;
  v_timezone text;
  v_date_format text;
  v_email_enabled boolean;
  v_slack_enabled boolean;
  v_event_prefs jsonb;
  v_overdue_enabled boolean;
  v_overdue_interval integer;
  v_due_soon_days integer;
  v_pref_key text;
  v_pref_val jsonb;
BEGIN
  v_actor := tcems_private.assert_authenticated_employee_context();

  IF v_actor.role <> 'Administrator' THEN
    RAISE EXCEPTION 'Permission denied: only Administrators can update system settings.';
  END IF;

  SELECT * INTO v_old
  FROM public.system_settings
  WHERE id = 1
  FOR UPDATE;

  IF v_old IS NULL THEN
    PERFORM set_config('tcems.settings_rpc_active', 'true', true);
    INSERT INTO public.system_settings (id) VALUES (1) ON CONFLICT (id) DO NOTHING;
    SELECT * INTO v_old FROM public.system_settings WHERE id = 1 FOR UPDATE;
  END IF;

  v_company_name := trim(COALESCE(v_payload->>'company_name', v_old.company_name));
  v_company_tagline := trim(COALESCE(v_payload->>'company_tagline', v_old.company_tagline));
  v_company_logo_url := trim(COALESCE(v_payload->>'company_logo_url', v_old.company_logo_url));
  v_company_email := trim(COALESCE(v_payload->>'company_email', v_old.company_email));
  v_company_phone := trim(COALESCE(v_payload->>'company_phone', v_old.company_phone));
  v_company_address := trim(COALESCE(v_payload->>'company_address', v_old.company_address));
  v_doc_subtitle := trim(COALESCE(v_payload->>'document_header_subtitle', v_old.document_header_subtitle));
  v_doc_footer := trim(COALESCE(v_payload->>'document_footer_text', v_old.document_footer_text));

  v_include_logo := CASE
    WHEN v_payload ? 'include_logo_in_documents' AND jsonb_typeof(v_payload->'include_logo_in_documents') = 'boolean'
      THEN (v_payload->>'include_logo_in_documents')::boolean
    ELSE v_old.include_logo_in_documents
  END;

  v_timezone := trim(COALESCE(v_payload->>'system_timezone', v_old.system_timezone));
  v_date_format := trim(COALESCE(v_payload->>'date_format', v_old.date_format));

  v_email_enabled := CASE
    WHEN v_payload ? 'email_notifications_enabled' AND jsonb_typeof(v_payload->'email_notifications_enabled') = 'boolean'
      THEN (v_payload->>'email_notifications_enabled')::boolean
    ELSE v_old.email_notifications_enabled
  END;

  v_slack_enabled := CASE
    WHEN v_payload ? 'slack_notifications_enabled' AND jsonb_typeof(v_payload->'slack_notifications_enabled') = 'boolean'
      THEN (v_payload->>'slack_notifications_enabled')::boolean
    ELSE v_old.slack_notifications_enabled
  END;

  v_overdue_enabled := CASE
    WHEN v_payload ? 'overdue_reminder_enabled' AND jsonb_typeof(v_payload->'overdue_reminder_enabled') = 'boolean'
      THEN (v_payload->>'overdue_reminder_enabled')::boolean
    ELSE v_old.overdue_reminder_enabled
  END;

  v_overdue_interval := COALESCE((v_payload->>'overdue_reminder_interval_hours')::integer, v_old.overdue_reminder_interval_hours);
  v_due_soon_days := COALESCE((v_payload->>'overdue_due_soon_days')::integer, v_old.overdue_due_soon_days);

  IF length(v_company_name) < 2 OR length(v_company_name) > 120 THEN
    RAISE EXCEPTION 'Company name must be between 2 and 120 characters.';
  END IF;
  IF length(v_company_tagline) < 2 OR length(v_company_tagline) > 140 THEN
    RAISE EXCEPTION 'Company tagline must be between 2 and 140 characters.';
  END IF;
  IF NOT tcems_private.is_safe_logo_url(v_company_logo_url) THEN
    RAISE EXCEPTION 'Invalid company logo URL. Use a safe HTTPS image URL, /assets/ path, or raster PNG/JPEG/WEBP data URL (SVG and scriptable URLs are blocked).';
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
  IF v_date_format NOT IN ('YYYY-MM-DD', 'DD/MM/YYYY', 'MM/DD/YYYY') THEN
    RAISE EXCEPTION 'Unsupported date format: %. Allowed: YYYY-MM-DD, DD/MM/YYYY, MM/DD/YYYY.', v_date_format;
  END IF;
  IF v_overdue_interval < 1 OR v_overdue_interval > 720 THEN
    RAISE EXCEPTION 'Overdue reminder interval must be between 1 and 720 hours.';
  END IF;
  IF v_due_soon_days < 0 OR v_due_soon_days > 30 THEN
    RAISE EXCEPTION 'Due-soon lead time must be between 0 and 30 days.';
  END IF;

  -- Merge and strictly validate notification_event_preferences booleans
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
      IF jsonb_typeof(v_pref_val) <> 'boolean' THEN
        RAISE EXCEPTION 'Notification preference value for % must be boolean.', v_pref_key;
      END IF;
      v_event_prefs := jsonb_set(v_event_prefs, ARRAY[v_pref_key], v_pref_val, true);
    END LOOP;
  END IF;

  PERFORM set_config('tcems.settings_rpc_active', 'true', true);
  BEGIN
    UPDATE public.system_settings
    SET company_name = v_company_name,
        company_tagline = v_company_tagline,
        company_logo_url = v_company_logo_url,
        company_email = v_company_email,
        company_phone = v_company_phone,
        company_address = v_company_address,
        document_header_subtitle = v_doc_subtitle,
        document_footer_text = v_doc_footer,
        include_logo_in_documents = v_include_logo,
        system_timezone = v_timezone,
        date_format = v_date_format,
        email_notifications_enabled = v_email_enabled,
        slack_notifications_enabled = v_slack_enabled,
        notification_event_preferences = v_event_prefs,
        overdue_reminder_enabled = v_overdue_enabled,
        overdue_reminder_interval_hours = v_overdue_interval,
        overdue_due_soon_days = v_due_soon_days,
        updated_by = v_actor.id,
        updated_by_name = v_actor.full_name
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
      format('Updated corporate system settings (Timezone: %s, Email: %s, Slack: %s).', v_timezone, v_email_enabled, v_slack_enabled),
      jsonb_build_object(
        'company_name', v_old.company_name,
        'system_timezone', v_old.system_timezone,
        'email_notifications_enabled', v_old.email_notifications_enabled,
        'slack_notifications_enabled', v_old.slack_notifications_enabled,
        'overdue_reminder_enabled', v_old.overdue_reminder_enabled,
        'overdue_reminder_interval_hours', v_old.overdue_reminder_interval_hours
      ),
      jsonb_build_object(
        'company_name', v_new.company_name,
        'system_timezone', v_new.system_timezone,
        'email_notifications_enabled', v_new.email_notifications_enabled,
        'slack_notifications_enabled', v_new.slack_notifications_enabled,
        'overdue_reminder_enabled', v_new.overdue_reminder_enabled,
        'overdue_reminder_interval_hours', v_new.overdue_reminder_interval_hours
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
    'company_tagline', v_new.company_tagline,
    'company_logo_url', v_new.company_logo_url,
    'company_email', v_new.company_email,
    'company_phone', v_new.company_phone,
    'company_address', v_new.company_address,
    'document_header_subtitle', v_new.document_header_subtitle,
    'document_footer_text', v_new.document_footer_text,
    'include_logo_in_documents', v_new.include_logo_in_documents,
    'system_timezone', v_new.system_timezone,
    'date_format', v_new.date_format,
    'email_notifications_enabled', v_new.email_notifications_enabled,
    'slack_notifications_enabled', v_new.slack_notifications_enabled,
    'notification_event_preferences', v_new.notification_event_preferences,
    'overdue_reminder_enabled', v_new.overdue_reminder_enabled,
    'overdue_reminder_interval_hours', v_new.overdue_reminder_interval_hours,
    'overdue_due_soon_days', v_new.overdue_due_soon_days,
    'updated_by', v_new.updated_by,
    'updated_by_name', v_new.updated_by_name,
    'updated_at', v_new.updated_at
  );
END;
$$;

-- 6. Guarded Administrator-Authorized Test Data Cleanup RPCs
--    Never auto-deletes any record. Only inspects or cleans explicit test-prefixed
--    fixture rows (plus optional operational workflow rows when Administrator
--    passes explicit confirmation phrase 'DELETE_TEST_DATA_CONFIRMED').
--    Departments, Administrator accounts, schema definitions, and immutable audit logs
--    are always preserved.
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
BEGIN
  v_actor := tcems_private.assert_authenticated_employee_context();

  IF v_actor.role <> 'Administrator' THEN
    RAISE EXCEPTION 'Permission denied: cleanup inspection is restricted to Administrators.';
  END IF;

  SELECT COUNT(*)::integer INTO v_test_employees
  FROM public.employees e
  WHERE e.role <> 'Administrator'
    AND e.id <> v_actor.id
    AND (
      e.email ~* '(@tcems-test\.|@example\.|@test\.local$)'
      OR e.employee_code ~* '^(TEST-|TST-|P[1-5]-)'
    );

  SELECT COUNT(*)::integer INTO v_test_equipment_items
  FROM public.equipment_items ei
  WHERE ei.kit_serial_number ~* '^(TEST-|KIT-P[0-9]-|P[0-9]-TEST)'
     OR ei.notes ~* '\[TEST_FIXTURE\]';

  SELECT COUNT(*)::integer INTO v_test_requests
  FROM public.equipment_requests r
  WHERE r.client_or_recipient ~* '^(TEST|Test Fixture|Phase [0-9] Verification)'
     OR r.additional_notes ~* '\[TEST_FIXTURE\]';

  SELECT COUNT(*)::integer INTO v_test_gate_passes
  FROM public.digital_gate_passes g
  JOIN public.equipment_requests r ON r.id = g.request_id
  WHERE r.client_or_recipient ~* '^(TEST|Test Fixture|Phase [0-9] Verification)'
     OR r.additional_notes ~* '\[TEST_FIXTURE\]';

  SELECT COUNT(*)::integer INTO v_test_returns
  FROM public.equipment_returns er
  JOIN public.equipment_requests r ON r.id = er.request_id
  WHERE r.client_or_recipient ~* '^(TEST|Test Fixture|Phase [0-9] Verification)'
     OR r.additional_notes ~* '\[TEST_FIXTURE\]';

  SELECT COUNT(*)::integer INTO v_test_installations
  FROM public.equipment_installations inst
  JOIN public.equipment_requests r ON r.id = inst.request_id
  WHERE r.client_or_recipient ~* '^(TEST|Test Fixture|Phase [0-9] Verification)'
     OR r.additional_notes ~* '\[TEST_FIXTURE\]';

  RETURN jsonb_build_object(
    'matched_test_employees', v_test_employees,
    'matched_test_equipment_items', v_test_equipment_items,
    'matched_test_requests', v_test_requests,
    'matched_test_gate_passes', v_test_gate_passes,
    'matched_test_returns', v_test_returns,
    'matched_test_installations', v_test_installations,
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
BEGIN
  v_actor := tcems_private.assert_authenticated_employee_context();

  IF v_actor.role <> 'Administrator' THEN
    RAISE EXCEPTION 'Permission denied: only Administrators can execute authorized test-data cleanup.';
  END IF;

  IF p_confirmation_phrase IS DISTINCT FROM 'DELETE_TEST_DATA_CONFIRMED' THEN
    RAISE EXCEPTION 'Cleanup aborted: exact authorization phrase DELETE_TEST_DATA_CONFIRMED is required.';
  END IF;

  -- Safely clean test-flagged external notification delivery logs and read test notifications
  DELETE FROM public.notification_deliveries
  WHERE event_type = 'TEST_DELIVERY'
     OR (payload->>'is_test')::boolean IS TRUE;
  GET DIAGNOSTICS v_deleted_deliveries = ROW_COUNT;

  DELETE FROM public.notifications
  WHERE is_read = true
    AND title ILIKE '[TEST]%';
  GET DIAGNOSTICS v_deleted_notifications = ROW_COUNT;

  -- Safely deactivate explicitly marked sandbox/test accounts without breaking FK referential integrity
  UPDATE public.employees
  SET status = 'deactivated',
      deactivated_at = now(),
      deactivated_by = v_actor.id
  WHERE role <> 'Administrator'
    AND id <> v_actor.id
    AND status = 'active'
    AND (
      email ~* '(@tcems-test\.|@example\.|@test\.local$)'
      OR employee_code ~* '^(TEST-|TST-|P[1-5]-)'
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

  RETURN jsonb_build_object(
    'deleted_test_deliveries', v_deleted_deliveries,
    'deleted_read_test_notifications', v_deleted_notifications,
    'deactivated_test_accounts', v_deactivated_test_employees,
    'audit_logs_preserved', true
  );
END;
$$;

-- 7. Update audit event categorization to classify Phase 5 governance actions cleanly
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

-- 8. Row Level Security Policies for Phase 5 Tables
ALTER TABLE public.system_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.notification_deliveries ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Active employees can read system settings" ON public.system_settings;
CREATE POLICY "Active employees can read system settings"
  ON public.system_settings
  FOR SELECT
  TO authenticated
  USING (tcems_private.is_active_employee());

DROP POLICY IF EXISTS "Block direct client writes to system settings" ON public.system_settings;
CREATE POLICY "Block direct client writes to system settings"
  ON public.system_settings
  FOR ALL
  TO authenticated
  USING (false)
  WITH CHECK (false);

-- Note: Combine SELECT allowance cleanly so SELECT policy takes precedence via permissive OR
DROP POLICY IF EXISTS "Block direct client writes to system settings" ON public.system_settings;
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

-- Notification deliveries: Administrators only (read-only via RLS; written strictly by service_role)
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

-- 9. Strict Grants
REVOKE ALL ON public.system_settings FROM PUBLIC, anon;
REVOKE ALL ON public.notification_deliveries FROM PUBLIC, anon;

GRANT SELECT ON public.system_settings TO authenticated;
GRANT SELECT ON public.notification_deliveries TO authenticated;

GRANT ALL ON public.system_settings TO service_role;
GRANT ALL ON public.notification_deliveries TO service_role;

REVOKE ALL ON FUNCTION tcems_private.is_safe_logo_url(text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION tcems_private.enforce_system_settings_write_guard() FROM PUBLIC, anon, authenticated;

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
