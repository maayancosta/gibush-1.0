-- Policy helpers and trigger functions are not part of the API: move them to a schema the API does not expose.
create schema if not exists private;
grant usage on schema private to anon, authenticated;
do $$
declare f text;
begin
  foreach f in array array[
    'my_role(uuid)','is_staff(uuid)','is_admin(uuid)','staff_sees(uuid)','staff_sees_health(uuid)','staff_sees_journal(uuid)',
    'is_me(uuid)','trainee_in_org(uuid)','coaches_group(uuid)','in_my_group(uuid)','group_org(uuid)','session_org(uuid)','attended(uuid)',
    'on_org_created()','guard_trainee()','guard_trainee_insert()','touch()']
  loop
    execute format('alter function public.%s set schema private', f);
    execute format('alter function private.%s set search_path = public, private', f);
    execute format('revoke execute on function private.%s from public', f);
  end loop;
end $$;
grant execute on all functions in schema private to anon, authenticated;
revoke execute on function private.on_org_created(), private.guard_trainee(), private.guard_trainee_insert(), private.touch() from anon, authenticated;
revoke execute on function public.create_org, public.my_context from public, anon;
