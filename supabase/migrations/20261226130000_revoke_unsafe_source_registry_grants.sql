-- Least-privilege correction for sector_source_registry.
-- Apply only after review; this file is a branch candidate and is not deployed.

revoke all privileges on table public.sector_source_registry from anon;
revoke references, trigger, truncate on table public.sector_source_registry from authenticated;

-- PostgreSQL column-level REFERENCES grants survive a table-level REVOKE.
-- Remove those grants explicitly for every current/future column on this table.
do $revoke_column_references$
declare
  v_column record;
begin
  for v_column in
    select column_name
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'sector_source_registry'
  loop
    execute format(
      'revoke references (%I) on table public.sector_source_registry from anon, authenticated',
      v_column.column_name
    );
  end loop;
end
$revoke_column_references$;

-- Preserve authenticated workspace CRUD; RLS continues to scope rows.
grant select, insert, update, delete on table public.sector_source_registry to authenticated;
