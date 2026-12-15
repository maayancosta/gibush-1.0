-- One call tells the app who you are: the organizations you work in and the ones you train in.
create or replace function public.my_context() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'staff', coalesce((select jsonb_agg(jsonb_build_object('org_id', o.id, 'org', o.name, 'role', m.role,
        'groups', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'name', g.name, 'prog', g.prog) order by g.name)
                            from groups g where g.org_id = o.id and not g.archived
                              and (m.role in ('owner','admin') or exists (select 1 from group_coaches gc where gc.group_id = g.id and gc.user_id = auth.uid()))), '[]'::jsonb))
        order by o.name)
      from org_members m join orgs o on o.id = m.org_id where m.user_id = auth.uid()), '[]'::jsonb),
    'trainee', coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'org_id', o.id, 'org', o.name, 'name', t.full_name,
        'share_health', t.share_health, 'share_journal', t.share_journal, 'guardian_consent', t.guardian_consent,
        'minor', (t.birth_year is not null and t.birth_year > extract(year from now())::int - 18),
        'groups', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'name', g.name, 'number', gm.number))
                            from group_members gm join groups g on g.id = gm.group_id where gm.trainee_id = t.id and gm.active), '[]'::jsonb)))
      from trainees t join orgs o on o.id = t.org_id where t.user_id = auth.uid() and t.active), '[]'::jsonb))
$$;
grant execute on function public.my_context to authenticated;
grant execute on function public.invite_info to anon, authenticated;

-- numbers of a group, for turning a recorded session (by number) into attendance and results
create or replace function public.group_numbers(g uuid) returns table (number int, trainee_id uuid, full_name text)
language sql stable security invoker set search_path = public as $$
  select gm.number, gm.trainee_id, t.full_name from group_members gm join trainees t on t.id = gm.trainee_id
  where gm.group_id = g and gm.active and gm.number is not null order by gm.number
$$;
grant execute on function public.group_numbers to authenticated;

-- creating an organization in one step (the owner row is added by the trigger)
create or replace function public.create_org(name text, city text default null, my_name text default null) returns uuid
language plpgsql security definer set search_path = public as $$
declare oid uuid; uid uuid := auth.uid();
begin
  if uid is null then raise exception 'not signed in'; end if;
  if char_length(coalesce(trim(name), '')) < 2 then raise exception 'צריך שם לארגון'; end if;
  if (select count(*) from org_members where user_id = uid and role = 'owner') >= 5 then raise exception 'אפשר לפתוח עד 5 ארגונים'; end if;
  insert into profiles(id, full_name) values (uid, coalesce(trim(my_name), '')) on conflict (id) do update set full_name = coalesce(nullif(trim(my_name), ''), profiles.full_name);
  insert into orgs(name, city, created_by) values (trim(name), nullif(trim(coalesce(city, '')), ''), uid) returning id into oid;
  return oid;
end $$;
grant execute on function public.create_org to authenticated;
