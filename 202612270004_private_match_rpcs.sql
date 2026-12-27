create schema if not exists app_private;
revoke all on schema app_private from public, anon, authenticated;
grant usage on schema app_private to authenticated;

alter function public.find_nearby_profiles(integer, integer) set schema app_private;
alter function public.pass_profile(uuid) set schema app_private;
alter function public.send_like(uuid) set schema app_private;
alter function public.list_my_matches() set schema app_private;
alter function public.block_profile(uuid) set schema app_private;

grant execute on function app_private.find_nearby_profiles(integer, integer) to authenticated;
grant execute on function app_private.pass_profile(uuid) to authenticated;
grant execute on function app_private.send_like(uuid) to authenticated;
grant execute on function app_private.list_my_matches() to authenticated;
grant execute on function app_private.block_profile(uuid) to authenticated;

create or replace function public.find_nearby_profiles(p_radius_km integer default 50, p_limit integer default 30)
returns table (
  profile_id uuid,
  display_name text,
  gender text,
  bio text,
  interests text[],
  avatar_url text,
  sun_sign text,
  distance_km integer
)
language sql
security invoker
set search_path = ''
as $$
  select * from app_private.find_nearby_profiles($1, $2);
$$;

create or replace function public.pass_profile(p_target_id uuid)
returns void
language sql
security invoker
set search_path = ''
as $$
  select app_private.pass_profile($1);
$$;

create or replace function public.send_like(p_target_id uuid)
returns jsonb
language sql
security invoker
set search_path = ''
as $$
  select app_private.send_like($1);
$$;

create or replace function public.list_my_matches()
returns table (
  match_id uuid,
  other_user_id uuid,
  display_name text,
  gender text,
  bio text,
  interests text[],
  avatar_url text,
  sun_sign text,
  expires_at timestamptz,
  last_message text,
  last_message_at timestamptz
)
language sql
security invoker
set search_path = ''
as $$
  select * from app_private.list_my_matches();
$$;

create or replace function public.block_profile(p_target_id uuid)
returns void
language sql
security invoker
set search_path = ''
as $$
  select app_private.block_profile($1);
$$;

revoke all on function public.find_nearby_profiles(integer, integer) from public, anon;
revoke all on function public.pass_profile(uuid) from public, anon;
revoke all on function public.send_like(uuid) from public, anon;
revoke all on function public.list_my_matches() from public, anon;
revoke all on function public.block_profile(uuid) from public, anon;
grant execute on function public.find_nearby_profiles(integer, integer) to authenticated;
grant execute on function public.pass_profile(uuid) to authenticated;
grant execute on function public.send_like(uuid) to authenticated;
grant execute on function public.list_my_matches() to authenticated;
grant execute on function public.block_profile(uuid) to authenticated;
