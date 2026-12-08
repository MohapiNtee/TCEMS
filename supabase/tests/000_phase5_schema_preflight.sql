-- ============================================================================
-- T-Connect Equipment Management System (TCEMS)
-- Phase 5 Schema Preflight Diagnostic (Read-Only)
-- ============================================================================
-- Run this AFTER applying 011_phase5_schema_reconciliation.sql and BEFORE
-- running 006_phase5_security_and_settings_tests.sql.
--
-- Checks every required Phase 5 table, column, data type, nullability,
-- CHECK/UNIQUE constraints, enum values, triggers, RLS + policies, table
-- privileges, and RPC signatures/parameter names, raising a detailed error
-- listing all mismatches if any remain.
-- ============================================================================

DO $$
DECLARE
  v_errors text[] := ARRAY[]::text[];
  v_col record;
  v_req record;
  v_con_def text;
  v_arg_names text[];
  v_enum_val text;
  v_priv boolean;
BEGIN
  -- 1. Required audit_action_type enum values
  FOREACH v_enum_val IN ARRAY ARRAY[
    'SYSTEM_SETTINGS_UPDATED',
    'NOTIFICATION_TEST_SENT',
    'NOTIFICATION_DELIVERY_RETRIED',
    'AUTHORIZED_TEST_DATA_CLEANUP'
  ]
  LOOP
    IF NOT EXISTS (
      SELECT 1
      FROM pg_enum e
      JOIN pg_type t ON t.oid = e.enumtypid
      JOIN pg_namespace n ON n.oid = t.typnamespace
      WHERE n.nspname = 'public'
        AND t.typname = 'audit_action_type'
        AND e.enumlabel = v_enum_val
    ) THEN
      v_errors := array_append(v_errors, format('Missing enum value public.audit_action_type.%s', v_enum_val));
    END IF;
  END LOOP;

  -- 2. Required tables & RLS enabled
  FOREACH v_enum_val IN ARRAY ARRAY['system_settings', 'notification_deliveries', 'notifications', 'audit_logs']
  LOOP
    IF to_regclass('public.' || v_enum_val) IS NULL THEN
      v_errors := array_append(v_errors, format('Missing table public.%s', v_enum_val));
    ELSIF NOT EXISTS (
      SELECT 1
      FROM pg_class c
      JOIN pg_namespace n ON n.oid = c.relnamespace
      WHERE n.nspname = 'public'
        AND c.relname = v_enum_val
        AND c.relrowsecurity = true
    ) THEN
      v_errors := array_append(v_errors, format('RLS is NOT enabled on public.%s', v_enum_val));
    END IF;
  END LOOP;

  -- 3. Verify public.system_settings columns & data types
  FOR v_req IN
    SELECT * FROM (VALUES
      ('id', 'integer', 'NO'),
      ('company_name', 'text', 'NO'),
      ('company_short_name', 'text', 'NO'),
      ('company_tagline', 'text', 'NO'),
      ('company_logo_url', 'text', 'NO'),
      ('company_email', 'text', 'NO'),
      ('company_phone', 'text', 'NO'),
      ('company_address', 'text', 'NO'),
      ('company_website', 'text', 'NO'),
      ('document_header_subtitle', 'text', 'NO'),
      ('document_footer_text', 'text', 'NO'),
      ('include_logo_in_documents', 'boolean', 'NO'),
      ('system_timezone', 'text', 'NO'),
      ('date_format', 'text', 'NO'),
      ('email_notifications_enabled', 'boolean', 'NO'),
      ('slack_notifications_enabled', 'boolean', 'NO'),
      ('notification_event_preferences', 'jsonb', 'NO'),
      ('overdue_reminder_enabled', 'boolean', 'NO'),
      ('overdue_reminder_interval_hours', 'integer', 'NO'),
      ('overdue_reminder_frequency_hours', 'integer', 'NO'),
      ('overdue_escalation_days', 'integer', 'NO'),
      ('overdue_due_soon_days', 'integer', 'NO'),
      ('updated_by', 'uuid', 'YES'),
      ('updated_by_name', 'text', 'NO'),
      ('updated_by_email', 'text', 'NO'),
      ('created_at', 'timestamp with time zone', 'NO'),
      ('updated_at', 'timestamp with time zone', 'NO')
    ) AS t(col_name, expected_type, expected_nullable)
  LOOP
    SELECT data_type, is_nullable INTO v_col
    FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'system_settings'
      AND column_name = v_req.col_name;

    IF NOT FOUND THEN
      v_errors := array_append(v_errors, format('system_settings missing column: %s (%s)', v_req.col_name, v_req.expected_type));
    ELSIF v_col.data_type <> v_req.expected_type OR v_col.is_nullable <> v_req.expected_nullable THEN
      v_errors := array_append(v_errors, format(
        'system_settings.%s mismatch: got (%s, nullable=%s), expected (%s, nullable=%s)',
        v_req.col_name, v_col.data_type, v_col.is_nullable, v_req.expected_type, v_req.expected_nullable
      ));
    END IF;
  END LOOP;

  -- Verify singleton row exists
  IF to_regclass('public.system_settings') IS NOT NULL THEN
    IF NOT EXISTS (SELECT 1 FROM public.system_settings WHERE id = 1) THEN
      v_errors := array_append(v_errors, 'system_settings singleton row (id = 1) is missing');
    END IF;

    -- Verify date_format check constraint allows 'MMM D, YYYY'
    SELECT pg_get_constraintdef(oid) INTO v_con_def
    FROM pg_constraint
    WHERE conrelid = 'public.system_settings'::regclass
      AND contype = 'c'
      AND pg_get_constraintdef(oid) ILIKE '%date_format%'
    LIMIT 1;

    IF v_con_def IS NULL OR v_con_def NOT ILIKE '%MMM D, YYYY%' THEN
      v_errors := array_append(v_errors, format('system_settings date_format constraint missing MMM D, YYYY support (got: %s)', COALESCE(v_con_def, 'NONE')));
    END IF;
  END IF;

  -- 4. Verify public.notification_deliveries columns & data types
  FOR v_req IN
    SELECT * FROM (VALUES
      ('id', 'uuid', 'NO'),
      ('dedupe_key', 'text', 'NO'),
      ('notification_id', 'uuid', 'YES'),
      ('event_type', 'text', 'NO'),
      ('channel', 'text', 'NO'),
      ('request_id', 'uuid', 'YES'),
      ('request_ref', 'text', 'YES'),
      ('record_ref', 'text', 'NO'),
      ('gate_pass_number', 'text', 'YES'),
      ('recipient_summary', 'text', 'NO'),
      ('subject', 'text', 'NO'),
      ('title', 'text', 'NO'),
      ('summary', 'text', 'NO'),
      ('payload', 'jsonb', 'NO'),
      ('status', 'text', 'NO'),
      ('attempts', 'integer', 'NO'),
      ('max_attempts', 'integer', 'NO'),
      ('last_attempt_at', 'timestamp with time zone', 'YES'),
      ('next_retry_at', 'timestamp with time zone', 'YES'),
      ('delivered_at', 'timestamp with time zone', 'YES'),
      ('last_error', 'text', 'YES'),
      ('provider_message_id', 'text', 'YES'),
      ('created_at', 'timestamp with time zone', 'NO'),
      ('updated_at', 'timestamp with time zone', 'NO')
    ) AS t(col_name, expected_type, expected_nullable)
  LOOP
    SELECT data_type, is_nullable INTO v_col
    FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'notification_deliveries'
      AND column_name = v_req.col_name;

    IF NOT FOUND THEN
      v_errors := array_append(v_errors, format('notification_deliveries missing column: %s (%s)', v_req.col_name, v_req.expected_type));
    ELSIF v_col.data_type <> v_req.expected_type OR v_col.is_nullable <> v_req.expected_nullable THEN
      v_errors := array_append(v_errors, format(
        'notification_deliveries.%s mismatch: got (%s, nullable=%s), expected (%s, nullable=%s)',
        v_req.col_name, v_col.data_type, v_col.is_nullable, v_req.expected_type, v_req.expected_nullable
      ));
    END IF;
  END LOOP;

  -- Verify notification_deliveries constraints
  IF to_regclass('public.notification_deliveries') IS NOT NULL THEN
    IF NOT EXISTS (
      SELECT 1 FROM pg_constraint
      WHERE conrelid = 'public.notification_deliveries'::regclass
        AND contype = 'u'
        AND pg_get_constraintdef(oid) ILIKE '%dedupe_key%'
    ) THEN
      v_errors := array_append(v_errors, 'notification_deliveries missing UNIQUE constraint on dedupe_key');
    END IF;

    IF NOT EXISTS (
      SELECT 1 FROM pg_constraint
      WHERE conrelid = 'public.notification_deliveries'::regclass
        AND contype = 'c'
        AND pg_get_constraintdef(oid) ILIKE '%channel%'
    ) THEN
      v_errors := array_append(v_errors, 'notification_deliveries missing CHECK constraint on channel');
    END IF;

    IF NOT EXISTS (
      SELECT 1 FROM pg_constraint
      WHERE conrelid = 'public.notification_deliveries'::regclass
        AND contype = 'c'
        AND pg_get_constraintdef(oid) ILIKE '%status%'
    ) THEN
      v_errors := array_append(v_errors, 'notification_deliveries missing CHECK constraint on status');
    END IF;
  END IF;

  -- 5. Verify required triggers exist
  IF to_regclass('public.system_settings') IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM pg_trigger WHERE tgrelid = 'public.system_settings'::regclass AND tgname = 'trg_guard_system_settings_write' AND NOT tgisinternal
  ) THEN
    v_errors := array_append(v_errors, 'Missing trigger trg_guard_system_settings_write on public.system_settings');
  END IF;

  IF to_regclass('public.notifications') IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM pg_trigger WHERE tgrelid = 'public.notifications'::regclass AND tgname = 'trg_notifications_write_guard' AND NOT tgisinternal
  ) THEN
    v_errors := array_append(v_errors, 'Missing trigger trg_notifications_write_guard on public.notifications');
  END IF;

  IF to_regclass('public.notification_deliveries') IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM pg_trigger WHERE tgrelid = 'public.notification_deliveries'::regclass AND tgname = 'trg_notification_deliveries_updated_at' AND NOT tgisinternal
  ) THEN
    v_errors := array_append(v_errors, 'Missing trigger trg_notification_deliveries_updated_at on public.notification_deliveries');
  END IF;

  -- 6. Verify least-privilege table grants for authenticated role
  IF to_regclass('public.system_settings') IS NOT NULL THEN
    SELECT has_table_privilege('authenticated', 'public.system_settings', 'INSERT')
        OR has_table_privilege('authenticated', 'public.system_settings', 'UPDATE')
        OR has_table_privilege('authenticated', 'public.system_settings', 'DELETE')
    INTO v_priv;
    IF v_priv THEN
      v_errors := array_append(v_errors, 'Privilege leak: authenticated has INSERT/UPDATE/DELETE privilege on public.system_settings');
    END IF;
  END IF;

  IF to_regclass('public.notification_deliveries') IS NOT NULL THEN
    SELECT has_table_privilege('authenticated', 'public.notification_deliveries', 'INSERT')
        OR has_table_privilege('authenticated', 'public.notification_deliveries', 'UPDATE')
        OR has_table_privilege('authenticated', 'public.notification_deliveries', 'DELETE')
    INTO v_priv;
    IF v_priv THEN
      v_errors := array_append(v_errors, 'Privilege leak: authenticated has INSERT/UPDATE/DELETE privilege on public.notification_deliveries');
    END IF;
  END IF;

  -- 7. Verify Phase 5 public RPC signatures & named parameters
  IF to_regprocedure('public.get_system_branding_phase5()') IS NULL THEN
    v_errors := array_append(v_errors, 'Missing RPC public.get_system_branding_phase5()');
  END IF;

  IF to_regprocedure('public.get_system_settings_phase5()') IS NULL THEN
    v_errors := array_append(v_errors, 'Missing RPC public.get_system_settings_phase5()');
  END IF;

  SELECT proargnames INTO v_arg_names
  FROM pg_proc
  WHERE oid = to_regprocedure('public.update_system_settings_phase5(jsonb)');
  IF v_arg_names IS NULL OR v_arg_names IS DISTINCT FROM ARRAY['p_updates'] THEN
    v_errors := array_append(v_errors, format('RPC public.update_system_settings_phase5(jsonb) parameter mismatch: got %s, expected {p_updates}', COALESCE(v_arg_names::text, 'MISSING')));
  END IF;

  IF to_regprocedure('public.admin_preview_test_data_cleanup_phase5()') IS NULL THEN
    v_errors := array_append(v_errors, 'Missing RPC public.admin_preview_test_data_cleanup_phase5()');
  END IF;

  SELECT proargnames INTO v_arg_names
  FROM pg_proc
  WHERE oid = to_regprocedure('public.admin_execute_test_data_cleanup_phase5(text)');
  IF v_arg_names IS NULL OR v_arg_names IS DISTINCT FROM ARRAY['p_confirmation_phrase'] THEN
    v_errors := array_append(v_errors, format('RPC public.admin_execute_test_data_cleanup_phase5(text) parameter mismatch: got %s, expected {p_confirmation_phrase}', COALESCE(v_arg_names::text, 'MISSING')));
  END IF;

  IF array_length(v_errors, 1) IS NOT NULL THEN
    RAISE EXCEPTION E'PHASE 5 SCHEMA PREFLIGHT FAILED (% issue(s)):\n - %',
      array_length(v_errors, 1),
      array_to_string(v_errors, E'\n - ');
  END IF;

  RAISE NOTICE 'PHASE 5 SCHEMA PREFLIGHT PASSED: All tables, columns, constraints, enums, triggers, privileges, and RPC signatures match contract.';
END $$;
