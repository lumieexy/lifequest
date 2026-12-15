-- Security fixes: blocks cannot be lifted by the blocked person, profiles are private, avatars are safe.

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
