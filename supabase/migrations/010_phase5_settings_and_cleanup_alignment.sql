-- ============================================================================
-- T-Connect Equipment Management System (TCEMS)
-- Incremental Migration 010: Phase 5 Settings, Notification Ledger & Cleanup
-- Alignment + Trigger DELETE Guard Fixes
-- ============================================================================
-- Preserves all existing Phase 1–5 schemas, migrations 001–009, records,
-- inventory balances, RLS policies, grants, and immutable audit logs.
--
-- Corrective fixes applied:
--   1. Align public.system_settings & public.notification_deliveries columns
--      with backend/UI contracts (company_short_name, company_website,
--      overdue_reminder_frequency_hours, overdue_escalation_days,
--      updated_by_email; record_ref, title, summary).
--   2. Fix BEFORE DELETE trigger return values in enforce_notification_write_guard()
--      and enforce_system_settings_write_guard() (returning OLD / protecting
--      singleton id = 1 against deletion).
--   3. Align update_system_settings_phase5(p_updates jsonb) signature and
--      support structured {in_app, email, slack} event preferences cleanly.
--   4. Harden admin_preview_test_data_cleanup_phase5() and
--      admin_execute_test_data_cleanup_phase5() against overly broad employee/
--      client matching, malformed JSON booleans, and notification DELETE guard.
-- ============================================================================

-- 1. Align public.system_settings columns idempotently
ALTER TABLE public.system_settings
  ADD COLUMN IF NOT EXISTS company_short_name text NOT NULL DEFAULT 'T-Connect (TCEMS)',
  ADD COLUMN IF NOT EXISTS company_website text NOT NULL DEFAULT '',
  ADD COLUMN IF NOT EXISTS overdue_reminder_frequency_hours integer NOT NULL DEFAULT 24,
  ADD COLUMN IF NOT EXISTS overdue_escalation_days integer NOT NULL DEFAULT 7,
  ADD COLUMN IF NOT EXISTS updated_by_email text NOT NULL DEFAULT '';

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.system_settings'::regclass
      AND conname = 'system_settings_overdue_reminder_frequency_hours_check'
  ) THEN
    ALTER TABLE public.system_settings
      ADD CONSTRAINT system_settings_overdue_reminder_frequency_hours_check
      CHECK (overdue_reminder_frequency_hours BETWEEN 1 AND 720);
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.system_settings'::regclass
      AND conname = 'system_settings_overdue_escalation_days_check'
  ) THEN
    ALTER TABLE public.system_settings
      ADD CONSTRAINT system_settings_overdue_escalation_days_check
      CHECK (overdue_escalation_days BETWEEN 1 AND 90);
  END IF;
END $$;

-- 2. Align public.notification_deliveries columns idempotently
ALTER TABLE public.notification_deliveries
  ADD COLUMN IF NOT EXISTS record_ref text NOT NULL DEFAULT '',
  ADD COLUMN IF NOT EXISTS title text NOT NULL DEFAULT '',
  ADD COLUMN IF NOT EXISTS summary text NOT NULL DEFAULT '';

UPDATE public.notification_deliveries
SET record_ref = COALESCE(NULLIF(record_ref, ''), request_ref, ''),
    title = COALESCE(NULLIF(title, ''), subject, '')
WHERE record_ref = '' OR title = '';

-- 3. Fix BEFORE DELETE handling in enforce_notification_write_guard & enforce_system_settings_write_guard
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

  -- Active recipients may only mark their own notifications as read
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

REVOKE ALL ON FUNCTION tcems_private.enforce_notification_write_guard() FROM PUBLIC, anon, authenticated;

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

REVOKE ALL ON FUNCTION tcems_private.enforce_system_settings_write_guard() FROM PUBLIC, anon, authenticated;

-- 4. Safe website URL validator + normalize singleton row id=1 defaults safely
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

REVOKE ALL ON FUNCTION tcems_private.is_safe_website_url(text) FROM PUBLIC, anon, authenticated;

DO $$
DECLARE
  v_prefs jsonb;
  v_norm jsonb := '{}'::jsonb;
  v_k text;
  v_v jsonb;
BEGIN
  PERFORM set_config('tcems.settings_rpc_active', 'true', true);

  SELECT notification_event_preferences INTO v_prefs
  FROM public.system_settings
  WHERE id = 1;

  IF v_prefs IS NOT NULL THEN
    FOR v_k, v_v IN SELECT key, value FROM jsonb_each(v_prefs)
    LOOP
      IF jsonb_typeof(v_v) = 'boolean' THEN
        v_norm := jsonb_set(
          v_norm,
          ARRAY[v_k],
          jsonb_build_object('in_app', (v_v #>> '{}')::boolean, 'email', (v_v #>> '{}')::boolean, 'slack', (v_v #>> '{}')::boolean),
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

    UPDATE public.system_settings
    SET notification_event_preferences = v_norm,
        overdue_reminder_frequency_hours = COALESCE(overdue_reminder_interval_hours, overdue_reminder_frequency_hours, 24),
        company_short_name = COALESCE(NULLIF(trim(company_short_name), ''), 'T-Connect (TCEMS)')
    WHERE id = 1;
  END IF;

  PERFORM set_config('tcems.settings_rpc_active', '', true);
EXCEPTION
  WHEN OTHERS THEN
    PERFORM set_config('tcems.settings_rpc_active', '', true);
    RAISE;
END $$;

-- 5. Align branding & settings RPCs with full contract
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
    ELSE v_old.overdue_reminder_enabled
  END;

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
  IF v_date_format NOT IN ('YYYY-MM-DD', 'DD/MM/YYYY', 'MM/DD/YYYY') THEN
    RAISE EXCEPTION 'Unsupported date format: %. Allowed: YYYY-MM-DD, DD/MM/YYYY, MM/DD/YYYY.', v_date_format;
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

  -- Merge & validate notification_event_preferences (accepts {in_app, email, slack} objects or booleans)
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
      format('Updated corporate system settings (Timezone: %s, Email: %s, Slack: %s).', v_timezone, v_email_enabled, v_slack_enabled),
      jsonb_build_object(
        'company_name', v_old.company_name,
        'company_short_name', v_old.company_short_name,
        'system_timezone', v_old.system_timezone,
        'email_notifications_enabled', v_old.email_notifications_enabled,
        'slack_notifications_enabled', v_old.slack_notifications_enabled,
        'overdue_reminder_frequency_hours', v_old.overdue_reminder_frequency_hours,
        'overdue_escalation_days', v_old.overdue_escalation_days
      ),
      jsonb_build_object(
        'company_name', v_new.company_name,
        'company_short_name', v_new.company_short_name,
        'system_timezone', v_new.system_timezone,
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

-- 6. Harden & align Test Data Cleanup Preview & Execution RPCs
--    Strict matching prevents matching genuine employees (e.g. P1-001) or
--    genuine clients (e.g. Testimony Ltd) and guarantees the executing
--    Administrator and all Administrators remain strictly protected.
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

  -- Safely clean explicitly test-flagged delivery logs
  DELETE FROM public.notification_deliveries
  WHERE event_type IN ('TEST_DELIVERY', 'NOTIFICATION_TEST_SENT')
     OR (
       jsonb_typeof(payload->'is_test') = 'boolean'
       AND (payload->'is_test')::boolean IS TRUE
     );
  GET DIAGNOSTICS v_deleted_deliveries = ROW_COUNT;

  -- Enter authorized workflow tx context so trg_notifications_write_guard allows test cleanup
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

  -- Safely deactivate strictly test-marked sandbox accounts (never Administrators, never caller, never broad P1-001 codes)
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

-- 7. Re-assert least-privilege grants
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
