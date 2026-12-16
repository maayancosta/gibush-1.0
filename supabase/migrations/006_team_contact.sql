-- The next round: many journal pages a day, notes from the coach, messages to the coach,
-- "coming / not coming" for the next session, and a friendlier way to join a group.

-- 1. journal: more than one page a day (each page has its own id already)
alter table public.journal drop constraint if exists journal_trainee_id_date_key;

-- 2. a note from the coach to one trainee: what to keep, what to improve
create table public.coach_notes (
  id uuid primary key default gen_random_uuid(),
  trainee_id uuid not null references public.trainees(id) on delete cascade,
  author uuid not null default auth.uid() references auth.users(id) on delete cascade,
  author_name text check (author_name is null or char_length(author_name) <= 60),
  date date not null default current_date,
  keep text check (keep is null or char_length(keep) <= 500),
  fix text check (fix is null or char_length(fix) <= 500),
  created_at timestamptz not null default now(),
  seen_at timestamptz,
  check (keep is not null or fix is not null)
);
create index on public.coach_notes(trainee_id, created_at desc);
alter table public.coach_notes enable row level security;
create policy "staff write notes" on public.coach_notes for insert with check (private.staff_sees(trainee_id) and author = auth.uid());
create policy "staff read notes" on public.coach_notes for select using (private.staff_sees(trainee_id));
create policy "trainee reads own notes" on public.coach_notes for select using (private.is_me(trainee_id));
create policy "trainee marks seen" on public.coach_notes for update using (private.is_me(trainee_id)) with check (private.is_me(trainee_id));

-- 3. messages between a trainee and the staff of the group
create table public.messages (
  id uuid primary key default gen_random_uuid(),
  trainee_id uuid not null references public.trainees(id) on delete cascade,
  from_staff boolean not null default false,
  author uuid not null default auth.uid() references auth.users(id) on delete cascade,
  author_name text check (author_name is null or char_length(author_name) <= 60),
  kind text not null default 'text' check (kind in ('text','absent','question','pain')),
  body text not null check (char_length(body) between 1 and 1000),
  created_at timestamptz not null default now(),
  read_by_staff_at timestamptz,
  read_by_trainee_at timestamptz,
  closed_at timestamptz
);
create index on public.messages(trainee_id, created_at desc);
alter table public.messages enable row level security;
create policy "read own thread" on public.messages for select using (private.is_me(trainee_id) or private.staff_sees(trainee_id));
create policy "trainee writes" on public.messages for insert with check (private.is_me(trainee_id) and not from_staff and author = auth.uid());
create policy "staff writes" on public.messages for insert with check (private.staff_sees(trainee_id) and from_staff and author = auth.uid());
create policy "mark read" on public.messages for update using (private.is_me(trainee_id) or private.staff_sees(trainee_id))
  with check (private.is_me(trainee_id) or private.staff_sees(trainee_id));

-- 4. coming / not coming to a scheduled session (the schedule is the coach's published content, ids are text)
create table public.rsvp (
  trainee_id uuid not null references public.trainees(id) on delete cascade,
  sched_id text not null check (char_length(sched_id) between 1 and 60),
  date date not null,
  status text not null check (status in ('yes','no')),
  note text check (note is null or char_length(note) <= 200),
  updated_at timestamptz not null default now(),
  primary key (trainee_id, sched_id)
);
create index on public.rsvp(sched_id);
alter table public.rsvp enable row level security;
create policy "own answer" on public.rsvp for all using (private.is_me(trainee_id)) with check (private.is_me(trainee_id));
create policy "staff read answers" on public.rsvp for select using (private.staff_sees(trainee_id));

-- guards: each side may change only its own marks, and nobody floods the coach

create or replace function private.guard_note_update() returns trigger
language plpgsql security definer set search_path = public, private as $$
begin
  if not private.staff_sees(old.trainee_id) then
    new.trainee_id := old.trainee_id; new.author := old.author; new.author_name := old.author_name; new.date := old.date;
    new.keep := old.keep; new.fix := old.fix; new.created_at := old.created_at;
  end if;
  return new;
end $$;
create trigger t_note_update before update on public.coach_notes for each row execute function private.guard_note_update();

create or replace function private.guard_message_update() returns trigger
language plpgsql security definer set search_path = public, private as $$
begin
  new.trainee_id := old.trainee_id; new.from_staff := old.from_staff; new.author := old.author; new.author_name := old.author_name;
  new.kind := old.kind; new.body := old.body; new.created_at := old.created_at;
  if private.staff_sees(old.trainee_id) and not private.is_me(old.trainee_id) then
    new.read_by_trainee_at := old.read_by_trainee_at;
  else
    new.read_by_staff_at := old.read_by_staff_at; new.closed_at := old.closed_at;
  end if;
  return new;
end $$;
create trigger t_message_update before update on public.messages for each row execute function private.guard_message_update();

create or replace function private.message_rate() returns trigger
language plpgsql security definer set search_path = public, private as $$
begin
  if (select count(*) from messages where author = new.author and created_at > now() - interval '1 hour') >= 30 then
    raise exception 'שלחת הרבה הודעות בשעה האחרונה. אפשר לנסות שוב בעוד כמה דקות';
  end if;
  new.created_at := now();
  return new;
end $$;
create trigger t_message_rate before insert on public.messages for each row execute function private.message_rate();
revoke execute on function private.guard_note_update(), private.guard_message_update(), private.message_rate() from public, anon, authenticated;

-- 5. joining: short codes, a richer preview card, and joining twice is not an error
create or replace function public.new_invite(o uuid, g uuid, r text, days int default 30, maxu int default 200) returns text
language plpgsql security invoker set search_path = public as $$
declare c text; abc text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'; i int;
begin
  loop
    c := '';
    for i in 1..6 loop c := c || substr(abc, 1 + floor(random() * length(abc))::int, 1); end loop;
    exit when not exists (select 1 from invites where code = c);
  end loop;
  insert into invites(code, org_id, group_id, role, expires_at, max_uses)
  values (c, o, g, r, now() + make_interval(days => greatest(1, least(days, 365))), greatest(1, least(maxu, 2000)));
  return c;
end $$;

create or replace function public.invite_info(c text) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'org', o.name, 'city', o.city, 'group', g.name, 'role', i.role,
    'ok', i.expires_at > now() and i.uses < i.max_uses,
    'team', ct.data #>> '{profile,team}',
    'coach', split_part(coalesce(ct.data #>> '{profile,name}', pr.full_name, ''), ' ', 1),
    'color', ct.data #>> '{teamPage,color}', 'icon', ct.data #>> '{teamPage,icon}', 'motto', ct.data #>> '{teamPage,motto}')
  from invites i join orgs o on o.id = i.org_id left join groups g on g.id = i.group_id
  left join content ct on ct.org_id = i.org_id left join profiles pr on pr.id = i.created_by
  where i.code = upper(trim(c))
$$;
grant execute on function public.invite_info to anon, authenticated;

create or replace function public.join_with_code(c text, name text, birth int default null, prog text default null) returns jsonb
language plpgsql security definer set search_path = public, private as $$
declare inv invites; tid uuid; uid uuid := auth.uid(); num int; was boolean := false;
begin
  if uid is null then raise exception 'not signed in'; end if;
  select * into inv from invites where code = upper(trim(c)) for update;
  if not found then raise exception 'הקוד לא נמצא'; end if;
  if char_length(coalesce(trim(name), '')) < 2 then raise exception 'צריך שם'; end if;
  if inv.role = 'trainee' then
    select t.id into tid from trainees t where t.org_id = inv.org_id and t.user_id = uid;
    was := tid is not null and (inv.group_id is null or exists (select 1 from group_members where group_id = inv.group_id and trainee_id = tid and active));
  else
    was := exists (select 1 from org_members where org_id = inv.org_id and user_id = uid)
      and (inv.group_id is null or exists (select 1 from group_coaches where group_id = inv.group_id and user_id = uid));
  end if;
  if was then
    return jsonb_build_object('status', 'already', 'org_id', inv.org_id, 'role', inv.role, 'trainee_id', tid, 'group_id', inv.group_id,
      'group_name', (select gg.name from groups gg where gg.id = inv.group_id));
  end if;
  if inv.expires_at < now() or inv.uses >= inv.max_uses then raise exception 'הקוד כבר לא בתוקף'; end if;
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
  return jsonb_build_object('status', 'joined', 'org_id', inv.org_id, 'role', inv.role, 'trainee_id', tid, 'group_id', inv.group_id,
    'group_name', (select gg.name from groups gg where gg.id = inv.group_id));
end $$;
revoke execute on function public.join_with_code from public, anon;
grant execute on function public.join_with_code to authenticated;
