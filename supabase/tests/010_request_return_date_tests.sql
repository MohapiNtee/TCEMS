-- Isolated trigger tests; no company records are touched.
BEGIN;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_trigger WHERE tgrelid='public.equipment_requests'::regclass AND tgname='trg_request_return_date_phase7' AND tgenabled='O' AND NOT tgisinternal) THEN
    RAISE EXCEPTION 'Return-date trigger not enabled on equipment requests';
  END IF;
END $$;
CREATE TEMP TABLE request_date_test (id integer PRIMARY KEY, status text, expected_return_date date);
-- Simulate historical rows and an old draft before the trigger is installed.
INSERT INTO request_date_test VALUES (1,'Draft',(clock_timestamp() AT TIME ZONE 'Africa/Maseru')::date-1),(2,'Pending Stock Verification',(clock_timestamp() AT TIME ZONE 'Africa/Maseru')::date-1);
CREATE TRIGGER request_date_test_guard BEFORE INSERT OR UPDATE OF expected_return_date,status ON request_date_test FOR EACH ROW EXECUTE FUNCTION tcems_private.validate_request_return_date_phase7();
DO $$ DECLARE today date := (clock_timestamp() AT TIME ZONE 'Africa/Maseru')::date; BEGIN
  BEGIN
    INSERT INTO request_date_test VALUES (3,'Draft',today-1);
    RAISE EXCEPTION 'Past date accepted';
  EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  BEGIN
    UPDATE request_date_test SET status='Pending Stock Verification' WHERE id=1;
    RAISE EXCEPTION 'Expired draft submitted';
  EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  BEGIN
    UPDATE request_date_test SET expected_return_date=today-2 WHERE id=1;
    RAISE EXCEPTION 'Past draft edit accepted';
  EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  INSERT INTO request_date_test VALUES (4,'Draft',today),(5,'Pending Stock Verification',today+1),(6,'Draft',NULL);
  UPDATE request_date_test SET expected_return_date=today,status='Pending Stock Verification' WHERE id=1;
  UPDATE request_date_test SET status='Pending Finance Approval' WHERE id=2;
  IF NOT EXISTS (SELECT 1 FROM request_date_test WHERE id=2 AND expected_return_date=today-1 AND status='Pending Finance Approval') THEN RAISE EXCEPTION 'Historical workflow changed'; END IF;
  UPDATE request_date_test SET status='Draft' WHERE id=2;
  UPDATE request_date_test SET status='Cancelled' WHERE id=2;
END $$;
ROLLBACK;
