-- TCEMS 012: exclusive delivery claims; existing status vocabulary retained.
BEGIN;
ALTER TABLE public.notification_deliveries
  ADD COLUMN IF NOT EXISTS claim_token uuid,
  ADD COLUMN IF NOT EXISTS claim_expires_at timestamptz,
  ADD COLUMN IF NOT EXISTS delivery_uncertain boolean NOT NULL DEFAULT false;
-- Old attempted failures have no reliable evidence that the provider rejected them.
UPDATE public.notification_deliveries SET delivery_uncertain = true,
  status = 'failed', next_retry_at = NULL,
  last_error = 'Legacy delivery requires reconciliation: ' || coalesce(last_error, 'outcome unknown')
WHERE status IN ('retrying','failed','pending') AND attempts > 0
  AND claim_token IS NULL AND NOT delivery_uncertain AND dedupe_key NOT LIKE 'phase6:%';
CREATE OR REPLACE FUNCTION public.claim_notification_delivery_phase6(p_id uuid)
RETURNS SETOF public.notification_deliveries
LANGUAGE sql SECURITY INVOKER SET search_path = '' AS $$
  UPDATE public.notification_deliveries d
  SET claim_token = gen_random_uuid(), claim_expires_at = clock_timestamp() + interval '10 minutes',
      attempts = d.attempts + 1, last_attempt_at = clock_timestamp(), status = 'pending', next_retry_at = NULL
  WHERE d.id = p_id AND d.claim_token IS NULL AND NOT d.delivery_uncertain
    AND d.attempts < d.max_attempts
    AND (d.status = 'pending' OR (d.status = 'retrying' AND d.next_retry_at <= clock_timestamp()))
  RETURNING d.*;
$$;
CREATE OR REPLACE FUNCTION public.expire_notification_claims_phase6()
RETURNS integer LANGUAGE plpgsql SECURITY INVOKER SET search_path = '' AS $$
DECLARE n integer;
BEGIN
  UPDATE public.notification_deliveries SET status='failed', delivery_uncertain=true,
    claim_token=NULL, claim_expires_at=NULL, next_retry_at=NULL,
    last_error='Delivery outcome uncertain: worker claim expired. Reconcile with provider; do not resend automatically.'
  WHERE claim_token IS NOT NULL AND claim_expires_at <= clock_timestamp();
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN n;
END $$;
REVOKE ALL ON FUNCTION public.claim_notification_delivery_phase6(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.expire_notification_claims_phase6() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.claim_notification_delivery_phase6(uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.expire_notification_claims_phase6() TO service_role;
CREATE INDEX IF NOT EXISTS idx_tcems_delivery_claim_expiry ON public.notification_deliveries(claim_expires_at) WHERE claim_token IS NOT NULL;
COMMIT;
