BEGIN;
CREATE TABLE tcems_private.login_attempts (
  subject text PRIMARY KEY CHECK (subject ~ '^[0-9a-f]{64}$'),
  failures integer NOT NULL DEFAULT 0 CHECK (failures BETWEEN 0 AND 3),
  expires_at timestamptz NOT NULL,
  lease uuid,
  lease_until timestamptz
);
CREATE TABLE tcems_private.login_quotas (
  bucket text PRIMARY KEY, hits integer NOT NULL, expires_at timestamptz NOT NULL
);
ALTER TABLE tcems_private.login_attempts ENABLE ROW LEVEL SECURITY;
ALTER TABLE tcems_private.login_quotas ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON tcems_private.login_attempts, tcems_private.login_quotas FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT, INSERT, UPDATE, DELETE ON tcems_private.login_attempts, tcems_private.login_quotas TO service_role;
CREATE FUNCTION public.begin_login_phase16(p_subject text,p_ip text,p_lease uuid)
RETURNS integer LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $$
DECLARE t timestamptz; a tcems_private.login_attempts%ROWTYPE; q tcems_private.login_quotas%ROWTYPE; k text;
BEGIN
 IF current_user <> 'service_role' THEN RAISE EXCEPTION 'Server role required'; END IF;
 IF p_subject IS NULL OR p_subject !~ '^[0-9a-f]{64}$' OR p_ip IS NULL OR p_ip !~ '^[0-9a-f]{64}$' OR p_lease IS NULL THEN RAISE EXCEPTION 'Invalid input'; END IF;
 PERFORM pg_catalog.pg_advisory_xact_lock(672431,16001);
 t := clock_timestamp();
 DELETE FROM tcems_private.login_attempts WHERE expires_at<=t AND (lease_until IS NULL OR lease_until<=t);
 DELETE FROM tcems_private.login_quotas WHERE expires_at<=t;
 SELECT * INTO a FROM tcems_private.login_attempts WHERE subject=p_subject;
 IF FOUND THEN
  IF a.failures>=3 AND a.expires_at>t THEN RETURN ceil(extract(epoch FROM a.expires_at-t))::integer; END IF;
  IF a.lease_until>t THEN RETURN -1; END IF;
 END IF;
 FOREACH k IN ARRAY ARRAY['global','ip:'||p_ip] LOOP
  SELECT * INTO q FROM tcems_private.login_quotas WHERE bucket=k;
  IF FOUND AND q.hits >= (CASE WHEN k='global' THEN 300 ELSE 30 END) THEN RETURN ceil(extract(epoch FROM q.expires_at-t))::integer; END IF;
 END LOOP;
 FOREACH k IN ARRAY ARRAY['global','ip:'||p_ip] LOOP
  INSERT INTO tcems_private.login_quotas AS b VALUES(k,1,t+interval '15 minutes') ON CONFLICT(bucket) DO UPDATE SET hits=b.hits+1;
 END LOOP;
 INSERT INTO tcems_private.login_attempts AS b(subject,expires_at,lease,lease_until) VALUES(p_subject,t+interval '15 minutes',p_lease,t+interval '60 seconds')
 ON CONFLICT(subject) DO UPDATE SET lease=p_lease,lease_until=t+interval '60 seconds', failures=CASE WHEN b.expires_at<=t THEN 0 ELSE b.failures END,expires_at=CASE WHEN b.expires_at<=t THEN t+interval '15 minutes' ELSE b.expires_at END;
 RETURN 0;
END $$;
CREATE FUNCTION public.finish_login_phase16(p_subject text,p_lease uuid,p_result text)
RETURNS integer LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $$
DECLARE t timestamptz; a tcems_private.login_attempts%ROWTYPE;
BEGIN
 IF current_user <> 'service_role' THEN RAISE EXCEPTION 'Server role required'; END IF;
 IF p_result IS NULL OR p_result NOT IN ('success','failure','unavailable') THEN RAISE EXCEPTION 'Invalid result'; END IF;
 PERFORM pg_catalog.pg_advisory_xact_lock(672431,16001);
 t:=clock_timestamp();
 SELECT * INTO a FROM tcems_private.login_attempts WHERE subject=p_subject AND lease=p_lease AND lease_until>t;
 IF NOT FOUND THEN RAISE EXCEPTION 'Expired login reservation'; END IF;
 IF p_result='success' THEN DELETE FROM tcems_private.login_attempts WHERE subject=p_subject; RETURN 0; END IF;
 IF p_result='failure' THEN
  UPDATE tcems_private.login_attempts SET failures=a.failures+1, expires_at=CASE WHEN a.failures=2 THEN t+interval '15 minutes' ELSE a.expires_at END, lease=NULL,lease_until=NULL WHERE subject=p_subject;
  IF a.failures=2 THEN RETURN 900; END IF;
 ELSE UPDATE tcems_private.login_attempts SET lease=NULL,lease_until=NULL WHERE subject=p_subject;
 END IF;
 RETURN 0;
END $$;
REVOKE ALL ON FUNCTION public.begin_login_phase16(text,text,uuid),public.finish_login_phase16(text,uuid,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.begin_login_phase16(text,text,uuid),public.finish_login_phase16(text,uuid,text) TO service_role;
COMMIT;
