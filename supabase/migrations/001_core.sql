-- Gibush: shared data for large combat-fitness organizations.
-- Organization > branches > groups > coaches and trainees.
-- Every table is protected by row level security: staff see the trainees of their groups,
-- trainees see only themselves, and health or journal data is shared only with consent.

create extension if not exists pgcrypto;

-- ---------- people and organizations ----------
create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  full_name text not null default '' check (char_length(full_name) <= 60),
  phone text check (phone is null or char_length(phone) <= 20),
  created_at timestamptz not null default now()
);

create table public.orgs (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(name) between 2 and 80),
  city text check (city is null or char_length(city) <= 60),
  settings jsonb not null default '{}'::jsonb,
  created_by uuid not null default auth.uid() references auth.users(id),
  created_at timestamptz not null default now()
);

create table public.branches (
  id uuid primary key default gen_random_uuid(),
  org_id uuid not null references public.orgs(id) on delete cascade,
  name text not null check (char_length(name) between 1 and 60),
  city text check (city is null or char_length(city) <= 60),
  created_at timestamptz not null default now()
);
create index on public.branches(org_id);

-- staff: owner and admin see the whole organization; coach and assistant see the groups they are assigned to
create table public.org_members (
  org_id uuid not null references public.orgs(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  role text not null check (role in ('owner','admin','coach','assistant')),
  full_name text not null default '' check (char_length(full_name) <= 60),
  created_at timestamptz not null default now(),
  primary key (org_id, user_id)
);
create index on public.org_members(user_id);

create table public.groups (
  id uuid primary key default gen_random_uuid(),
  org_id uuid not null references public.orgs(id) on delete cascade,
  branch_id uuid references public.branches(id) on delete set null,
  name text not null check (char_length(name) between 1 and 60),
  prog text check (prog is null or char_length(prog) <= 10),
  days jsonb not null default '[]'::jsonb,
  place text check (place is null or char_length(place) <= 80),
  capacity int check (capacity is null or capacity between 1 and 500),
  archived boolean not null default false,
  created_at timestamptz not null default now()
);
create index on public.groups(org_id);

create table public.group_coaches (
  group_id uuid not null references public.groups(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  primary key (group_id, user_id)
);
create index on public.group_coaches(user_id);

create table public.trainees (
  id uuid primary key default gen_random_uuid(),
  org_id uuid not null references public.orgs(id) on delete cascade,
  user_id uuid references auth.users(id) on delete set null,
  full_name text not null check (char_length(full_name) between 1 and 60),
  birth_year int check (birth_year is null or birth_year between 1950 and 2020),
  phone text check (phone is null or char_length(phone) <= 20),
  prog text,
  gibush_date date,
  level numeric(3,1) check (level is null or level between 1 and 5),
  tags text[] not null default '{}',
  -- consent: what the trainee shares with the staff of this organization
  share_health boolean not null default true,
  share_journal boolean not null default false,
  guardian_consent boolean not null default false,
  active boolean not null default true,
  created_at timestamptz not null default now(),
  unique (org_id, user_id)
);
create index on public.trainees(org_id);
create index on public.trainees(user_id);

create table public.group_members (
  group_id uuid not null references public.groups(id) on delete cascade,
  trainee_id uuid not null references public.trainees(id) on delete cascade,
  number int check (number is null or number between 1 and 999),
  active boolean not null default true,
  joined_at timestamptz not null default now(),
  primary key (group_id, trainee_id),
  unique (group_id, number)
);
create index on public.group_members(trainee_id);

-- ---------- what happens in training ----------
create table public.sessions (
  id uuid primary key default gen_random_uuid(),
  org_id uuid not null references public.orgs(id) on delete cascade,
  group_id uuid references public.groups(id) on delete set null,
  local_id text check (local_id is null or char_length(local_id) <= 40),
  date date not null,
  prog text,
  title text check (title is null or char_length(title) <= 80),
  n int check (n is null or n between 1 and 500),
  data jsonb not null default '{}'::jsonb,
  created_by uuid default auth.uid() references auth.users(id),
  updated_at timestamptz not null default now(),
  deleted boolean not null default false,
  unique (org_id, created_by, local_id)
);
create index on public.sessions(org_id, date desc);
create index on public.sessions(group_id, date desc);

create table public.attendance (
  session_id uuid not null references public.sessions(id) on delete cascade,
  trainee_id uuid not null references public.trainees(id) on delete cascade,
  status text not null check (status in ('present','late','absent','excused','quit','injured','dq')),
  primary key (session_id, trainee_id)
);
create index on public.attendance(trainee_id);

create table public.results (
  id bigint generated always as identity primary key,
  session_id uuid not null references public.sessions(id) on delete cascade,
  trainee_id uuid not null references public.trainees(id) on delete cascade,
  act text not null check (char_length(act) <= 60),
  kind text not null check (kind in ('order','score','march','time','test')),
  place int,
  of_n int,
  value numeric,
  unit text check (unit is null or char_length(unit) <= 12),
  note text check (note is null or char_length(note) <= 300)
);
create index on public.results(trainee_id);
create index on public.results(session_id);

-- ---------- the trainee's own data ----------
create table public.workouts (
  id uuid primary key default gen_random_uuid(),
  trainee_id uuid not null references public.trainees(id) on delete cascade,
  date date not null,
  title text check (title is null or char_length(title) <= 80),
  done text not null check (done in ('done','part','no')),
  rpe int check (rpe is null or rpe between 0 and 10),
  minutes int check (minutes is null or minutes between 0 and 600),
  updated_at timestamptz not null default now(),
  unique (trainee_id, date, title)
);
create table public.checks (
  trainee_id uuid not null references public.trainees(id) on delete cascade,
  date date not null,
  sleep int check (sleep between 1 and 3), energy int check (energy between 1 and 3), sore int check (sore between 1 and 3),
  primary key (trainee_id, date)
);
create table public.pain (
  id uuid primary key default gen_random_uuid(),
  trainee_id uuid not null references public.trainees(id) on delete cascade,
  area text not null check (char_length(area) <= 30),
  level int check (level between 1 and 3),
  started date not null default current_date,
  resolved date,
  note text check (note is null or char_length(note) <= 200)
);
create table public.tests (
  id uuid primary key default gen_random_uuid(),
  trainee_id uuid not null references public.trainees(id) on delete cascade,
  date date not null,
  kind text not null check (kind in ('run3','pull','push','sit','plank','sprint','other')),
  value numeric not null
);
create table public.journal (
  id uuid primary key default gen_random_uuid(),
  trainee_id uuid not null references public.trainees(id) on delete cascade,
  date date not null,
  title text check (title is null or char_length(title) <= 80),
  keep text check (keep is null or char_length(keep) <= 500),
  fix text check (fix is null or char_length(fix) <= 500),
  free text check (free is null or char_length(free) <= 2000),
  shared boolean not null default false,
  updated_at timestamptz not null default now(),
  unique (trainee_id, date)
);
create index on public.workouts(trainee_id, date desc);
create index on public.pain(trainee_id);
create index on public.tests(trainee_id, date desc);
create index on public.journal(trainee_id, date desc);

-- ---------- invites and published content ----------
create table public.invites (
  code text primary key check (code ~ '^[A-Z2-9]{6,10}$'),
  org_id uuid not null references public.orgs(id) on delete cascade,
  group_id uuid references public.groups(id) on delete cascade,
  role text not null check (role in ('trainee','coach','assistant','admin')),
  created_by uuid not null default auth.uid() references auth.users(id),
  expires_at timestamptz not null default now() + interval '30 days',
  max_uses int not null default 200 check (max_uses between 1 and 2000),
  uses int not null default 0
);
create index on public.invites(org_id);

create table public.content (
  org_id uuid primary key references public.orgs(id) on delete cascade,
  data jsonb not null default '{}'::jsonb,
  version int not null default 1,
  updated_by uuid default auth.uid(),
  updated_at timestamptz not null default now()
);
