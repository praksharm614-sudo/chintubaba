alter table public.profiles
  drop constraint profiles_discovery_coordinates_check,
  add constraint profiles_discovery_coordinates_check check (
    (location_lat is null and location_lng is null)
    or (
      discovery_opt_in
      and location_lat is not null
      and location_lng is not null
      and location_lat between -90 and 90
      and location_lng between -180 and 180
    )
  );
