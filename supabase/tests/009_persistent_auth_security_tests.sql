-- Run only on a test database with TCEMS stopped. Transaction rolls back all fixtures.
BEGIN;
DO $$ BEGIN
  IF has_function_privilege('anon','public.consume_auth_admission_phase7(text,text,text)','EXECUTE')
    OR has_function_privilege('authenticated','public.consume_auth_admission_phase7(text,text,text)','EXECUTE')
    OR has_function_privilege('anon','public.auth_security_ready_phase7()','EXECUTE')
    OR has_function_privilege('authenticated','public.auth_security_ready_phase7()','EXECUTE')
    OR has_table_privilege('authenticated','tcems_private.auth_admission_buckets','SELECT')
    OR has_table_privilege('anon','tcems_private.auth_admission_buckets','SELECT') THEN
    RAISE EXCEPTION 'Unauthorized admission access';
  END IF;
END $$;
SET LOCAL ROLE service_role;
DO $$
DECLARE
  i integer;
  r integer;
  ip text := repeat('a',64);
  subject text := repeat('b',64);
BEGIN
  IF NOT public.auth_security_ready_phase7() THEN RAISE EXCEPTION 'Readiness failed'; END IF;
  PERFORM pg_advisory_xact_lock(672431,14001);
  PERFORM pg_advisory_xact_lock(672431,14002);
  -- Isolate both scopes within this rollback-only transaction.
  DELETE FROM tcems_private.auth_admission_buckets;
  FOR i IN 1..3 LOOP
    IF public.consume_auth_admission_phase7('recovery',ip,subject)<>0 THEN RAISE EXCEPTION 'Premature recovery denial'; END IF;
  END LOOP;
  r:=public.consume_auth_admission_phase7('recovery',ip,subject);
  IF r<=0 OR r>900 THEN RAISE EXCEPTION 'Fourth request not denied'; END IF;
  IF public.consume_auth_admission_phase7('recovery',repeat('c',64),subject)<=0 THEN RAISE EXCEPTION 'Subject quota bypass'; END IF;
  IF (SELECT hits FROM tcems_private.auth_admission_buckets WHERE scope='recovery' AND bucket='global')<>3 THEN RAISE EXCEPTION 'Denied request charged'; END IF;
  FOR i IN 1..27 LOOP
    IF public.consume_auth_admission_phase7('recovery',ip,lpad(to_hex(i),64,'0'))<>0 THEN RAISE EXCEPTION 'IP quota premature denial'; END IF;
  END LOOP;
  IF public.consume_auth_admission_phase7('recovery',ip,repeat('d',64))<=0 THEN RAISE EXCEPTION 'IP limit bypass'; END IF;
  UPDATE tcems_private.auth_admission_buckets SET expires_at=clock_timestamp()-interval '1 second' WHERE scope='recovery';
  IF public.consume_auth_admission_phase7('recovery',ip,subject)<>0 THEN RAISE EXCEPTION 'Expired quota still blocked'; END IF;
  FOR i IN 1..10 LOOP
    IF public.consume_auth_admission_phase7('password-report',ip,subject)<>0 THEN RAISE EXCEPTION 'Report quota premature denial'; END IF;
  END LOOP;
  IF public.consume_auth_admission_phase7('password-report',ip,subject)<=0 THEN RAISE EXCEPTION 'Report quota bypass'; END IF;
  DELETE FROM tcems_private.auth_admission_buckets WHERE scope='recovery';
  FOR i IN 1..300 LOOP
    IF public.consume_auth_admission_phase7('recovery',lpad(to_hex(i),64,'0'),lpad(to_hex(i+1000),64,'0'))<>0 THEN RAISE EXCEPTION 'Global quota premature denial'; END IF;
  END LOOP;
  IF public.consume_auth_admission_phase7('recovery',repeat('e',64),repeat('f',64))<=0 THEN RAISE EXCEPTION 'Global limit bypass'; END IF;
  BEGIN
    PERFORM public.consume_auth_admission_phase7('invalid',ip,subject);
    RAISE EXCEPTION 'Invalid scope accepted';
  EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
END $$;
RESET ROLE;
ROLLBACK;
