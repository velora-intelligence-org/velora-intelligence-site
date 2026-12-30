\set ON_ERROR_STOP on

create table public.velora_global_source_intake (
  id uuid primary key, organization_id uuid not null, source_name text not null, source_url text not null,
  source_kind text not null, access_mode text not null, auth_required boolean not null,
  rights_status text not null, automation_allowed boolean not null, permitted_actions text[] not null,
  refresh_interval_minutes integer not null, status text not null, review_notes text, updated_at timestamptz,
  connector_state text not null default 'not_assessed',
  last_checked_at timestamptz, next_check_at timestamptz,
  consecutive_failures integer not null default 0,
  CONSTRAINT velora_global_source_intake_connector_state_check CHECK (connector_state = ANY (ARRAY[
    'not_assessed','queued','healthy_unconnected','connected','auth_required','rate_limited','degraded','blocked','error'
  ]::text[]))
);
create table public.sector_source_registry (
  id uuid primary key, organization_id uuid not null, source_name text not null, source_url text not null,
  access_mode text not null, terms_url text not null, enabled boolean not null, rights_status text not null,
  permitted_fields text[] not null, refresh_interval_minutes integer not null, notes text, updated_at timestamptz
);

insert into public.velora_global_source_intake(
 id,organization_id,source_name,source_url,source_kind,access_mode,auth_required,rights_status,
 automation_allowed,permitted_actions,refresh_interval_minutes,status,review_notes
) values (
 '74766e20-30b4-48e5-9360-f59a970c10c3','fe577b61-ce5a-4a47-9663-32cf9a19b2d7',
 'CanadaBuys — Open Tender Notices CSV',
 'https://canadabuys.canada.ca/opendata/pub/openTenderNotice-ouvertAvisAppelOffres.csv',
 'dataset','public_feed',false,'permitted',true,
 ARRAY['discover','ingest','read_public_records'],360,'connected','Previous adapter notes.'
);

insert into public.sector_source_registry(
 id,organization_id,source_name,source_url,access_mode,terms_url,enabled,rights_status,
 permitted_fields,refresh_interval_minutes,notes
) values (
 '75a7b4ff-53bd-4820-972e-5887099f6e3b','fe577b61-ce5a-4a47-9663-32cf9a19b2d7',
 'CanadaBuys federal tender opportunities',
 'https://canadabuys.canada.ca/opendata/pub/openTenderNotice-ouvertAvisAppelOffres.csv',
 'public_no_key','https://open.canada.ca/data/en/dataset/6abd20d4-7a1c-4b38-baa2-9525d0bb2fd2',
 true,'open_data',ARRAY['notice_title','buyer','publication_date','closing_date','notice_url'],1440,'Existing notes.'
);

\ir ../migrations/20261229170000_canadabuys_single_fetch_rights_gate.sql
\ir ../migrations/20261230010000_canadabuys_claim_lease_recovery.sql

do $assert_rights$
declare v_actions text[]; v_fields text[]; v_refresh integer; v_notes text;
begin
 select permitted_actions,refresh_interval_minutes,review_notes
 into v_actions,v_refresh,v_notes
 from public.velora_global_source_intake
 where id='74766e20-30b4-48e5-9360-f59a970c10c3';
 if not (v_actions @> ARRAY['discover','ingest','read_public_records','verify_current_status']::text[])
    or v_refresh <> 1440
    or v_notes not like '%Open Government Licence%'
    or v_notes not like '%free-text descriptions%' then
   raise exception 'CanadaBuys source-intake rights were not updated as expected';
 end if;

 select permitted_fields,refresh_interval_minutes,notes
 into v_fields,v_refresh,v_notes
 from public.sector_source_registry
 where id='75a7b4ff-53bd-4820-972e-5887099f6e3b';
 if not (v_fields @> ARRAY['notice_title','buyer','publication_date','closing_date','notice_url',
   'reference_number','solicitation_number','tender_status','procurement_category']::text[])
    or v_refresh <> 1440
    or v_notes not like '%One daily CSV fetch%' then
   raise exception 'CanadaBuys permitted-field scope was not updated as expected';
 end if;
end
$assert_rights$;

select 'PASS: CanadaBuys source actions, fields and daily refresh policy are explicit' as result;

do $claim_state$
declare v_state text;
begin
 update public.velora_global_source_intake set connector_state='running',
   last_checked_at=now(),next_check_at=now()+interval '30 minutes'
 where id='74766e20-30b4-48e5-9360-f59a970c10c3';
 select connector_state into v_state from public.velora_global_source_intake
 where id='74766e20-30b4-48e5-9360-f59a970c10c3';
 if v_state <> 'running' then
   raise exception 'CanadaBuys running lease state was not accepted by the migration';
 end if;
end
$claim_state$;
