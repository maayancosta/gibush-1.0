-- A trainee can leave a group. Leaving the last group of an organization leaves the organization too,
-- so the staff no longer see the trainee's data. Joining again with a code brings everything back.
create or replace function public.leave_group(g uuid) returns jsonb
language plpgsql security definer set search_path = public, private as $$
declare uid uuid := auth.uid(); tid uuid; oid uuid; left_org boolean := false;
begin
  if uid is null then raise exception 'not signed in'; end if;
  select t.id, t.org_id into tid, oid from trainees t join group_members gm on gm.trainee_id = t.id
  where gm.group_id = g and t.user_id = uid limit 1;
  if tid is null then raise exception 'אתה לא בקבוצה הזאת'; end if;
  perform set_config('gibush.sys', '1', true);
  update group_members set active = false where group_id = g and trainee_id = tid;
  if not exists (select 1 from group_members where trainee_id = tid and active) then
    update trainees set active = false where id = tid; left_org := true;
  end if;
  return jsonb_build_object('left_org', left_org, 'org_id', oid);
end $$;
revoke execute on function public.leave_group from public, anon;
grant execute on function public.leave_group to authenticated;

-- leaving and joining again change "active", which a trainee may not change by hand: these two functions may
create or replace function private.guard_trainee() returns trigger
language plpgsql security definer set search_path = public, private as $$
begin
  if new.org_id <> old.org_id then raise exception 'אי אפשר להעביר חניך בין ארגונים'; end if;
  if old.user_id is not null and auth.uid() = old.user_id then
    if new.guardian_consent is distinct from old.guardian_consent
       or (new.active is distinct from old.active and coalesce(current_setting('gibush.sys', true), '') <> '1')
       or new.tags is distinct from old.tags or new.level is distinct from old.level or new.user_id is distinct from old.user_id then
      raise exception 'השינוי הזה נעשה על ידי הצוות';
    end if;
  else
    if new.share_health is distinct from old.share_health or new.share_journal is distinct from old.share_journal then
      raise exception 'רק החניך יכול לשנות מה הוא משתף';
    end if;
    if new.user_id is distinct from old.user_id then raise exception 'אי אפשר לשנות את החשבון של החניך'; end if;
  end if;
  return new;
end $$;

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
  perform set_config('gibush.sys', '1', true);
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
grant execute on function public.join_with_code to authenticated;
