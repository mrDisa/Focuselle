-- Separate from authentication metadata. No client-supplied owner or public lookup.
begin;
create table public.focuselle_profiles (
  user_id uuid primary key references auth.users(id) on delete cascade,
  revision bigint not null check (revision > 0),
  profile jsonb not null check (octet_length(profile::text) <= 90000)
);
alter table public.focuselle_profiles enable row level security;
revoke all on public.focuselle_profiles from public, anon, authenticated;
create policy profile_owner on public.focuselle_profiles for select to authenticated using (auth.uid() = user_id);

create function public.focuselle_profile_v1(expected bigint, proposed jsonb default null)
returns jsonb language plpgsql security definer set search_path = pg_catalog as $$
declare
  owner_id uuid := auth.uid();
  rev bigint;
  current_value jsonb;
  picture bytea;
begin
  if owner_id is null then raise insufficient_privilege; end if;
  if expected is null or expected < 0 then raise invalid_parameter_value; end if;
  if proposed is not null then
    if jsonb_typeof(proposed) <> 'object' or octet_length(proposed::text) > 90000
       or proposed - array['name','nickname','photo'] <> '{}'::jsonb
       or jsonb_typeof(proposed->'name') is distinct from 'string'
       or jsonb_typeof(proposed->'nickname') is distinct from 'string'
       or length(proposed->>'name') > 60 or btrim(proposed->>'name') <> proposed->>'name'
       or (proposed->>'name') ~ U&'[[:cntrl:]\061C\200E\200F\202A-\202E\2066-\2069]'
       or (proposed->>'nickname') collate "C" !~ '^[A-Za-z0-9_]{0,32}$'
    then raise invalid_parameter_value; end if;
    if proposed ? 'photo' then
      if jsonb_typeof(proposed->'photo') <> 'string' or length(proposed->>'photo') > 87384
        then raise invalid_parameter_value; end if;
      picture := decode(proposed->>'photo','base64');
      if octet_length(picture) not between 100 and 65536
         or substr(picture,1,3) <> decode('ffd8ff','hex')
         or substr(picture,octet_length(picture)-1) <> decode('ffd9','hex')
      then raise invalid_parameter_value; end if;
    end if;
  end if;
  perform pg_advisory_xact_lock(hashtextextended(owner_id::text, 7130));
  select p.revision,p.profile into rev,current_value from public.focuselle_profiles p where p.user_id=owner_id;
  if not found then
    rev := 0;
    current_value := '{"name":"","nickname":""}'::jsonb;
  end if;
  -- Stale proposals return the current row. A retry of the same value is a no-op.
  if proposed is not null and rev = expected and proposed <> current_value then
    rev := rev + 1;
    current_value := proposed;
    insert into public.focuselle_profiles(user_id,revision,profile) values(owner_id,rev,current_value)
      on conflict (user_id) do update set revision=excluded.revision, profile=excluded.profile;
  end if;
  return jsonb_build_object('revision',rev,'value',current_value);
end $$;
revoke all on function public.focuselle_profile_v1(bigint,jsonb) from public,anon;
grant execute on function public.focuselle_profile_v1(bigint,jsonb) to authenticated;
commit;
