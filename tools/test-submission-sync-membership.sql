\set ON_ERROR_STOP on
do $roles$
begin
 if not exists(select 1 from pg_roles where rolname='anon') then create role anon nologin; end if;
 if not exists(select 1 from pg_roles where rolname='authenticated') then create role authenticated nologin; end if;
 if not exists(select 1 from pg_roles where rolname='service_role') then create role service_role nologin bypassrls; end if;
end
$roles$;
create schema auth;
create function auth.uid() returns uuid language sql stable as $$
 select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid
$$;
grant usage on schema auth to authenticated;
grant execute on function auth.uid() to authenticated;

create table public.organization_members(organization_id uuid not null,user_id uuid not null);
create table public.job_applications(id uuid primary key,organization_id uuid not null,created_by uuid not null,opportunity_id uuid,role_title text,organisation text,country text,source_url text,deadline date,application_draft text,cover_letter_draft text,status text,tailored_cv_draft text,supporting_document_ids uuid[],cv_document_id uuid);
create table public.global_funding_applications(id uuid primary key,organization_id uuid not null,user_id uuid not null,opportunity_id uuid,application_title text,project_title text,applicant_legal_name text,deadline_at timestamptz,project_summary text,application_narrative text,budget_notes text,co_funding_plan text,risk_and_exclusion_notes text,cover_letter_draft text,requested_amount numeric,currency_code text,application_status text,cv_document_id uuid);
create table public.commercial_applications(id uuid primary key,organization_id uuid not null,created_by uuid not null,opportunity_id uuid,opportunity_title text,buyer_name text,country text,source_url text,deadline_at timestamptz,application_draft text,status text,opportunity_type text);
create table public.sector_opportunities(id uuid primary key,organization_id uuid not null,created_by uuid not null,title text,buyer_or_counterparty text,country text,source_url text,deadline_at timestamptz,description text,status text,opportunity_category text,engagement_type text,work_arrangement text,opportunity_type text);
create table public.supplier_sourcing_leads(id uuid primary key,organization_id uuid not null,created_by uuid not null,supplier_name text,country text,website_url text,source_url text,evidence_summary text,match_reason text,outreach_status text);
create table public.velora_submission_cases(
 id uuid primary key default gen_random_uuid(),organization_id uuid not null,created_by uuid not null,
 application_type text not null,source_table text not null,source_record_id uuid not null,
 opportunity_id uuid,title text,counterparty text,country text,source_url text,deadline_at timestamptz,
 narrative text,cover_letter text,source_status text,status text,supporting_document_ids uuid[],
 cv_document_id uuid,opportunity_category text,requested_amount numeric,currency_code text,updated_at timestamptz,
 unique(organization_id,application_type,source_table,source_record_id)
);
insert into public.organization_members values
 ('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'),
 ('11111111-1111-4111-8111-111111111111','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb');
insert into public.job_applications(id,organization_id,created_by,role_title,status,tailored_cv_draft)
values('10000000-0000-4000-8000-000000000001','11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','User A job','Ready for review','tailored cv');
insert into public.velora_submission_cases(organization_id,created_by,application_type,source_table,source_record_id,title,status)
values('11111111-1111-4111-8111-111111111111','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','job','job_applications','10000000-0000-4000-8000-000000000001','Protected case','submitted');

\ir ../supabase/migrations/20261229180000_enforce_membership_in_submission_sync.sql
set role authenticated;
select set_config('request.jwt.claim.sub','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',false);
select public.velora_sync_submission_cases();
reset role;
do $cross_owner$
begin
 if not exists(select 1 from public.velora_submission_cases where created_by='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb' and title='Protected case' and status='submitted') then
  raise exception 'FAIL: cross-member conflict changed protected submission case';
 end if;
end
$cross_owner$;

delete from public.organization_members where organization_id='11111111-1111-4111-8111-111111111111' and user_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
insert into public.job_applications(id,organization_id,created_by,role_title,status)
values('10000000-0000-4000-8000-000000000002','11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','Stale member job','Ready for review');
set role authenticated;
select set_config('request.jwt.claim.sub','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',false);
select public.velora_sync_submission_cases();
select public.velora_sync_submission_case_documents();
reset role;
do $membership_removed$
begin
 if exists(select 1 from public.velora_submission_cases where source_record_id='10000000-0000-4000-8000-000000000002') then
  raise exception 'FAIL: stale workspace member synchronized a new case';
 end if;
 if exists(select 1 from public.velora_submission_cases where created_by='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa') then
  raise exception 'FAIL: stale workspace member created or modified a case';
 end if;
end
$membership_removed$;
select 'PASS: submission sync cross-owner collision and current membership runtime checks' as result;
