-- Temporary fail-closed containment for importer trust-boundary remediation.
-- Legacy service_role-only RPCs do not authenticate an importer run or verify a signed manifest.
-- Disable API execution until the run-bound cryptographic attestation implementation replaces this gate.
begin;
revoke execute on function public.record_source_verification_evidence(text,text,text,text)
  from public, anon, authenticated, service_role;
revoke execute on function public.finalize_ted_import_run(
  uuid,uuid,timestamptz,text,integer,bigint,bigint,text,timestamptz,
  integer,integer,integer,integer,integer,jsonb
) from public, anon, authenticated, service_role;
revoke execute on function public.finalize_worldbank_import_run(
  uuid,jsonb,integer,integer,integer,integer,integer,jsonb
) from public, anon, authenticated, service_role;
comment on function public.record_source_verification_evidence(text,text,text,text) is
  'DISABLED fail-closed: legacy digest-only evidence is not a cryptographic run-bound attestation.';
comment on function public.finalize_ted_import_run(
  uuid,uuid,timestamptz,text,integer,bigint,bigint,text,timestamptz,
  integer,integer,integer,integer,integer,jsonb
) is 'DISABLED fail-closed: legacy finalizer does not require signed evidence bound to this run.';
comment on function public.finalize_worldbank_import_run(
  uuid,jsonb,integer,integer,integer,integer,integer,jsonb
) is 'DISABLED fail-closed: legacy finalizer trusts caller-supplied provenance without signed run-bound evidence.';
commit;
