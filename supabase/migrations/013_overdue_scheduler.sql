-- TCEMS Phase 6B: durable overdue reminder and escalation state.
-- Apply after 012; stop older application instances before deploying.
BEGIN;
CREATE TABLE IF NOT EXISTS tcems_private.overdue_reminder_state (
  request_id uuid NOT NULL REFERENCES public.equipment_requests(id) ON DELETE RESTRICT,
  approval_revision integer NOT NULL,
  expected_return_date date NOT NULL,
  reminder_seq integer NOT NULL DEFAULT 0 CHECK (reminder_seq >= 0),
  last_reminder_at timestamptz,
  escalated_at timestamptz,
  PRIMARY KEY (request_id, approval_revision, expected_return_date)
);
CREATE TABLE IF NOT EXISTS tcems_private.overdue_scheduler_health (
  id integer PRIMARY KEY CHECK (id = 1),
  last_success_at timestamptz NOT NULL,
  last_cycle_count integer NOT NULL,
  enabled_at_last_run boolean NOT NULL,
  last_run_source text NOT NULL
);
ALTER TABLE tcems_private.overdue_reminder_state ENABLE ROW LEVEL SECURITY;
ALTER TABLE tcems_private.overdue_scheduler_health ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON tcems_private.overdue_reminder_state, tcems_private.overdue_scheduler_health FROM PUBLIC, anon, authenticated, service_role;

-- Reuse the Phase 3 overdue rules, with local calendar date rather than UTC CURRENT_DATE.
CREATE OR REPLACE FUNCTION tcems_private.overdue_candidates_phase6(p_today date)
RETURNS TABLE(request_id uuid, request_ref text, requester_id uuid, department_id uuid,
              approval_revision integer, expected_return_date date, overdue_qty bigint)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = '' AS $$
  SELECT r.id, r.request_ref, r.requester_id, r.department_id, r.approval_revision,
         r.expected_return_date,
         sum(a.released_outstanding_qty + CASE
           WHEN r.purpose IN ('Trial/Demo','Repair/RMA','Other') OR r.commercial_status IN ('Trial','Rental')
           THEN a.installed_active_qty ELSE 0 END)
  FROM public.equipment_requests r
  JOIN public.equipment_request_allocations a ON a.request_id = r.id
    AND a.approval_revision = r.approval_revision AND a.allocation_status = 'Released'
  WHERE r.status = 'Released' AND r.expected_return_date < p_today
  GROUP BY r.id, r.request_ref, r.requester_id, r.department_id, r.approval_revision, r.expected_return_date
  HAVING sum(a.released_outstanding_qty + CASE
           WHEN r.purpose IN ('Trial/Demo','Repair/RMA','Other') OR r.commercial_status IN ('Trial','Rental')
           THEN a.installed_active_qty ELSE 0 END) > 0;
$$;

-- Called only from the authenticated legacy wrapper or the server-only scheduler.
-- No employee impersonation. One transaction persists reminder state, alerts, audit and outbox.
CREATE OR REPLACE FUNCTION tcems_private.run_overdue_scheduler_phase6(p_actor_id uuid, p_actor_email text, p_actor_role text, p_source text)
RETURNS integer LANGUAGE plpgsql SECURITY INVOKER SET search_path = '' AS $$
DECLARE
  s public.system_settings%ROWTYPE;
  r record;
  st tcems_private.overdue_reminder_state%ROWTYPE;
  recipient record;
  run_at timestamptz;
  today date;
  reminder_due boolean;
  escalation_due boolean;
  stage text;
  key_base text;
  msg_title text;
  msg_body text;
  cycles integer := 0;
  recipient_count integer;
  prefs jsonb;
BEGIN
  -- Both automatic and manual paths share this lock. No double scheduling across servers.
  IF NOT pg_try_advisory_xact_lock(672431, 13001) THEN RETURN 0; END IF;
  run_at := clock_timestamp();
  SELECT * INTO s FROM public.system_settings WHERE id = 1 FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Overdue scheduler: system settings missing'; END IF;
  today := (run_at AT TIME ZONE s.system_timezone)::date;
  prefs := s.notification_event_preferences->'RETURN_OVERDUE';
  IF s.overdue_reminder_enabled THEN
    PERFORM tcems_private.enter_workflow_rpc('scheduled_overdue_phase6');
    FOR r IN SELECT * FROM tcems_private.overdue_candidates_phase6(today) ORDER BY request_id LOOP
      -- Seed from legacy alert history to avoid replaying recent alerts after upgrade.
      INSERT INTO tcems_private.overdue_reminder_state(request_id, approval_revision, expected_return_date, last_reminder_at)
      VALUES (r.request_id, r.approval_revision, r.expected_return_date,
        (SELECT a.alerted_at FROM public.return_overdue_alerts a WHERE a.request_id = r.request_id AND a.expected_return_date = r.expected_return_date))
      ON CONFLICT DO NOTHING;
      SELECT * INTO STRICT st FROM tcems_private.overdue_reminder_state x
      WHERE x.request_id=r.request_id AND x.approval_revision=r.approval_revision AND x.expected_return_date=r.expected_return_date;
      reminder_due := st.last_reminder_at IS NULL OR st.last_reminder_at <= run_at - make_interval(hours => s.overdue_reminder_frequency_hours);
      escalation_due := st.escalated_at IS NULL AND today - r.expected_return_date >= s.overdue_escalation_days;
      IF NOT reminder_due AND NOT escalation_due THEN CONTINUE; END IF;
      INSERT INTO public.return_overdue_alerts(request_id,expected_return_date)
      VALUES(r.request_id,r.expected_return_date) ON CONFLICT DO NOTHING;
      -- A reminder cycle goes to the requester + stock; escalation goes to Finance + MD.
      FOREACH stage IN ARRAY ARRAY['reminder','escalation'] LOOP
        IF (stage='reminder' AND NOT reminder_due) OR (stage='escalation' AND NOT escalation_due) THEN CONTINUE; END IF;
        key_base := format('phase6:overdue:%s:%s:%s:%s:%s',r.request_id,r.approval_revision,r.expected_return_date,stage,
                           CASE WHEN stage='reminder' THEN st.reminder_seq+1 ELSE 1 END);
        msg_title := CASE WHEN stage='reminder' THEN 'Overdue equipment return: ' ELSE 'Management escalation: overdue equipment ' END || r.request_ref;
        msg_body := format('%s unit(s) remain outstanding for %s; expected return date %s (%s day(s) overdue). Review the current custody record in TCEMS.',
                           r.overdue_qty,r.request_ref,r.expected_return_date,today-r.expected_return_date);
        recipient_count := 0;
        FOR recipient IN SELECT e.id,e.email FROM public.employees e WHERE e.status='active' AND (
          (stage='reminder' AND (e.id=r.requester_id OR e.role='Stock Controller')) OR
          (stage='escalation' AND e.role IN ('Finance Manager','Managing Director'))
        ) ORDER BY e.id LOOP
          recipient_count := recipient_count + 1;
          IF prefs->'in_app' = 'true'::jsonb THEN
            PERFORM tcems_private.notify_single_recipient(recipient.id,'RETURN_OVERDUE',msg_title,msg_body,r.request_id,NULL);
          END IF;
          IF s.email_notifications_enabled AND prefs->'email' = 'true'::jsonb AND NULLIF(trim(recipient.email),'') IS NOT NULL THEN
            INSERT INTO public.notification_deliveries(dedupe_key,event_type,channel,request_id,record_ref,request_ref,title,subject,summary,recipient_summary,payload,status)
            VALUES(key_base||':email:'||recipient.id,'RETURN_OVERDUE','email',r.request_id,r.request_ref,r.request_ref,msg_title,msg_title,msg_body,recipient.email,
              jsonb_build_object('recipientEmails',jsonb_build_array(recipient.email),'overdueRevision',r.approval_revision,'overdueDate',r.expected_return_date,'overdueRecipientId',recipient.id,'overdueStage',stage),'pending')
            ON CONFLICT(dedupe_key) DO NOTHING;
          END IF;
        END LOOP;
        IF s.slack_notifications_enabled AND prefs->'slack' = 'true'::jsonb AND recipient_count > 0 THEN
          INSERT INTO public.notification_deliveries(dedupe_key,event_type,channel,request_id,record_ref,request_ref,title,subject,summary,recipient_summary,payload,status)
          VALUES(key_base||':slack','RETURN_OVERDUE','slack',r.request_id,r.request_ref,r.request_ref,msg_title,msg_title,msg_body,'Corporate Slack Channel',
            jsonb_build_object('overdueRevision',r.approval_revision,'overdueDate',r.expected_return_date,'overdueStage',stage),'pending')
          ON CONFLICT(dedupe_key) DO NOTHING;
        END IF;
        INSERT INTO public.audit_logs(actor_id,actor_email,actor_role,target_department_id,action,summary,new_values)
        VALUES(p_actor_id,p_actor_email,p_actor_role,r.department_id,'OVERDUE_RETURN_ALERTED',
          format('Overdue %s cycle recorded for %s; %s active recipient(s) eligible.',stage,r.request_ref,recipient_count),
          jsonb_build_object('request_ref',r.request_ref,'expected_return_date',r.expected_return_date,'overdue_qty',r.overdue_qty,'stage',stage,'source',p_source,'dedupe_prefix',key_base));
        cycles := cycles+1;
      END LOOP;
      UPDATE tcems_private.overdue_reminder_state x SET
        last_reminder_at=CASE WHEN reminder_due THEN run_at ELSE st.last_reminder_at END,
        reminder_seq=st.reminder_seq+CASE WHEN reminder_due THEN 1 ELSE 0 END,
        escalated_at=CASE WHEN escalation_due THEN run_at ELSE st.escalated_at END
      WHERE x.request_id=r.request_id AND x.approval_revision=r.approval_revision AND x.expected_return_date=r.expected_return_date;
    END LOOP;
    PERFORM tcems_private.exit_workflow_rpc();
  END IF;
  INSERT INTO tcems_private.overdue_scheduler_health(id,last_success_at,last_cycle_count,enabled_at_last_run,last_run_source)
  VALUES(1,clock_timestamp(),cycles,s.overdue_reminder_enabled,p_source)
  ON CONFLICT(id) DO UPDATE SET last_success_at=excluded.last_success_at,last_cycle_count=excluded.last_cycle_count,
    enabled_at_last_run=excluded.enabled_at_last_run,last_run_source=excluded.last_run_source;
  RETURN cycles;
END $$;

CREATE OR REPLACE FUNCTION public.run_overdue_scheduler_phase6()
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF current_setting('role',true) IS DISTINCT FROM 'service_role' THEN RAISE EXCEPTION 'Server scheduler role required' USING ERRCODE='42501'; END IF;
  RETURN tcems_private.run_overdue_scheduler_phase6(NULL,'system:overdue-scheduler','System','scheduled');
END $$;

-- Preserve the existing authenticated workflow RPC and its authorization guard.
CREATE OR REPLACE FUNCTION public.sync_overdue_return_notifications()
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE actor public.employees;
BEGIN
  actor := tcems_private.assert_authenticated_employee_context();
  RETURN tcems_private.run_overdue_scheduler_phase6(actor.id,actor.email,actor.role::text,'manual');
END $$;

-- Before dispatching a scheduled outbox entry, recheck that the request is still
-- overdue and (for email) that the intended recipient remains active and eligible.
CREATE OR REPLACE FUNCTION public.overdue_delivery_still_valid_phase6(p_delivery_id uuid,p_claim_token uuid)
RETURNS boolean LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE d public.notification_deliveries; s public.system_settings; today date;
BEGIN
  IF current_setting('role',true) IS DISTINCT FROM 'service_role' THEN RAISE EXCEPTION 'Server scheduler role required' USING ERRCODE='42501'; END IF;
  SELECT * INTO d FROM public.notification_deliveries WHERE id=p_delivery_id AND claim_token=p_claim_token;
  IF NOT FOUND OR d.event_type <> 'RETURN_OVERDUE' OR d.dedupe_key NOT LIKE 'phase6:overdue:%' THEN RETURN false; END IF;
  SELECT * INTO s FROM public.system_settings WHERE id=1;
  IF NOT FOUND OR NOT s.overdue_reminder_enabled THEN RETURN false; END IF;
  today := (statement_timestamp() AT TIME ZONE s.system_timezone)::date;
  RETURN EXISTS (
    SELECT 1 FROM tcems_private.overdue_candidates_phase6(today) r
    WHERE r.request_id=d.request_id AND r.approval_revision::text=d.payload->>'overdueRevision'
      AND r.expected_return_date::text=d.payload->>'overdueDate'
      AND (d.payload->>'overdueStage'='reminder' OR (d.payload->>'overdueStage'='escalation' AND today-r.expected_return_date>=s.overdue_escalation_days))
      AND (d.channel='slack' OR EXISTS (SELECT 1 FROM public.employees e WHERE e.id::text=d.payload->>'overdueRecipientId'
        AND e.status='active' AND e.email=d.payload->'recipientEmails'->>0
        AND ((d.payload->>'overdueStage'='reminder' AND (e.id=r.requester_id OR e.role='Stock Controller'))
          OR (d.payload->>'overdueStage'='escalation' AND e.role IN ('Finance Manager','Managing Director')))))
  );
END $$;
REVOKE ALL ON FUNCTION tcems_private.overdue_candidates_phase6(date), tcems_private.run_overdue_scheduler_phase6(uuid,text,text,text) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.run_overdue_scheduler_phase6(), public.overdue_delivery_still_valid_phase6(uuid,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.run_overdue_scheduler_phase6(), public.overdue_delivery_still_valid_phase6(uuid,uuid) TO service_role;
REVOKE ALL ON FUNCTION public.sync_overdue_return_notifications() FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.sync_overdue_return_notifications() TO authenticated;
COMMIT;
