-- Apply after 014. No existing rows are rewritten.
BEGIN;
CREATE OR REPLACE FUNCTION tcems_private.validate_request_return_date_phase7()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path = '' AS $$
BEGIN
  -- New requests and draft edits/submissions only. Reopening, cancellation,
  -- approvals and historical/overdue requests must remain operable.
  IF TG_OP = 'UPDATE' THEN
    IF OLD.status <> 'Draft' OR NEW.status NOT IN ('Draft', 'Pending Stock Verification') THEN
      RETURN NEW;
    END IF;
  END IF;
  IF NEW.expected_return_date IS NOT NULL AND
     NEW.expected_return_date < (pg_catalog.clock_timestamp() AT TIME ZONE 'Africa/Maseru')::date THEN
    RAISE EXCEPTION 'Expected return date cannot be in the past. Choose today or a future date.' USING ERRCODE = '22023';
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION tcems_private.validate_request_return_date_phase7() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS trg_request_return_date_phase7 ON public.equipment_requests;
CREATE TRIGGER trg_request_return_date_phase7
BEFORE INSERT OR UPDATE OF expected_return_date, status ON public.equipment_requests
FOR EACH ROW EXECUTE FUNCTION tcems_private.validate_request_return_date_phase7();
COMMIT;
