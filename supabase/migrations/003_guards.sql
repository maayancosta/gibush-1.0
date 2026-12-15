-- Consent belongs to the trainee; the organization belongs to the staff.
-- A trainee cannot move themselves between organizations or approve a guardian's consent,
-- and staff cannot switch on sharing for a trainee.
create or replace function public.guard_trainee() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.org_id <> old.org_id then raise exception 'אי אפשר להעביר חניך בין ארגונים'; end if;
  if old.user_id is not null and auth.uid() = old.user_id then
    if new.guardian_consent is distinct from old.guardian_consent or new.active is distinct from old.active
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
create trigger trainee_guard before update on public.trainees for each row execute function public.guard_trainee();

create or replace function public.guard_trainee_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  -- rows the staff create for people without an account never start with journal sharing
  if new.user_id is distinct from auth.uid() then new.share_journal := false; end if;
  return new;
end $$;
create trigger trainee_guard_ins before insert on public.trainees for each row execute function public.guard_trainee_insert();

-- keep updated_at honest for sync
create or replace function public.touch() returns trigger language plpgsql as $$ begin new.updated_at := now(); return new; end $$;
create trigger t_sessions before update on public.sessions for each row execute function public.touch();
create trigger t_workouts before update on public.workouts for each row execute function public.touch();
create trigger t_journal before update on public.journal for each row execute function public.touch();
