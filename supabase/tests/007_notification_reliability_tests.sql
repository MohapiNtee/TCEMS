BEGIN;
DO $$
DECLARE v_id uuid; v_token uuid; n integer;
BEGIN
  IF has_function_privilege('authenticated','public.claim_notification_delivery_phase6(uuid)','EXECUTE')
    OR has_function_privilege('anon','public.claim_notification_delivery_phase6(uuid)','EXECUTE')
    OR has_function_privilege('authenticated','public.expire_notification_claims_phase6()','EXECUTE')
    OR has_function_privilege('anon','public.expire_notification_claims_phase6()','EXECUTE') THEN
    RAISE EXCEPTION 'Worker RPC accessible to client role';
  END IF;
  INSERT INTO public.notification_deliveries(dedupe_key,event_type,channel,status,attempts,max_attempts)
  VALUES ('phase6:test:' || gen_random_uuid(),'RETURN_OVERDUE','email','pending',0,2) RETURNING id INTO v_id;
  SELECT claim_token INTO v_token FROM public.claim_notification_delivery_phase6(v_id);
  IF v_token IS NULL THEN RAISE EXCEPTION 'Initial claim failed'; END IF;
  SELECT count(*) INTO n FROM public.claim_notification_delivery_phase6(v_id);
  IF n <> 0 THEN RAISE EXCEPTION 'Duplicate claim permitted'; END IF;
  UPDATE public.notification_deliveries SET claim_token=NULL,claim_expires_at=NULL,status='retrying',next_retry_at=now()+interval '1 hour' WHERE id=v_id;
  SELECT count(*) INTO n FROM public.claim_notification_delivery_phase6(v_id);
  IF n <> 0 THEN RAISE EXCEPTION 'Premature retry permitted'; END IF;
  UPDATE public.notification_deliveries SET next_retry_at=now()-interval '1 minute' WHERE id=v_id;
  SELECT claim_token INTO v_token FROM public.claim_notification_delivery_phase6(v_id);
  IF v_token IS NULL THEN RAISE EXCEPTION 'Due retry failed'; END IF;
  UPDATE public.notification_deliveries SET claim_expires_at=now()-interval '1 minute' WHERE id=v_id;
  PERFORM public.expire_notification_claims_phase6();
  IF NOT EXISTS (SELECT 1 FROM public.notification_deliveries WHERE id=v_id AND delivery_uncertain AND status='failed' AND claim_token IS NULL AND attempts=2) THEN RAISE EXCEPTION 'Expired claim was not quarantined'; END IF;
  SELECT count(*) INTO n FROM public.claim_notification_delivery_phase6(v_id);
  IF n <> 0 THEN RAISE EXCEPTION 'Uncertain delivery reclaimed'; END IF;
  UPDATE public.notification_deliveries SET delivery_uncertain=false,status='pending' WHERE id=v_id;
  SELECT count(*) INTO n FROM public.claim_notification_delivery_phase6(v_id);
  IF n <> 0 THEN RAISE EXCEPTION 'Attempt cap bypassed'; END IF;
  UPDATE public.notification_deliveries SET status='delivered',attempts=0 WHERE id=v_id;
  SELECT count(*) INTO n FROM public.claim_notification_delivery_phase6(v_id);
  IF n <> 0 THEN RAISE EXCEPTION 'Delivered message reclaimed'; END IF;
  RAISE NOTICE 'PHASE 6A CLAIM AND RECOVERY CHECKS PASSED';
END $$;
ROLLBACK;
