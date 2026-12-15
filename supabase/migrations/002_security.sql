-- Who sees what. Helper functions run as the definer so policies stay fast and do not recurse.

create or replace function public.my_role(o uuid) returns text
language sql stable security definer set search_path = public as $$
  select role from org_members where org_id = o and user_id = auth.uid()
$$;

create or replace function public.is_staff(o uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from org_members where org_id = o and user_id = auth.uid())
$$;

create or replace function public.is_admin(o uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from org_members where org_id = o and user_id = auth.uid() and role in ('owner','admin'))
$$;

-- a coach sees a trainee who is in one of the coach's groups; owners and admins see everyone in the org
create or replace function public.staff_sees(t uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from trainees tr join org_members m on m.org_id = tr.org_id and m.user_id = auth.uid()
    where tr.id = t and (
      m.role in ('owner','admin')
      or exists (select 1 from group_members gm join group_coaches gc on gc.group_id = gm.group_id
                 where gm.trainee_id = tr.id and gc.user_id = auth.uid())
    ))
$$;

-- health data (workouts, checks, pain, tests): the trainee allowed it, and a guardian allowed it for minors
create or replace function public.staff_sees_health(t uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select staff_sees(t) and exists (
    select 1 from trainees tr where tr.id = t and tr.share_health
      and (tr.guardian_consent or tr.birth_year is null or tr.birth_year <= extract(year from now())::int - 18))
$$;

create or replace function public.staff_sees_journal(t uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select staff_sees_health(t) and exists (select 1 from trainees tr where tr.id = t and tr.share_journal)
$$;

create or replace function public.is_me(t uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from trainees where id = t and user_id = auth.uid())
$$;

create or replace function public.trainee_in_org(o uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from trainees where org_id = o and user_id = auth.uid() and active)
$$;

create or replace function public.coaches_group(g uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from group_coaches where group_id = g and user_id = auth.uid())
    or exists (select 1 from groups gr where gr.id = g and is_admin(gr.org_id))
$$;


create or replace function public.in_my_group(g uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from group_members gm join trainees t on t.id = gm.trainee_id where gm.group_id = g and t.user_id = auth.uid())
$$;
create or replace function public.group_org(g uuid) returns uuid
language sql stable security definer set search_path = public as $$ select org_id from groups where id = g $$;
create or replace function public.session_org(sid uuid) returns uuid
language sql stable security definer set search_path = public as $$ select org_id from sessions where id = sid $$;
create or replace function public.attended(sid uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from attendance a join trainees t on t.id = a.trainee_id where a.session_id = sid and t.user_id = auth.uid())
$$;

-- the creator of an organization becomes its owner, with a first branch
create or replace function public.on_org_created() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into org_members(org_id, user_id, role, full_name)
  values (new.id, new.created_by, 'owner', coalesce((select full_name from profiles where id = new.created_by), ''));
  insert into branches(org_id, name, city) values (new.id, 'סניף ראשי', new.city);
  insert into content(org_id) values (new.id);
  return new;
end $$;
create trigger org_created after insert on public.orgs for each row execute function public.on_org_created();

-- ---------- row level security ----------
alter table public.profiles enable row level security;
alter table public.orgs enable row level security;
alter table public.branches enable row level security;
alter table public.org_members enable row level security;
alter table public.groups enable row level security;
alter table public.group_coaches enable row level security;
alter table public.trainees enable row level security;
alter table public.group_members enable row level security;
alter table public.sessions enable row level security;
alter table public.attendance enable row level security;
alter table public.results enable row level security;
alter table public.workouts enable row level security;
alter table public.checks enable row level security;
alter table public.pain enable row level security;
alter table public.tests enable row level security;
alter table public.journal enable row level security;
alter table public.invites enable row level security;
alter table public.content enable row level security;

create policy "own profile" on public.profiles for all using (id = auth.uid()) with check (id = auth.uid());
create policy "staff names" on public.profiles for select using (
  exists (select 1 from org_members a join org_members b on a.org_id = b.org_id where a.user_id = auth.uid() and b.user_id = profiles.id));

create policy "see my orgs" on public.orgs for select using (is_staff(id) or trainee_in_org(id));
create policy "create org" on public.orgs for insert to authenticated with check (created_by = auth.uid());
create policy "admins edit org" on public.orgs for update using (is_admin(id)) with check (is_admin(id));
create policy "owner deletes org" on public.orgs for delete using (my_role(id) = 'owner');

create policy "see branches" on public.branches for select using (is_staff(org_id) or trainee_in_org(org_id));
create policy "admins manage branches" on public.branches for all using (is_admin(org_id)) with check (is_admin(org_id));

create policy "staff see staff" on public.org_members for select using (is_staff(org_id));
create policy "admins manage staff" on public.org_members for all using (is_admin(org_id) and role <> 'owner') with check (is_admin(org_id) and role <> 'owner');
create policy "leave org" on public.org_members for delete using (user_id = auth.uid() and role <> 'owner');

create policy "see groups" on public.groups for select using (is_staff(org_id) or in_my_group(id));
create policy "admins manage groups" on public.groups for all using (is_admin(org_id)) with check (is_admin(org_id));
create policy "coaches edit their groups" on public.groups for update using (coaches_group(id)) with check (coaches_group(id));

create policy "staff see coaches" on public.group_coaches for select using (is_staff(group_org(group_id)));
create policy "admins assign coaches" on public.group_coaches for all using (is_admin(group_org(group_id))) with check (is_admin(group_org(group_id)));

create policy "trainee sees self" on public.trainees for select using (user_id = auth.uid());
create policy "staff see trainees" on public.trainees for select using (staff_sees(id) or (is_staff(org_id) and my_role(org_id) in ('owner','admin')));
create policy "staff add trainees" on public.trainees for insert with check (is_staff(org_id) and my_role(org_id) <> 'assistant');
create policy "staff edit trainees" on public.trainees for update using (staff_sees(id)) with check (staff_sees(id));
create policy "trainee edits self" on public.trainees for update using (user_id = auth.uid()) with check (user_id = auth.uid());
create policy "admins remove trainees" on public.trainees for delete using (is_admin(org_id));

create policy "see memberships" on public.group_members for select using (coaches_group(group_id) or is_me(trainee_id) or is_admin(group_org(group_id)));
create policy "coaches manage memberships" on public.group_members for all using (coaches_group(group_id)) with check (coaches_group(group_id));

create policy "staff see sessions" on public.sessions for select using (is_staff(org_id) and (group_id is null or coaches_group(group_id) or my_role(org_id) in ('owner','admin')));
create policy "staff write sessions" on public.sessions for insert with check (is_staff(org_id) and created_by = auth.uid() and (group_id is null or coaches_group(group_id)));
create policy "staff edit sessions" on public.sessions for update using (is_staff(org_id) and (created_by = auth.uid() or (group_id is not null and coaches_group(group_id))))
  with check (is_staff(org_id));
create policy "trainee sees own sessions" on public.sessions for select using (attended(id));

create policy "staff see attendance" on public.attendance for select using (staff_sees(trainee_id));
create policy "trainee sees own attendance" on public.attendance for select using (is_me(trainee_id));
create policy "staff write attendance" on public.attendance for all using (is_staff(session_org(session_id)) and staff_sees(trainee_id))
  with check (is_staff(session_org(session_id)) and staff_sees(trainee_id));

create policy "staff see results" on public.results for select using (staff_sees(trainee_id));
create policy "trainee sees own results" on public.results for select using (is_me(trainee_id));
create policy "staff write results" on public.results for all using (is_staff(session_org(session_id)) and staff_sees(trainee_id))
  with check (is_staff(session_org(session_id)) and staff_sees(trainee_id));

-- the trainee owns these; staff read them only with consent
create policy "own workouts" on public.workouts for all using (is_me(trainee_id)) with check (is_me(trainee_id));
create policy "staff read workouts" on public.workouts for select using (staff_sees_health(trainee_id));
create policy "own checks" on public.checks for all using (is_me(trainee_id)) with check (is_me(trainee_id));
create policy "staff read checks" on public.checks for select using (staff_sees_health(trainee_id));
create policy "own pain" on public.pain for all using (is_me(trainee_id)) with check (is_me(trainee_id));
create policy "staff read pain" on public.pain for select using (staff_sees_health(trainee_id));
create policy "own tests" on public.tests for all using (is_me(trainee_id)) with check (is_me(trainee_id));
create policy "staff read tests" on public.tests for select using (staff_sees_health(trainee_id));
create policy "staff record tests" on public.tests for insert with check (staff_sees(trainee_id));
create policy "own journal" on public.journal for all using (is_me(trainee_id)) with check (is_me(trainee_id));
create policy "staff read shared pages" on public.journal for select using (shared and staff_sees_journal(trainee_id));

create policy "staff see invites" on public.invites for select using (is_staff(org_id));
create policy "staff create invites" on public.invites for insert with check (
  is_staff(org_id) and created_by = auth.uid()
  and (role = 'trainee' or (role in ('coach','assistant') and is_admin(org_id)) or (role = 'admin' and my_role(org_id) = 'owner'))
  and (group_id is null or coaches_group(group_id)));
create policy "staff remove invites" on public.invites for delete using (is_staff(org_id) and (created_by = auth.uid() or is_admin(org_id)));

create policy "read content" on public.content for select using (is_staff(org_id) or trainee_in_org(org_id));
create policy "staff publish content" on public.content for update using (is_staff(org_id) and my_role(org_id) <> 'assistant') with check (is_staff(org_id));

-- ---------- joining with a code ----------
create or replace function public.new_invite(o uuid, g uuid, r text, days int default 30, maxu int default 200) returns text
language plpgsql security invoker set search_path = public as $$
declare c text; abc text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'; i int;
begin
  loop
    c := '';
    for i in 1..8 loop c := c || substr(abc, 1 + floor(random() * length(abc))::int, 1); end loop;
    exit when not exists (select 1 from invites where code = c);
  end loop;
  insert into invites(code, org_id, group_id, role, expires_at, max_uses)
  values (c, o, g, r, now() + make_interval(days => greatest(1, least(days, 365))), greatest(1, least(maxu, 2000)));
  return c;
end $$;

create or replace function public.invite_info(c text) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('org', o.name, 'city', o.city, 'group', g.name, 'role', i.role, 'ok', i.expires_at > now() and i.uses < i.max_uses)
  from invites i join orgs o on o.id = i.org_id left join groups g on g.id = i.group_id
  where i.code = upper(trim(c))
$$;

create or replace function public.join_with_code(c text, name text, birth int default null, prog text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare inv invites; tid uuid; uid uuid := auth.uid(); num int;
begin
  if uid is null then raise exception 'not signed in'; end if;
  select * into inv from invites where code = upper(trim(c)) for update;
  if not found then raise exception 'הקוד לא נמצא'; end if;
  if inv.expires_at < now() or inv.uses >= inv.max_uses then raise exception 'הקוד כבר לא בתוקף'; end if;
  if char_length(coalesce(trim(name), '')) < 2 then raise exception 'צריך שם'; end if;
  insert into profiles(id, full_name) values (uid, trim(name)) on conflict (id) do update set full_name = excluded.full_name where profiles.full_name = '';
  if inv.role = 'trainee' then
    insert into trainees(org_id, user_id, full_name, birth_year, prog)
    values (inv.org_id, uid, trim(name), birth, prog)
    on conflict (org_id, user_id) do update set active = true
    returning id into tid;
    if inv.group_id is not null then
      select coalesce(max(number), 0) + 1 into num from group_members where group_id = inv.group_id;
      insert into group_members(group_id, trainee_id, number) values (inv.group_id, tid, num)
      on conflict (group_id, trainee_id) do update set active = true;
    end if;
  else
    insert into org_members(org_id, user_id, role, full_name) values (inv.org_id, uid, inv.role, trim(name))
    on conflict (org_id, user_id) do nothing;
    if inv.group_id is not null then
      insert into group_coaches(group_id, user_id) values (inv.group_id, uid) on conflict do nothing;
    end if;
  end if;
  update invites set uses = uses + 1 where code = inv.code;
  return jsonb_build_object('org_id', inv.org_id, 'role', inv.role, 'trainee_id', tid, 'group_id', inv.group_id);
end $$;

-- ---------- one call for the coach dashboard: every trainee the caller may see, with the last 28 days ----------
create or replace function public.roster_stats(o uuid, g uuid default null) returns table (
  trainee_id uuid, full_name text, number int, group_id uuid, active boolean, minor boolean,
  sessions_28 int, present_28 int, avg_pct numeric, last_seen date,
  workouts_7 int, load_7 int, open_pain int, last_check int, journal_shared int)
language sql stable security invoker set search_path = public as $$
  with t as (
    select tr.*, gm.number, gm.group_id
    from trainees tr left join group_members gm on gm.trainee_id = tr.id and gm.active
    where tr.org_id = o and (g is null or gm.group_id = g)
  ), att as (
    select a.trainee_id, count(*) n, count(*) filter (where a.status in ('present','late')) p, max(s.date) last
    from attendance a join sessions s on s.id = a.session_id
    where s.org_id = o and s.date >= current_date - 28 and not s.deleted group by a.trainee_id
  ), res as (
    select r.trainee_id, avg(case when r.kind = 'order' and r.of_n > 1 then 100.0 * (1 - (r.place - 1)::numeric / (r.of_n - 1)) end) pct
    from results r join sessions s on s.id = r.session_id where s.org_id = o and s.date >= current_date - 28 group by r.trainee_id
  ), w as (
    select trainee_id, count(*) filter (where done <> 'no') n, coalesce(sum(coalesce(rpe, 5) * coalesce(minutes, 0)) filter (where done <> 'no'), 0) load
    from workouts where date >= current_date - 7 group by trainee_id
  )
  select t.id, t.full_name, t.number, t.group_id, t.active,
    (t.birth_year is not null and t.birth_year > extract(year from now())::int - 18),
    coalesce(att.n, 0)::int, coalesce(att.p, 0)::int, round(res.pct, 0), att.last,
    coalesce(w.n, 0)::int, coalesce(w.load, 0)::int,
    (select count(*) from pain p where p.trainee_id = t.id and p.resolved is null)::int,
    (select (c.sleep + c.energy + (4 - c.sore)) from checks c where c.trainee_id = t.id order by c.date desc limit 1),
    (select count(*) from journal j where j.trainee_id = t.id and j.shared and j.date >= current_date - 28)::int
  from t left join att on att.trainee_id = t.id left join res on res.trainee_id = t.id left join w on w.trainee_id = t.id
  order by t.number nulls last, t.full_name
$$;

grant execute on function public.new_invite, public.invite_info, public.join_with_code, public.roster_stats to authenticated;
revoke execute on function public.join_with_code from public, anon;
