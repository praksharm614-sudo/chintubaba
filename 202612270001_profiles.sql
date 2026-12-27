revoke execute on function public.rls_auto_enable() from public, anon, authenticated;

create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  display_name text not null check (char_length(display_name) between 1 and 80),
  gender text not null check (gender in ('Woman', 'Man', 'Non-binary', 'Prefer not to say')),
  preferred_gender text not null default 'Everyone' check (preferred_gender in ('Everyone', 'Woman', 'Man')),
  birth_date date not null,
  birth_time time,
  birth_place text,
  current_area text,
  discovery_opt_in boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table public.profiles enable row level security;

revoke all on table public.profiles from anon, public;
grant select, insert, update, delete on table public.profiles to authenticated;

create policy "profiles_select_own"
  on public.profiles for select to authenticated
  using (auth.uid() = id);

create policy "profiles_insert_own"
  on public.profiles for insert to authenticated
  with check (auth.uid() = id);

create policy "profiles_update_own"
  on public.profiles for update to authenticated
  using (auth.uid() = id)
  with check (auth.uid() = id);

create policy "profiles_delete_own"
  on public.profiles for delete to authenticated
  using (auth.uid() = id);
