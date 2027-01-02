\set ON_ERROR_STOP on

-- Disposable PostgreSQL privilege fixture only. This deliberately does not
-- implement or claim the production cryptographic attestation protocol.
DO $roles$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'fixture_finalizer_owner') THEN CREATE ROLE fixture_finalizer_owner NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'fixture_verifier_login') THEN CREATE ROLE fixture_verifier_login NOLOGIN; END IF;
END
$roles$;

CREATE SCHEMA velora_attestation_fixture AUTHORIZATION fixture_finalizer_owner;
REVOKE ALL ON SCHEMA velora_attestation_fixture FROM PUBLIC;
GRANT USAGE ON SCHEMA velora_attestation_fixture TO fixture_verifier_login;

SET ROLE fixture_finalizer_owner;
CREATE TABLE velora_attestation_fixture.trusted_key_metadata (
  key_id text PRIMARY KEY,
  issuer_id text NOT NULL,
  active boolean NOT NULL DEFAULT true
);
INSERT INTO velora_attestation_fixture.trusted_key_metadata(key_id, issuer_id)
VALUES ('fixture-key-1', 'fixture-issuer-1');
REVOKE ALL ON TABLE velora_attestation_fixture.trusted_key_metadata FROM PUBLIC;

CREATE TABLE velora_attestation_fixture.finalized_runs (
  run_id uuid PRIMARY KEY,
  nonce uuid NOT NULL UNIQUE,
  finalized_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
REVOKE ALL ON TABLE velora_attestation_fixture.finalized_runs FROM PUBLIC;

CREATE FUNCTION velora_attestation_fixture.fixture_finalize_run(
  p_run_id uuid,
  p_nonce uuid
) RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, velora_attestation_fixture
AS $function$
BEGIN
  IF session_user <> 'fixture_verifier_login' THEN
    RAISE insufficient_privilege USING MESSAGE = 'unexpected database session principal';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM velora_attestation_fixture.trusted_key_metadata
    WHERE key_id = 'fixture-key-1' AND issuer_id = 'fixture-issuer-1' AND active
  ) THEN
    RAISE insufficient_privilege USING MESSAGE = 'trusted public key metadata unavailable';
  END IF;
  INSERT INTO velora_attestation_fixture.finalized_runs(run_id, nonce)
  VALUES (p_run_id, p_nonce)
  ON CONFLICT DO NOTHING;
  IF NOT FOUND THEN
    RAISE unique_violation USING MESSAGE = 'duplicate run or nonce';
  END IF;
  RETURN true;
END;
$function$;
REVOKE ALL ON FUNCTION velora_attestation_fixture.fixture_finalize_run(uuid,uuid)
  FROM PUBLIC, anon, authenticated, service_role, fixture_verifier_login;
RESET ROLE;

-- The verifier gets only schema lookup and EXECUTE. It gets no table DML,
-- ownership, role membership, or ability to assume the finalizer owner.
GRANT SELECT ON TABLE velora_attestation_fixture.trusted_key_metadata TO fixture_verifier_login;
GRANT EXECUTE ON FUNCTION velora_attestation_fixture.fixture_finalize_run(uuid,uuid)
  TO fixture_verifier_login;

DO $acl$
DECLARE
  v_function regprocedure := 'velora_attestation_fixture.fixture_finalize_run(uuid,uuid)'::regprocedure;
BEGIN
  IF NOT has_function_privilege('fixture_verifier_login', v_function, 'EXECUTE') THEN
    RAISE EXCEPTION 'verifier login must execute the narrow finalizer';
  END IF;
  IF has_function_privilege('service_role', v_function, 'EXECUTE')
     OR has_function_privilege('anon', v_function, 'EXECUTE')
     OR has_function_privilege('authenticated', v_function, 'EXECUTE') THEN
    RAISE EXCEPTION 'shared/API roles can execute the finalizer';
  END IF;
  IF EXISTS (
    SELECT 1
    FROM pg_proc p
    CROSS JOIN LATERAL aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
    WHERE p.oid = v_function AND a.grantee = 0 AND a.privilege_type = 'EXECUTE'
  ) THEN
    RAISE EXCEPTION 'PUBLIC can execute the finalizer';
  END IF;
  IF NOT has_table_privilege('fixture_verifier_login',
       'velora_attestation_fixture.trusted_key_metadata', 'SELECT') THEN
    RAISE EXCEPTION 'verifier login lacks minimum public-key metadata read';
  END IF;
  IF has_table_privilege('fixture_verifier_login',
       'velora_attestation_fixture.trusted_key_metadata', 'INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') THEN
    RAISE EXCEPTION 'verifier login has key metadata write privileges';
  END IF;
  IF has_table_privilege('service_role',
       'velora_attestation_fixture.trusted_key_metadata', 'SELECT') THEN
    RAISE EXCEPTION 'shared service_role can read trusted key metadata';
  END IF;
  IF has_table_privilege('fixture_verifier_login',
       'velora_attestation_fixture.finalized_runs', 'SELECT,INSERT,UPDATE,DELETE') THEN
    RAISE EXCEPTION 'verifier login has direct table access';
  END IF;
  IF pg_has_role('fixture_verifier_login', 'fixture_finalizer_owner', 'MEMBER') THEN
    RAISE EXCEPTION 'verifier login can assume the finalizer owner';
  END IF;
  IF has_schema_privilege('fixture_verifier_login', 'velora_attestation_fixture', 'CREATE') THEN
    RAISE EXCEPTION 'verifier login can create objects in the private fixture schema';
  END IF;
END
$acl$;

-- Verify the dedicated verifier principal can use the one narrow entry point.
SET SESSION AUTHORIZATION fixture_verifier_login;
SELECT velora_attestation_fixture.fixture_finalize_run(
  '10000000-0000-4000-8000-000000000001',
  '20000000-0000-4000-8000-000000000001'
);
DO $verifier_denial$
BEGIN
  BEGIN
    UPDATE velora_attestation_fixture.trusted_key_metadata
    SET active = false WHERE key_id = 'fixture-key-1';
    RAISE EXCEPTION 'verifier login unexpectedly changed trusted key metadata';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
  BEGIN
    INSERT INTO velora_attestation_fixture.finalized_runs(run_id, nonce)
    VALUES ('10000000-0000-4000-8000-000000000002',
            '20000000-0000-4000-8000-000000000002');
    RAISE EXCEPTION 'verifier login unexpectedly wrote directly to the table';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
  BEGIN
    PERFORM velora_attestation_fixture.fixture_finalize_run(
      '10000000-0000-4000-8000-000000000001',
      '20000000-0000-4000-8000-000000000001'
    );
    RAISE EXCEPTION 'duplicate finalization unexpectedly succeeded';
  EXCEPTION WHEN unique_violation THEN
    NULL;
  END;
END
$verifier_denial$;
RESET SESSION AUTHORIZATION;

-- Shared service_role must not be able to invoke the dedicated finalizer.
SET SESSION AUTHORIZATION service_role;
DO $shared_role_denial$
BEGIN
  BEGIN
    PERFORM velora_attestation_fixture.fixture_finalize_run(
      '10000000-0000-4000-8000-000000000003',
      '20000000-0000-4000-8000-000000000003'
    );
    RAISE EXCEPTION 'service_role unexpectedly executed the finalizer';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
END
$shared_role_denial$;
RESET SESSION AUTHORIZATION;

DO $result$
BEGIN
  IF (SELECT count(*) FROM velora_attestation_fixture.finalized_runs) <> 1 THEN
    RAISE EXCEPTION 'fixture expected exactly one finalized run';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM velora_attestation_fixture.finalized_runs
    WHERE run_id = '10000000-0000-4000-8000-000000000001'
      AND nonce = '20000000-0000-4000-8000-000000000001'
  ) THEN
    RAISE EXCEPTION 'successful verifier finalization was not persisted';
  END IF;
END
$result$;

SELECT 'PASS: isolated verifier-only finalizer ACL fixture' AS result;
