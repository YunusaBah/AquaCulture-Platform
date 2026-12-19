-- Keep the public PostgREST RPC signatures stable while moving privileged
-- implementations into the non-exposed private schema. Public wrappers run as
-- SECURITY INVOKER; only the private implementation retains definer rights.
begin;

grant usage on schema private to authenticated, service_role;

do $migration$
declare
  fn record;
  call_args text;
  wrapper_body text;
  volatility text;
begin
  for fn in
    select p.oid,
           p.proname,
           pg_get_function_identity_arguments(p.oid) as identity_args,
           pg_get_function_arguments(p.oid) as all_args,
           pg_get_function_result(p.oid) as result_type,
           p.pronargs,
           p.proretset,
           p.provolatile
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and p.prokind = 'f'
      and p.prosecdef
      and has_function_privilege('authenticated', p.oid, 'execute')
    order by p.proname, pg_get_function_identity_arguments(p.oid)
  loop
    select string_agg('$' || g.i::text, ', ' order by g.i)
      into call_args
    from generate_series(1, fn.pronargs) as g(i);

    call_args := coalesce(call_args, '');

    wrapper_body := case
      when fn.proretset
        then format('select * from private.%I(%s)', fn.proname, call_args)
      else format('select private.%I(%s)', fn.proname, call_args)
    end;

    volatility := case fn.provolatile
      when 'i' then 'IMMUTABLE'
      when 's' then 'STABLE'
      else 'VOLATILE'
    end;

    execute format('alter function %s set schema private', fn.oid::regprocedure);

    execute format(
      'revoke all on function private.%I(%s) from public, anon',
      fn.proname, fn.identity_args
    );
    execute format(
      'grant execute on function private.%I(%s) to authenticated, service_role',
      fn.proname, fn.identity_args
    );

    execute format(
      'create function public.%I(%s) returns %s language sql %s security invoker set search_path = '''' as %L',
      fn.proname, fn.all_args, fn.result_type, volatility, wrapper_body
    );

    execute format(
      'revoke all on function public.%I(%s) from public, anon',
      fn.proname, fn.identity_args
    );
    execute format(
      'grant execute on function public.%I(%s) to authenticated, service_role',
      fn.proname, fn.identity_args
    );
  end loop;
end
$migration$;

commit;
