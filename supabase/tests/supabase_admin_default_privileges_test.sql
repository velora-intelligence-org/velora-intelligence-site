\\set ON_ERROR_STOP on
begin;

-- Create a future table as the privileged owner after applying the admin-only script.
set local role supabase_admin;
create table public.future_supabase_admin_hardened_probe (id bigint);
reset role;

do $assert_admin_defaults$
declare
  v_privilege text;
begin
  foreach v_privilege in array array['TRUNCATE','TRIGGER','REFERENCES','MAINTAIN']
  loop
    if has_table_privilege('anon','public.future_supabase_admin_hardened_probe',v_privilege)
       or has_table_privilege('authenticated','public.future_supabase_admin_hardened_probe',v_privilege)
       or has_table_privilege('service_role','public.future_supabase_admin_hardened_probe',v_privilege) then
      raise exception 'unsafe supabase_admin default % privilege remains',v_privilege;
    end if;
  end loop;
end
$assert_admin_defaults$;

select 'supabase_admin future public-table defaults are hardened' as result;
rollback;
