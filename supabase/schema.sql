-- LifeQuesting social features: run this once in Supabase > SQL Editor.
-- Safe to re-run: it creates what is missing and replaces policies and functions.

create extension if not exists pgcrypto;

-- 1. Profiles: the public face of each hero (username, friend code, level, avatar)
create table if not exists public.profiles (
  id uuid primary key references auth.users on delete cascade,
  username text unique not null check (username ~ '^[a-z0-9_]{3,20}$'),
  friend_code text unique not null default upper(substr(encode(gen_random_bytes(4), 'hex'), 1, 6)),
  hero jsonb not null default '{}'::jsonb,
  week_start date,
  week_xp int not null default 0 check (week_xp >= 0),
  updated_at timestamptz not null default now()
);
alter table public.profiles enable row level security;
-- The read policy is in section 11: it needs the friendship, party and duel tables below.
drop policy if exists "profiles insert own" on public.profiles;
create policy "profiles insert own" on public.profiles for insert to authenticated with check (id = auth.uid());
drop policy if exists "profiles update own" on public.profiles;
create policy "profiles update own" on public.profiles for update to authenticated
  using (id = auth.uid()) with check (id = auth.uid());

-- 2. Friendships: one row per pair of people
create table if not exists public.friendships (
  id bigint generated always as identity primary key,
  requester uuid not null references public.profiles on delete cascade,
  addressee uuid not null references public.profiles on delete cascade,
  status text not null default 'pending' check (status in ('pending', 'accepted', 'blocked')),
  blocked_by uuid references public.profiles on delete cascade,
  created_at timestamptz not null default now(),
  check (requester <> addressee)
);
create unique index if not exists friendships_pair on public.friendships
  (least(requester, addressee), greatest(requester, addressee));
alter table public.friendships enable row level security;
drop policy if exists "friendships read own" on public.friendships;
create policy "friendships read own" on public.friendships for select to authenticated
  using (auth.uid() in (requester, addressee));
drop policy if exists "friendships request" on public.friendships;
create policy "friendships request" on public.friendships for insert to authenticated
  with check (requester = auth.uid() and status = 'pending' and blocked_by is null);
-- Either person can remove a pending or accepted friendship; only the blocker can lift a block.
drop policy if exists "friendships remove" on public.friendships;
create policy "friendships remove" on public.friendships for delete to authenticated
  using (auth.uid() in (requester, addressee) and (status <> 'blocked' or blocked_by = auth.uid()));

create or replace function public.is_friend(a uuid, b uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from friendships f
    where f.status = 'accepted'
      and ((f.requester = a and f.addressee = b) or (f.requester = b and f.addressee = a)));
$$;

create or replace function public.accept_friend(req_id bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  update friendships set status = 'accepted'
   where id = req_id and addressee = auth.uid() and status = 'pending';
  if not found then raise exception 'No pending request to accept'; end if;
end $$;

create or replace function public.block_user(other uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if other = auth.uid() then raise exception 'You cannot block yourself'; end if;
  -- An existing block is left alone, so a blocked person cannot take it over and lift it.
  insert into friendships (requester, addressee, status, blocked_by)
  values (auth.uid(), other, 'blocked', auth.uid())
  on conflict (least(requester, addressee), greatest(requester, addressee))
  do update set status = 'blocked', blocked_by = auth.uid()
  where friendships.status <> 'blocked';
end $$;

-- 3. Chat between friends only
create table if not exists public.messages (
  id bigint generated always as identity primary key,
  sender uuid not null default auth.uid() references public.profiles on delete cascade,
  recipient uuid not null references public.profiles on delete cascade,
  body text not null check (char_length(body) between 1 and 500),
  created_at timestamptz not null default now()
);
create index if not exists messages_pair on public.messages (sender, recipient, created_at);
alter table public.messages enable row level security;
drop policy if exists "messages read own" on public.messages;
create policy "messages read own" on public.messages for select to authenticated
  using (auth.uid() in (sender, recipient));
drop policy if exists "messages send to friends" on public.messages;
create policy "messages send to friends" on public.messages for insert to authenticated
  with check (sender = auth.uid() and public.is_friend(sender, recipient));

-- 4. Reports (read them in the Supabase dashboard)
create table if not exists public.reports (
  id bigint generated always as identity primary key,
  reporter uuid not null default auth.uid() references public.profiles on delete cascade,
  reported uuid not null references public.profiles on delete cascade,
  reason text not null check (char_length(reason) between 1 and 500),
  message_id bigint references public.messages on delete set null,
  created_at timestamptz not null default now()
);
alter table public.reports enable row level security;
drop policy if exists "reports create" on public.reports;
create policy "reports create" on public.reports for insert to authenticated
  with check (reporter = auth.uid() and reported <> auth.uid());

-- 5. Party quests: do a quest together, everyone gets bonus XP when all finish
create table if not exists public.party_quests (
  id uuid primary key default gen_random_uuid(),
  creator uuid not null default auth.uid() references public.profiles on delete cascade,
  title text not null check (char_length(title) between 1 and 80),
  xp int not null check (xp in (30, 50, 100)),
  members uuid[] not null check (array_length(members, 1) between 2 and 5),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '7 days'
);
alter table public.party_quests enable row level security;

create or replace function public.can_party(m uuid[]) returns boolean
language sql stable security definer set search_path = public as $$
  select auth.uid() = any(m)
     and (select bool_and(x = auth.uid() or is_friend(auth.uid(), x)) from unnest(m) x)
     and (select count(distinct x) from unnest(m) x) = array_length(m, 1);
$$;
create or replace function public.in_party(q uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from party_quests p where p.id = q and auth.uid() = any(p.members));
$$;

drop policy if exists "party read members" on public.party_quests;
create policy "party read members" on public.party_quests for select to authenticated
  using (auth.uid() = any(members));
drop policy if exists "party create" on public.party_quests;
create policy "party create" on public.party_quests for insert to authenticated
  with check (creator = auth.uid() and public.can_party(members));
drop policy if exists "party delete creator" on public.party_quests;
create policy "party delete creator" on public.party_quests for delete to authenticated
  using (creator = auth.uid());

create table if not exists public.party_done (
  quest_id uuid not null references public.party_quests on delete cascade,
  user_id uuid not null default auth.uid() references public.profiles on delete cascade,
  done_at timestamptz not null default now(),
  primary key (quest_id, user_id)
);
alter table public.party_done enable row level security;
drop policy if exists "party_done read" on public.party_done;
create policy "party_done read" on public.party_done for select to authenticated
  using (public.in_party(quest_id));
drop policy if exists "party_done mark" on public.party_done;
create policy "party_done mark" on public.party_done for insert to authenticated
  with check (user_id = auth.uid() and public.in_party(quest_id));

-- 6. Weekly XP duels between friends
create table if not exists public.duels (
  id uuid primary key default gen_random_uuid(),
  a uuid not null default auth.uid() references public.profiles on delete cascade,
  b uuid not null references public.profiles on delete cascade,
  week_start date not null,
  status text not null default 'pending' check (status in ('pending', 'accepted', 'declined')),
  created_at timestamptz not null default now(),
  check (a <> b),
  unique (a, b, week_start)
);
alter table public.duels enable row level security;
drop policy if exists "duels read own" on public.duels;
create policy "duels read own" on public.duels for select to authenticated using (auth.uid() in (a, b));
drop policy if exists "duels challenge" on public.duels;
create policy "duels challenge" on public.duels for insert to authenticated
  with check (a = auth.uid() and status = 'pending' and public.is_friend(a, b));
drop policy if exists "duels cancel" on public.duels;
create policy "duels cancel" on public.duels for delete to authenticated
  using (a = auth.uid() and status = 'pending');

create or replace function public.respond_duel(duel_id uuid, accept boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  update duels set status = case when accept then 'accepted' else 'declined' end
   where id = duel_id and b = auth.uid() and status = 'pending';
  if not found then raise exception 'No pending duel to answer'; end if;
end $$;

grant execute on function public.is_friend(uuid, uuid), public.accept_friend(bigint), public.block_user(uuid),
  public.can_party(uuid[]), public.in_party(uuid), public.respond_duel(uuid, boolean) to authenticated;
revoke execute on function public.accept_friend(bigint), public.block_user(uuid), public.respond_duel(uuid, boolean) from anon;

-- 7. Live updates for chat, requests, party progress and duels
do $$
declare t text;
begin
  foreach t in array array['messages', 'friendships', 'party_done', 'duels'] loop
    if not exists (select 1 from pg_publication_tables
                   where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = t) then
      execute format('alter publication supabase_realtime add table public.%I', t);
    end if;
  end loop;
exception when undefined_object then
  raise notice 'Realtime publication not found; live updates are off until you enable Realtime.';
end $$;

-- 8. Cloud saves: your whole LifeQuesting progress, so it follows you to any device
create table if not exists public.saves (
  user_id uuid primary key references auth.users on delete cascade default auth.uid(),
  data jsonb not null,
  updated_at timestamptz not null default now(),
  check (pg_column_size(data) < 2000000)
);
alter table public.saves enable row level security;
drop policy if exists "saves own read" on public.saves;
create policy "saves own read" on public.saves for select to authenticated using (user_id = auth.uid());
drop policy if exists "saves own insert" on public.saves;
create policy "saves own insert" on public.saves for insert to authenticated with check (user_id = auth.uid());
drop policy if exists "saves own update" on public.saves;
create policy "saves own update" on public.saves for update to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());

-- 9. Feedback: reviews, ideas and bug reports (guests can send too)
create table if not exists public.feedback (
  id bigint generated always as identity primary key,
  created_at timestamptz not null default now(),
  kind text not null check (kind in ('review', 'idea', 'bug')),
  rating smallint check (rating between 1 and 5),
  message text check (char_length(message) <= 4000),
  email text check (char_length(email) <= 200),
  info text check (char_length(info) <= 1000),
  user_id uuid references auth.users on delete set null
);
alter table public.feedback enable row level security;
drop policy if exists "anyone can send feedback" on public.feedback;
create policy "anyone can send feedback" on public.feedback for insert to anon, authenticated
  with check (user_id is null or user_id = auth.uid());
grant insert on public.feedback to anon;

-- 10. Admins and the admin dashboard
alter table public.profiles add column if not exists last_seen timestamptz;
alter table public.profiles add column if not exists visits int not null default 0;

create table if not exists public.admins (
  user_id uuid primary key references auth.users on delete cascade
);
alter table public.admins enable row level security;
drop policy if exists "admins own select" on public.admins;
create policy "admins own select" on public.admins for select to authenticated using (user_id = auth.uid());

create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from admins where user_id = auth.uid());
$$;

drop policy if exists "admins read feedback" on public.feedback;
create policy "admins read feedback" on public.feedback for select to authenticated using (public.is_admin());

-- Called by the app each time someone opens it signed in
create or replace function public.touch_me() returns void
language sql security definer set search_path = public as $$
  update profiles set last_seen = now(), visits = visits + 1 where id = auth.uid();
$$;

create or replace function public.admin_stats() returns json
language plpgsql stable security definer set search_path = public as $$
declare res json;
begin
  if not is_admin() then raise exception 'Admins only'; end if;
  select json_build_object(
    'total_users', (select count(*) from auth.users),
    'new_7d', (select count(*) from auth.users u where u.created_at > now() - interval '7 days'),
    'active_7d', (select count(*) from profiles where last_seen > now() - interval '7 days'),
    'active_30d', (select count(*) from profiles where last_seen > now() - interval '30 days'),
    'friendships', (select count(*) from friendships where status = 'accepted'),
    'messages_7d', (select count(*) from messages where created_at > now() - interval '7 days'),
    'reports', (select count(*) from reports),
    'feedback', (select count(*) from feedback),
    'signups_by_day', (select coalesce(json_agg(json_build_object('day', d, 'n', n) order by d), '[]'::json)
      from (select (u.created_at at time zone 'utc')::date d, count(*) n from auth.users u
            where u.created_at > now() - interval '31 days' group by 1) x),
    'users', (select coalesce(json_agg(r), '[]'::json) from (
      select p.username, au.email, au.created_at, p.last_seen, p.visits,
             coalesce((p.hero ->> 'lvl')::int, 1) as level, p.week_xp
      from auth.users au left join profiles p on p.id = au.id
      order by au.created_at desc limit 1000) r),
    'recent_reports', (select coalesce(json_agg(r), '[]'::json) from (
      select rp.created_at, a.username as reporter, b.username as reported, rp.reason
      from reports rp left join profiles a on a.id = rp.reporter left join profiles b on b.id = rp.reported
      order by rp.created_at desc limit 100) r)
  ) into res;
  return res;
end $$;

-- Lets someone delete their own account and everything linked to it
create or replace function public.delete_my_account() returns void
language plpgsql security definer set search_path = public, auth as $$
begin
  if auth.uid() is null then raise exception 'Not signed in'; end if;
  delete from auth.users where id = auth.uid();
end $$;

revoke all on function public.is_admin(), public.touch_me(), public.admin_stats(), public.delete_my_account() from public;
grant execute on function public.is_admin(), public.touch_me(), public.admin_stats(), public.delete_my_account() to authenticated;

-- 11. Profile privacy and safe avatars
-- Profiles are visible to their owner and to people they are connected with, not to every account.
create or replace function public.can_see_profile(target uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select target = auth.uid()
    or exists (select 1 from friendships f
         where least(f.requester, f.addressee) = least(auth.uid(), target)
           and greatest(f.requester, f.addressee) = greatest(auth.uid(), target)
           and (f.status <> 'blocked' or f.blocked_by = auth.uid()))
    or exists (select 1 from party_quests p where auth.uid() = any(p.members) and target = any(p.members))
    or exists (select 1 from duels d where (d.a = auth.uid() and d.b = target) or (d.b = auth.uid() and d.a = target));
$$;
drop policy if exists "profiles read" on public.profiles;
create policy "profiles read" on public.profiles for select to authenticated using (public.can_see_profile(id));

-- Add a friend by exact username or friend code; returns only what the request needs.
create or replace function public.find_player(q text) returns table (id uuid, username text)
language sql stable security definer set search_path = public as $$
  select p.id, p.username from profiles p
  where p.friend_code = upper(q) or p.username = lower(q)
  order by (p.friend_code = upper(q)) desc limit 1;
$$;
revoke all on function public.can_see_profile(uuid), public.find_player(text) from public, anon;
grant execute on function public.can_see_profile(uuid), public.find_player(text) to authenticated;

-- Avatar colours are drawn on friends' screens, so only #rrggbb is accepted (this also protects cached old app versions).
create or replace function public.ok_avatar(hero jsonb) returns boolean
language sql immutable as $$
  select coalesce(bool_and(coalesce(hero #>> array['av', k], '#000000') ~ '^#[0-9a-fA-F]{6}$'), true)
  from unnest(array['skin', 'hairC', 'shirt', 'accC']) k;
$$;
update public.profiles set hero = hero - 'av' where not public.ok_avatar(hero);
alter table public.profiles drop constraint if exists profiles_avatar_colours;
alter table public.profiles add constraint profiles_avatar_colours check (public.ok_avatar(hero));

-- 12. Make yourself an admin (run once, with your own email):
--   insert into public.admins (user_id) select id from auth.users where email = 'you@example.com';
