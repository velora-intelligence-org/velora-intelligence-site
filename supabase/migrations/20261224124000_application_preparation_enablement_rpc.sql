create or replace function public.velora_application_preparation_is_enabled()
returns boolean
language sql
stable
security definer
set search_path to ''
as $function$
  select exists (
    select 1
    from public.application_profiles
    where user_id = 'b07f388c-71a4-42d4-9656-71167f21a8fc'::uuid
      and auto_prepare_enabled is true
  );
$function$;

revoke all on function public.velora_application_preparation_is_enabled() from public, anon, authenticated;
grant execute on function public.velora_application_preparation_is_enabled() to service_role;
