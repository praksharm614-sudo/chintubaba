alter table public.profiles
  add column bio text not null default '' check (char_length(bio) <= 500),
  add column interests text[] not null default '{}' check (cardinality(interests) <= 12),
  add column avatar_url text check (char_length(avatar_url) <= 2048),
  add column location_lat double precision,
  add column location_lng double precision,
  add constraint profiles_discovery_coordinates_check check (
    (location_lat is null and location_lng is null)
    or (discovery_opt_in and location_lat between -90 and 90 and location_lng between -180 and 180)
  );

create or replace function public.enforce_adult_profile()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.birth_date > current_date - interval '18 years' then
    raise exception 'ChintuBaBa matching is for adults 18 and older';
  end if;
  if not new.discovery_opt_in then
    new.location_lat := null;
    new.location_lng := null;
  end if;
  return new;
end;
$$;
create trigger profiles_enforce_adult_and_location_consent
  before insert or update of birth_date, discovery_opt_in, location_lat, location_lng
  on public.profiles
  for each row execute function public.enforce_adult_profile();

create or replace function public.sun_sign_for_birth(p_birth_date date)
returns text
language sql
immutable
set search_path = ''
as $$
  select case
    when (extract(month from p_birth_date)=3 and extract(day from p_birth_date)>=21) or (extract(month from p_birth_date)=4 and extract(day from p_birth_date)<=19) then 'Aries'
    when (extract(month from p_birth_date)=4 and extract(day from p_birth_date)>=20) or (extract(month from p_birth_date)=5 and extract(day from p_birth_date)<=20) then 'Taurus'
    when (extract(month from p_birth_date)=5 and extract(day from p_birth_date)>=21) or (extract(month from p_birth_date)=6 and extract(day from p_birth_date)<=20) then 'Gemini'
    when (extract(month from p_birth_date)=6 and extract(day from p_birth_date)>=21) or (extract(month from p_birth_date)=7 and extract(day from p_birth_date)<=22) then 'Cancer'
    when (extract(month from p_birth_date)=7 and extract(day from p_birth_date)>=23) or (extract(month from p_birth_date)=8 and extract(day from p_birth_date)<=22) then 'Leo'
    when (extract(month from p_birth_date)=8 and extract(day from p_birth_date)>=23) or (extract(month from p_birth_date)=9 and extract(day from p_birth_date)<=22) then 'Virgo'
    when (extract(month from p_birth_date)=9 and extract(day from p_birth_date)>=23) or (extract(month from p_birth_date)=10 and extract(day from p_birth_date)<=22) then 'Libra'
    when (extract(month from p_birth_date)=10 and extract(day from p_birth_date)>=23) or (extract(month from p_birth_date)=11 and extract(day from p_birth_date)<=21) then 'Scorpio'
    when (extract(month from p_birth_date)=11 and extract(day from p_birth_date)>=22) or (extract(month from p_birth_date)=12 and extract(day from p_birth_date)<=21) then 'Sagittarius'
    when (extract(month from p_birth_date)=12 and extract(day from p_birth_date)>=22) or (extract(month from p_birth_date)=1 and extract(day from p_birth_date)<=19) then 'Capricorn'
    when (extract(month from p_birth_date)=1 and extract(day from p_birth_date)>=20) or (extract(month from p_birth_date)=2 and extract(day from p_birth_date)<=18) then 'Aquarius'
    else 'Pisces'
  end;
$$;

create table public.likes (
  user_id uuid not null references auth.users(id) on delete cascade,
  target_id uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, target_id),
  check (user_id <> target_id)
);
alter table public.likes enable row level security;
revoke all on public.likes from public, anon, authenticated;

create table public.passes (
  user_id uuid not null references auth.users(id) on delete cascade,
  target_id uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, target_id),
  check (user_id <> target_id)
);
alter table public.passes enable row level security;
revoke all on public.passes from public, anon, authenticated;

create table public.matches (
  id uuid primary key default gen_random_uuid(),
  user_a uuid not null references auth.users(id) on delete cascade,
  user_b uuid not null references auth.users(id) on delete cascade,
  created_by uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default (now() + interval '6 days'),
  check (user_a < user_b),
  unique (user_a, user_b)
);
alter table public.matches enable row level security;
revoke all on public.matches from public, anon;
grant select on public.matches to authenticated;
create policy "matches_read_participant"
  on public.matches for select to authenticated
  using ((auth.uid() = user_a or auth.uid() = user_b) and expires_at > now());

create table public.match_usage (
  user_id uuid primary key references auth.users(id) on delete cascade,
  free_matches_used integer not null default 0 check (free_matches_used >= 0),
  paid_until timestamptz,
  updated_at timestamptz not null default now()
);
alter table public.match_usage enable row level security;
revoke all on public.match_usage from public, anon;
grant select on public.match_usage to authenticated;
create policy "match_usage_read_own"
  on public.match_usage for select to authenticated
  using (auth.uid() = user_id);

create table public.messages (
  id uuid primary key default gen_random_uuid(),
  match_id uuid not null references public.matches(id) on delete cascade,
  sender_id uuid not null references auth.users(id) on delete cascade,
  body text not null check (char_length(body) between 1 and 2000),
  created_at timestamptz not null default now()
);
create index messages_match_created_idx on public.messages (match_id, created_at);
alter table public.messages enable row level security;
revoke all on public.messages from public, anon;
grant select, insert on public.messages to authenticated;
create policy "messages_read_match_participant"
  on public.messages for select to authenticated
  using (exists (
    select 1 from public.matches m
    where m.id = match_id and m.expires_at > now()
      and auth.uid() in (m.user_a, m.user_b)
  ));
create policy "messages_send_match_participant"
  on public.messages for insert to authenticated
  with check (sender_id = auth.uid() and exists (
    select 1 from public.matches m
    where m.id = match_id and m.expires_at > now()
      and auth.uid() in (m.user_a, m.user_b)
  ));

create table public.user_blocks (
  blocker_id uuid not null references auth.users(id) on delete cascade,
  blocked_id uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (blocker_id, blocked_id),
  check (blocker_id <> blocked_id)
);
alter table public.user_blocks enable row level security;
revoke all on public.user_blocks from public, anon, authenticated;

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
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_viewer public.profiles%rowtype;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  select * into v_viewer from public.profiles where id = v_user;
  if not found or not v_viewer.discovery_opt_in or v_viewer.location_lat is null then
    return;
  end if;
  return query
  select c.id, c.display_name, c.gender, c.bio, c.interests, c.avatar_url,
    public.sun_sign_for_birth(c.birth_date), round(c.distance)::integer
  from (
    select p.id, p.display_name, p.gender, p.bio, p.interests, p.avatar_url, p.birth_date,
      6371.0 * 2.0 * asin(sqrt(least(1.0,
        power(sin(radians(p.location_lat - v_viewer.location_lat) / 2.0), 2)
        + cos(radians(v_viewer.location_lat)) * cos(radians(p.location_lat))
        * power(sin(radians(p.location_lng - v_viewer.location_lng) / 2.0), 2)
      ))) as distance
    from public.profiles p
    where p.id <> v_user and p.discovery_opt_in
      and p.location_lat is not null and p.location_lng is not null
      and p.birth_date <= current_date - interval '18 years'
      and (v_viewer.preferred_gender = 'Everyone' or p.gender = v_viewer.preferred_gender)
      and (p.preferred_gender = 'Everyone' or p.preferred_gender = v_viewer.gender)
      and not exists (select 1 from public.passes x where x.user_id = v_user and x.target_id = p.id)
      and not exists (select 1 from public.matches m where m.expires_at > now() and ((m.user_a=v_user and m.user_b=p.id) or (m.user_b=v_user and m.user_a=p.id)))
      and not exists (select 1 from public.user_blocks b where (b.blocker_id=v_user and b.blocked_id=p.id) or (b.blocker_id=p.id and b.blocked_id=v_user))
  ) c
  where c.distance <= greatest(1, least(coalesce(p_radius_km, 50), 100))
  order by c.distance
  limit greatest(1, least(coalesce(p_limit, 30), 50));
end;
$$;

create or replace function public.pass_profile(p_target_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if p_target_id = auth.uid() then raise exception 'Cannot pass your own profile'; end if;
  insert into public.passes(user_id, target_id) values (auth.uid(), p_target_id) on conflict do nothing;
end;
$$;

create or replace function public.send_like(p_target_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_match_id uuid;
  v_existing uuid;
  v_used integer;
  v_paid_until timestamptz;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  if p_target_id = v_user then raise exception 'Cannot like your own profile'; end if;
  if not exists (select 1 from public.find_nearby_profiles(100, 50) p where p.profile_id = p_target_id) then
    raise exception 'Profile is not available for matching';
  end if;
  delete from public.matches
  where user_a=least(v_user,p_target_id) and user_b=greatest(v_user,p_target_id) and expires_at <= now();
  insert into public.likes(user_id, target_id) values (v_user, p_target_id) on conflict do nothing;
  if not exists (select 1 from public.likes where user_id=p_target_id and target_id=v_user) then
    return jsonb_build_object('matched', false, 'requires_subscription', false);
  end if;
  select id into v_existing from public.matches
  where user_a=least(v_user,p_target_id) and user_b=greatest(v_user,p_target_id) and expires_at > now();
  if v_existing is not null then
    return jsonb_build_object('matched', true, 'match_id', v_existing, 'requires_subscription', false);
  end if;
  insert into public.match_usage(user_id) values (v_user) on conflict do nothing;
  select free_matches_used, paid_until into v_used, v_paid_until
  from public.match_usage where user_id=v_user for update;
  if v_used >= 5 and (v_paid_until is null or v_paid_until <= now()) then
    return jsonb_build_object('matched', false, 'requires_subscription', true, 'free_matches_used', v_used);
  end if;
  insert into public.matches(user_a,user_b,created_by)
  values (least(v_user,p_target_id),greatest(v_user,p_target_id),v_user)
  on conflict (user_a,user_b) do nothing returning id into v_match_id;
  if v_match_id is null then
    select id into v_match_id from public.matches
    where user_a=least(v_user,p_target_id) and user_b=greatest(v_user,p_target_id) and expires_at > now();
  elsif v_paid_until is null or v_paid_until <= now() then
    update public.match_usage set free_matches_used=free_matches_used+1, updated_at=now() where user_id=v_user;
  end if;
  return jsonb_build_object('matched', true, 'match_id', v_match_id, 'requires_subscription', false);
end;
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
stable
security definer
set search_path = ''
as $$
  select m.id, p.id, p.display_name, p.gender, p.bio, p.interests, p.avatar_url,
    public.sun_sign_for_birth(p.birth_date), m.expires_at, latest.body, latest.created_at
  from public.matches m
  join public.profiles p on p.id = case when m.user_a=auth.uid() then m.user_b else m.user_a end
  left join lateral (select msg.body,msg.created_at from public.messages msg where msg.match_id=m.id order by msg.created_at desc limit 1) latest on true
  where auth.uid() in (m.user_a,m.user_b) and m.expires_at > now()
  order by coalesce(latest.created_at,m.created_at) desc;
$$;

create or replace function public.block_profile(p_target_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if p_target_id = auth.uid() then raise exception 'Cannot block your own profile'; end if;
  insert into public.user_blocks(blocker_id,blocked_id) values (auth.uid(),p_target_id) on conflict do nothing;
  delete from public.matches where (user_a=least(auth.uid(),p_target_id) and user_b=greatest(auth.uid(),p_target_id));
  delete from public.likes where (user_id=auth.uid() and target_id=p_target_id) or (user_id=p_target_id and target_id=auth.uid());
  delete from public.passes where (user_id=auth.uid() and target_id=p_target_id) or (user_id=p_target_id and target_id=auth.uid());
end;
$$;

revoke all on function public.sun_sign_for_birth(date) from public, anon, authenticated;
revoke all on function public.find_nearby_profiles(integer,integer) from public, anon;
revoke all on function public.pass_profile(uuid) from public, anon;
revoke all on function public.send_like(uuid) from public, anon;
revoke all on function public.list_my_matches() from public, anon;
revoke all on function public.block_profile(uuid) from public, anon;
grant execute on function public.find_nearby_profiles(integer,integer) to authenticated;
grant execute on function public.pass_profile(uuid) to authenticated;
grant execute on function public.send_like(uuid) to authenticated;
grant execute on function public.list_my_matches() to authenticated;
grant execute on function public.block_profile(uuid) to authenticated;

create extension if not exists pg_cron with schema pg_catalog;
select cron.schedule('chintubaba-delete-expired-matches','*/15 * * * *','delete from public.matches where expires_at <= now()');

do $$
begin
  if exists (select 1 from pg_publication where pubname='supabase_realtime')
    and not exists (select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='messages') then
    alter publication supabase_realtime add table public.messages;
  end if;
end;
$$;
