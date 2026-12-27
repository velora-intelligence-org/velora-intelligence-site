-- Close the INSERT path around the run-success attestation guard.
-- The original guard covered UPDATE only, while service_role can INSERT source runs.
begin;

create or replace function public.require_attested_source_run_success()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_evidence public.sector_source_verification_evidence%rowtype;
  v_requires_attestation boolean := false;
begin
  if tg_op = 'UPDATE' and old.status = 'succeeded' then
    if new is distinct from old then
      raise exception 'successful source runs are immutable'
        using errcode = '55000';
    end if;
    return new;
  end if;

  if tg_op = 'INSERT' then
    v_requires_attestation := true;
  elsif tg_op = 'UPDATE' then
    v_requires_attestation := old.status is distinct from 'succeeded';
  end if;

  if new.status = 'succeeded' and v_requires_attestation then
    if new.source_registry_id is null or new.error_count <> 0 then
      raise exception 'successful source run requires a registry identity and zero errors'
        using errcode = '23514';
    end if;

    select e.* into v_evidence
      from public.sector_source_verification_evidence as e
     where e.source_run_id = new.id
       and e.organization_id = new.organization_id
       and e.source_registry_id = new.source_registry_id
       and e.importer_key = new.importer_key
       and e.verification_status = 'success'
       and e.protocol_version = '1'
       and e.attestation_key_id is not null
       and e.attestation_signature is not null
       and e.attestation_nonce is not null
       and e.http_status between 200 and 299
       and e.error_count = 0
       and e.fetched_count = new.fetched_count
       and e.candidate_count = new.candidate_count
       and e.inserted_count = new.inserted_count
       and e.duplicate_count = new.duplicate_count
       and e.rejected_count = new.rejected_count
       and e.evidence_digest ~ '^[0-9a-f]{64}$'
       and e.completed_at <= pg_catalog.clock_timestamp()
       and e.completed_at >= pg_catalog.clock_timestamp() - interval '24 hours';

    if not found then
      raise exception 'source run cannot succeed without matching signed run-bound evidence and counts'
        using errcode = '23514';
    end if;
  end if;
  return new;
end;
$function$;

drop trigger if exists sector_source_run_attestation_success_guard on public.sector_source_runs;
create trigger sector_source_run_attestation_success_guard
before insert or update on public.sector_source_runs
for each row execute function public.require_attested_source_run_success();

comment on function public.require_attested_source_run_success() is
  'Rejects INSERT or UPDATE to succeeded unless matching fresh HMAC-attested evidence exists; successful source-run rows are immutable.';

commit;
