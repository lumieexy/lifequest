-- Friend lookups must be about the caller, and PUBLIC should not be able to run
-- these security definer functions. Policies that call is_friend always pass
-- the caller as one of the two ids, so they keep working.

create or replace function public.is_friend(a uuid, b uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select auth.uid() in (a, b) and exists (select 1 from friendships f
    where f.status = 'accepted'
      and ((f.requester = a and f.addressee = b) or (f.requester = b and f.addressee = a)));
$$;

revoke execute on function public.is_friend(uuid, uuid) from public, anon;
revoke execute on function public.accept_friend(bigint) from public;
revoke execute on function public.block_user(uuid) from public;
revoke execute on function public.respond_duel(uuid, boolean) from public;
revoke execute on function public.can_party(uuid[]) from public, anon;
revoke execute on function public.in_party(uuid) from public, anon;
