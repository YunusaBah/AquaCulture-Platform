-- Add indexes for public-schema foreign keys not already covered by a valid
-- leading-column index. This keeps referential actions and joins efficient.
begin;

do $$
declare
  fk record;
  column_list text;
  index_name text;
begin
  for fk in
    select conrelid, conname, conkey
    from pg_constraint
    where contype = 'f'
      and connamespace = 'public'::regnamespace
    order by conrelid::regclass::text, conname
  loop
    if exists (
      select 1
      from pg_index i
      where i.indrelid = fk.conrelid
        and i.indisvalid
        and i.indisready
        and (i.indkey::smallint[])[0:cardinality(fk.conkey)-1] = fk.conkey
    ) then
      continue;
    end if;

    select string_agg(format('%I', a.attname), ', ' order by u.ord)
      into column_list
    from unnest(fk.conkey) with ordinality as u(attnum, ord)
    join pg_attribute a
      on a.attrelid = fk.conrelid
     and a.attnum = u.attnum;

    index_name := left(replace(fk.conname, '_fkey', '_fk_idx'), 63);

    execute format(
      'create index if not exists %I on %s (%s)',
      index_name,
      fk.conrelid::regclass,
      column_list
    );
  end loop;
end
$$;

commit;
