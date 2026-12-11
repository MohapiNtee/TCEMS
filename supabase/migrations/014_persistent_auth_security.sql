-- TCEMS Phase 7A. Apply after 013. Existing business data is untouched.
BEGIN;
CREATE TABLE IF NOT EXISTS tcems_private.auth_admission_buckets (
  scope text NOT NULL CHECK (scope IN ('recovery','password-report')),
  bucket text NOT NULL,
  hits integer NOT NULL CHECK (hits > 0),
  expires_at timestamptz NOT NULL,
  PRIMARY KEY (scope,bucket)
);
ALTER TABLE tcems_private.auth_admission_buckets ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON tcems_private.auth_admission_buckets FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT, INSERT, UPDATE, DELETE ON tcems_private.auth_admission_buckets TO service_role;
CREATE INDEX IF NOT EXISTS idx_auth_admission_expiry ON tcems_private.auth_admission_buckets(scope,expires_at);

-- Fixed limits are server policy; no caller-controlled quota or time.
-- Serialize per scope so simultaneous requests cannot overshoot any bucket.
CREATE OR REPLACE FUNCTION public.consume_auth_admission_phase7(p_scope text,p_ip_hash text,p_subject_hash text)
RETURNS integer LANGUAGE plpgsql SECURITY INVOKER SET search_path = '' AS $$
DECLARE
  t timestamptz;
  keys text[];
  limits integer[];
  n integer;
  retry_seconds integer := 0;
  b tcems_private.auth_admission_buckets%ROWTYPE;
BEGIN
  IF current_user <> 'service_role' THEN RAISE EXCEPTION 'Server role required' USING ERRCODE='42501'; END IF;
  IF p_scope IS NULL OR p_scope NOT IN ('recovery','password-report')
    OR p_ip_hash IS NULL OR p_ip_hash !~ '^[0-9a-f]{64}$'
    OR p_subject_hash IS NULL OR p_subject_hash !~ '^[0-9a-f]{64}$' THEN
    RAISE EXCEPTION 'Invalid admission arguments' USING ERRCODE='22023';
  END IF;
  PERFORM pg_catalog.pg_advisory_xact_lock(672431,CASE WHEN p_scope='recovery' THEN 14001 ELSE 14002 END);
  t := pg_catalog.clock_timestamp();
  DELETE FROM tcems_private.auth_admission_buckets WHERE scope=p_scope AND expires_at<=t;
  keys := ARRAY['global','ip:'||p_ip_hash,'subject:'||p_subject_hash];
  limits := ARRAY[300,30,CASE WHEN p_scope='recovery' THEN 3 ELSE 10 END];
  FOR n IN 1..3 LOOP
    SELECT * INTO b FROM tcems_private.auth_admission_buckets WHERE scope=p_scope AND bucket=keys[n];
    IF FOUND AND b.hits>=limits[n] THEN
      retry_seconds := greatest(retry_seconds,ceil(extract(epoch FROM b.expires_at-t))::integer);
    END IF;
  END LOOP;
  IF retry_seconds>0 THEN RETURN retry_seconds; END IF;
  FOR n IN 1..3 LOOP
    INSERT INTO tcems_private.auth_admission_buckets AS a(scope,bucket,hits,expires_at)
    VALUES(p_scope,keys[n],1,t+interval '15 minutes')
    ON CONFLICT(scope,bucket) DO UPDATE SET hits=a.hits+1;
  END LOOP;
  RETURN 0;
END $$;
REVOKE ALL ON FUNCTION public.consume_auth_admission_phase7(text,text,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.consume_auth_admission_phase7(text,text,text) TO service_role;

-- Read-only startup probe. Confirms server role, migration and audit insert grant.
CREATE OR REPLACE FUNCTION public.auth_security_ready_phase7()
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path = '' AS $$
  SELECT current_user='service_role'
     AND pg_catalog.has_table_privilege(current_user,'tcems_private.auth_admission_buckets','SELECT')
     AND pg_catalog.has_table_privilege(current_user,'tcems_private.auth_admission_buckets','INSERT')
     AND pg_catalog.has_table_privilege(current_user,'tcems_private.auth_admission_buckets','UPDATE')
     AND pg_catalog.has_table_privilege(current_user,'tcems_private.auth_admission_buckets','DELETE')
     AND pg_catalog.has_table_privilege(current_user,'public.audit_logs','INSERT')
     AND pg_catalog.has_function_privilege(current_user,'public.consume_auth_admission_phase7(text,text,text)','EXECUTE');
$$;
REVOKE ALL ON FUNCTION public.auth_security_ready_phase7() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.auth_security_ready_phase7() TO service_role;
COMMIT;
