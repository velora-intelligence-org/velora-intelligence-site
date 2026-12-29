-- Restore current-workspace membership enforcement in SECURITY DEFINER submission sync RPCs.
-- Source ownership alone is insufficient: stale membership must not repopulate or mutate cases.
create or replace function public.velora_sync_submission_cases() returns jsonb language plpgsql security definer set search_path='' as $$
declare v_user uuid:=auth.uid(); v_jobs integer:=0;
begin
 if v_user is null then raise insufficient_privilege using message='Sign-in required'; end if;
 insert into public.velora_submission_cases(organization_id,created_by,application_type,source_table,source_record_id,opportunity_id,title,counterparty,country,source_url,deadline_at,narrative,cover_letter,source_status,status,supporting_document_ids,updated_at)
 select a.organization_id,v_user,'job','job_applications',a.id,a.opportunity_id,a.role_title,a.organisation,a.country,a.source_url,a.deadline::timestamptz,a.application_draft,a.cover_letter_draft,a.status,
 case when a.status='Ready for review' and a.tailored_cv_draft is not null then 'ready_for_review' else 'draft' end,a.supporting_document_ids,now()
 from public.job_applications a where a.created_by=v_user and exists(select 1 from public.organization_members om where om.organization_id=a.organization_id and om.user_id=v_user)
 on conflict(organization_id,application_type,source_table,source_record_id) do update set title=excluded.title,counterparty=excluded.counterparty,source_url=excluded.source_url,narrative=coalesce(excluded.narrative,velora_submission_cases.narrative),cover_letter=coalesce(excluded.cover_letter,velora_submission_cases.cover_letter),source_status=excluded.source_status,status=case when velora_submission_cases.status in ('claimed','filled_waiting_review','human_checkpoint','submission_unknown','receipt_detected','submitted') then velora_submission_cases.status else excluded.status end,updated_at=now() where exists(select 1 from public.organization_members om where om.organization_id=velora_submission_cases.organization_id and om.user_id=v_user);
 get diagnostics v_jobs=row_count;
 insert into public.velora_submission_cases(organization_id,created_by,application_type,source_table,source_record_id,opportunity_id,title,counterparty,source_url,deadline_at,narrative,cover_letter,requested_amount,currency_code,source_status,status,updated_at)
 select f.organization_id,v_user,'grant','global_funding_applications',f.id,f.opportunity_id,coalesce(f.application_title,f.project_title,'Funding application'),f.applicant_legal_name,null,f.deadline_at,concat_ws(E'\n\n',f.project_title,f.project_summary,f.application_narrative,f.budget_notes,f.co_funding_plan,f.risk_and_exclusion_notes),f.cover_letter_draft,f.requested_amount,f.currency_code,f.application_status,case when f.application_status ilike '%ready%' and f.application_narrative is not null then 'ready_for_review' else 'draft' end,now()
 from public.global_funding_applications f where f.user_id=v_user and exists(select 1 from public.organization_members om where om.organization_id=f.organization_id and om.user_id=v_user)
 on conflict(organization_id,application_type,source_table,source_record_id) do update set title=excluded.title,narrative=coalesce(excluded.narrative,velora_submission_cases.narrative),cover_letter=coalesce(excluded.cover_letter,velora_submission_cases.cover_letter),requested_amount=excluded.requested_amount,currency_code=excluded.currency_code,source_status=excluded.source_status,status=case when velora_submission_cases.status in ('claimed','filled_waiting_review','human_checkpoint','submission_unknown','receipt_detected','submitted') then velora_submission_cases.status else excluded.status end,updated_at=now() where exists(select 1 from public.organization_members om where om.organization_id=velora_submission_cases.organization_id and om.user_id=v_user);
 insert into public.velora_submission_cases(organization_id,created_by,application_type,source_table,source_record_id,opportunity_id,title,counterparty,country,source_url,deadline_at,narrative,source_status,status,updated_at)
 select c.organization_id,v_user,'tender','commercial_applications',c.id,c.opportunity_id,c.opportunity_title,c.buyer_name,c.country,c.source_url,c.deadline_at,c.application_draft,c.status,case when c.application_draft is not null and length(trim(c.application_draft))>80 then 'ready_for_review' else 'draft' end,now()
 from public.commercial_applications c where c.created_by=v_user and exists(select 1 from public.organization_members om where om.organization_id=c.organization_id and om.user_id=v_user) and (c.opportunity_type ilike '%tender%' or c.opportunity_type ilike '%procurement%' or c.opportunity_type ilike '%rfp%' or c.opportunity_type ilike '%bid%')
 on conflict(organization_id,application_type,source_table,source_record_id) do update set title=excluded.title,counterparty=excluded.counterparty,country=excluded.country,source_url=excluded.source_url,deadline_at=excluded.deadline_at,narrative=coalesce(excluded.narrative,velora_submission_cases.narrative),source_status=excluded.source_status,status=case when velora_submission_cases.status in ('claimed','filled_waiting_review','human_checkpoint','submission_unknown','receipt_detected','submitted') then velora_submission_cases.status else excluded.status end,updated_at=now() where exists(select 1 from public.organization_members om where om.organization_id=velora_submission_cases.organization_id and om.user_id=v_user);
 insert into public.velora_submission_cases(organization_id,created_by,application_type,source_table,source_record_id,title,counterparty,country,source_url,deadline_at,narrative,source_status,status,updated_at)
 select s.organization_id,v_user,'freelance','sector_opportunities',s.id,s.title,s.buyer_or_counterparty,s.country,s.source_url,s.deadline_at,s.description,s.status,'draft',now()
 from public.sector_opportunities s where s.created_by=v_user and exists(select 1 from public.organization_members om where om.organization_id=s.organization_id and om.user_id=v_user) and (coalesce(s.opportunity_category,'') ilike '%freelance%' or coalesce(s.engagement_type,'') ilike '%freelance%' or coalesce(s.work_arrangement,'') ilike '%contract%' or coalesce(s.opportunity_type,'') ilike '%freelance%' or coalesce(s.opportunity_type,'') ilike '%contract%')
 on conflict(organization_id,application_type,source_table,source_record_id) do update set title=excluded.title,counterparty=excluded.counterparty,country=excluded.country,source_url=excluded.source_url,deadline_at=excluded.deadline_at,narrative=coalesce(excluded.narrative,velora_submission_cases.narrative),source_status=excluded.source_status,status=case when velora_submission_cases.status in ('claimed','filled_waiting_review','human_checkpoint','submission_unknown','receipt_detected','submitted') then velora_submission_cases.status else 'draft' end,updated_at=now() where exists(select 1 from public.organization_members om where om.organization_id=velora_submission_cases.organization_id and om.user_id=v_user);
 insert into public.velora_submission_cases(organization_id,created_by,application_type,source_table,source_record_id,title,counterparty,country,source_url,narrative,source_status,status,updated_at)
 select s.organization_id,v_user,'supplier','supplier_sourcing_leads',s.id,s.supplier_name,s.supplier_name,s.country,coalesce(s.website_url,s.source_url),concat_ws(E'\n\n',s.evidence_summary,s.match_reason),s.outreach_status,'draft',now()
 from public.supplier_sourcing_leads s where s.created_by=v_user and exists(select 1 from public.organization_members om where om.organization_id=s.organization_id and om.user_id=v_user)
 on conflict(organization_id,application_type,source_table,source_record_id) do update set title=excluded.title,counterparty=excluded.counterparty,country=excluded.country,source_url=excluded.source_url,narrative=coalesce(excluded.narrative,velora_submission_cases.narrative),source_status=excluded.source_status,status=case when velora_submission_cases.status in ('claimed','filled_waiting_review','human_checkpoint','submission_unknown','receipt_detected','submitted') then velora_submission_cases.status else 'draft' end,updated_at=now() where exists(select 1 from public.organization_members om where om.organization_id=velora_submission_cases.organization_id and om.user_id=v_user);
 return jsonb_build_object('ok',true,'synced_job_rows',v_jobs);
end;$$;
revoke all on function public.velora_sync_submission_cases() from public,anon;
grant execute on function public.velora_sync_submission_cases() to authenticated;


create or replace function public.velora_sync_submission_case_documents()
returns integer language plpgsql security definer set search_path=''
as $function$
declare v_user uuid:=auth.uid(); v_count integer:=0;
begin
 if v_user is null then raise insufficient_privilege using message='Sign-in required'; end if;
 update public.velora_submission_cases c set cv_document_id=a.cv_document_id, opportunity_category='job', updated_at=now()
 from public.job_applications a where c.created_by=v_user and c.source_table='job_applications' and c.source_record_id=a.id and a.created_by=v_user and a.organization_id=c.organization_id and exists(select 1 from public.organization_members om where om.organization_id=c.organization_id and om.user_id=v_user);
 get diagnostics v_count=row_count;
 update public.velora_submission_cases c set cv_document_id=f.cv_document_id, opportunity_category='grant', updated_at=now()
 from public.global_funding_applications f where c.created_by=v_user and c.source_table='global_funding_applications' and c.source_record_id=f.id and f.user_id=v_user and f.organization_id=c.organization_id and exists(select 1 from public.organization_members om where om.organization_id=c.organization_id and om.user_id=v_user);
 return v_count;
end;$function$;

revoke all on function public.velora_sync_submission_cases() from public,anon;
grant execute on function public.velora_sync_submission_cases() to authenticated;
revoke all on function public.velora_sync_submission_case_documents() from public,anon;
grant execute on function public.velora_sync_submission_case_documents() to authenticated;
