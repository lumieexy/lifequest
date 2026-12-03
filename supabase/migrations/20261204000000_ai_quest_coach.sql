-- AI Quest Coach: a small daily limit so the AI feature can't be overused.
-- Safe to re-run.

create table if not exists public.ai_usage (
  user_id uuid not null references auth.users (id) on delete cascade,
  day date not null default (now() at time zone 'Asia/Singapore')::date,
  uses int not null default 0,
  primary key (user_id, day)
);

alter table public.ai_usage enable row level security;

drop policy if exists "read own ai usage" on public.ai_usage;
create policy "read own ai usage" on public.ai_usage
  for select to authenticated using (user_id = auth.uid());

-- Uses one AI credit for the signed-in user and says whether it was allowed.
-- Admins have no limit. Everyone else gets `daily_limit` uses per Singapore day.
create or replace function public.use_ai_credit(daily_limit int default 10)
returns json
language plpgsql security definer set search_path = public as $$
declare
  d date := (now() at time zone 'Asia/Singapore')::date;
  n int;
begin
  if auth.uid() is null then raise exception 'Not signed in'; end if;
  insert into ai_usage (user_id, day, uses) values (auth.uid(), d, 0)
    on conflict (user_id, day) do nothing;
  select uses into n from ai_usage where user_id = auth.uid() and day = d for update;
  if n >= daily_limit and not is_admin() then
    return json_build_object('ok', false, 'used', n, 'limit', daily_limit);
  end if;
  update ai_usage set uses = uses + 1 where user_id = auth.uid() and day = d;
  return json_build_object('ok', true, 'used', n + 1, 'limit', daily_limit);
end $$;

revoke all on function public.use_ai_credit(int) from public;
grant execute on function public.use_ai_credit(int) to authenticated;
