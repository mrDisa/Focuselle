-- Apply only to the dedicated Focuselle Supabase project. All direct writes
-- are blocked; the authenticated RPC serializes per-account CAS exchanges.
begin;
create table public.focuselle_sync_records (
  user_id uuid not null references auth.users(id) on delete cascade,
  kind text not null check (kind in ('task','subtask','goal','session','visit','goalDay')),
  id text not null check (length(id) between 1 and 160),
  payload text check (payload is null or octet_length(payload) <= 100000),
  revision integer not null check (revision between 1 and 2000000000),
  primary key(user_id, kind, id)
);
alter table public.focuselle_sync_records enable row level security;
create policy focuselle_sync_owner_select on public.focuselle_sync_records for select to authenticated using (auth.uid() = user_id);
revoke all on public.focuselle_sync_records from public, anon, authenticated;
-- No direct SELECT grant; use the bounded RPC only. RLS is defense in depth.
create function public.focuselle_sync_exchange(changes jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog as $$
declare
  uid uuid := auth.uid(); c jsonb; k text; ident text; p text; expected integer;
  previous public.focuselle_sync_records%rowtype; obj jsonb; allowed text[]; required text[]; uuid_re constant text := '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$';
  conflicts jsonb := '[]'::jsonb; result jsonb;
begin
  if uid is null then raise insufficient_privilege using message = 'Authentication required'; end if;
  if changes is null or jsonb_typeof(changes) <> 'array' or jsonb_array_length(changes) > 10000
     or octet_length(changes::text) > 8000000 then raise invalid_parameter_value using message='Invalid changes'; end if;
  -- Prevent two devices from concurrently advancing the same account revisions.
  perform pg_advisory_xact_lock(hashtextextended(uid::text, 4268));
  if exists (select 1 from jsonb_array_elements(changes) x group by x->>'kind', x->>'id' having count(*) > 1) then
    raise invalid_parameter_value using message='Duplicate changes'; end if;
  for c in select value from jsonb_array_elements(changes) loop
    if jsonb_typeof(c) <> 'object' or exists (select 1 from jsonb_object_keys(c) x where x not in ('kind','id','payload','revision'))
      or coalesce(jsonb_typeof(c->'kind'),'') <> 'string' or coalesce(jsonb_typeof(c->'id'),'') <> 'string'
      or coalesce(jsonb_typeof(c->'revision'),'') <> 'number' or (c->>'revision') !~ '^[0-9]{1,10}$'
      or coalesce(jsonb_typeof(c->'payload'),'null') not in ('string','null') then
      raise invalid_parameter_value using message='Invalid row'; end if;
    k := c->>'kind'; ident := c->>'id'; p := c->>'payload'; expected := (c->>'revision')::integer;
    if k not in ('task','subtask','goal','session','visit','goalDay') or length(ident) not between 1 and 160
      or expected not between 0 and 1999999999 or coalesce(octet_length(p),0) > 100000 then
      raise invalid_parameter_value using message='Invalid row'; end if;
    -- Validate accepted IDs even for tombstones. An authenticated client cannot
    -- upload arbitrary passive-history fields through a manipulated payload.
    if k in ('task','subtask','goal') and ident !~ uuid_re then raise invalid_parameter_value using message='Invalid id'; end if;
    if k='session' and ident !~ uuid_re and regexp_replace(ident,'^manual-(task|goal)-','') !~ uuid_re then raise invalid_parameter_value using message='Invalid session id'; end if;
    if k='visit' and (ident !~ '^\d{4}-\d{2}-\d{2}$' or to_char(ident::date,'YYYY-MM-DD')<>ident) then raise invalid_parameter_value using message='Invalid visit id'; end if;
    if k='goalDay' and (length(ident)<>47 or substring(ident from 1 for 10) !~ '^\d{4}-\d{2}-\d{2}$' or to_char(substring(ident from 1 for 10)::date,'YYYY-MM-DD')<>substring(ident from 1 for 10) or substring(ident from 11 for 1)<>'.' or substring(ident from 12) !~ uuid_re) then raise invalid_parameter_value using message='Invalid day id'; end if;
    if p is not null then
      obj := p::jsonb;
      if k='visit' then
        if obj <> to_jsonb(ident) then raise invalid_parameter_value using message='Invalid visit'; end if;
      else
        allowed := case k when 'task' then array['id','title','plannedDay','estimate','isCompleted','completedAt','sortOrder','details']
          when 'subtask' then array['id','taskID','title','isCompleted','sortOrder']
          when 'goal' then array['id','title','period','targetMinutes','taskIDs']
          when 'session' then array['id','taskID','taskTitle','startedAt','endedAt','focusSeconds','status','localDay','timeZoneID','goalID','goalTitle','focusSpans','legacyFocusSeconds']
          else array['day','goalID','title','targetSeconds','seconds'] end;
        required := case k when 'task' then array['id','title','plannedDay','estimate','isCompleted','sortOrder','details']
          when 'subtask' then array['id','taskID','title','isCompleted','sortOrder']
          when 'goal' then allowed when 'session' then array['id','startedAt','endedAt','focusSeconds','status','localDay','timeZoneID'] else allowed end;
        if jsonb_typeof(obj)<>'object' or not (obj ?& required) or exists (select 1 from jsonb_object_keys(obj) x where x <> all(allowed)) then raise invalid_parameter_value using message='Unsupported payload'; end if;
        if k<>'goalDay' and (jsonb_typeof(obj->'id')<>'string' or obj->>'id' is distinct from ident) then raise invalid_parameter_value using message='Invalid payload id'; end if;
        if k in ('task','subtask','goal','goalDay') and (jsonb_typeof(obj->'title')<>'string' or length(trim(obj->>'title'))=0 or octet_length(obj->>'title')>10000) then raise invalid_parameter_value using message='Invalid title'; end if;
        if k in ('task','subtask') then
          if jsonb_typeof(obj->'sortOrder')<>'number' or (obj->>'sortOrder') !~ '^-?[0-9]+$' or (obj->>'sortOrder')::numeric not between -1000000000 and 1000000000 or jsonb_typeof(obj->'isCompleted')<>'boolean' then raise invalid_parameter_value using message='Invalid task data'; end if;
        end if;
        if k='task' and (jsonb_typeof(obj->'details')<>'string' or octet_length(obj->>'details')>80000 or jsonb_typeof(obj->'estimate')<>'number' or (obj->>'estimate') !~ '^[0-9]+$' or (obj->>'estimate')::numeric not between 1 and 100000 or jsonb_typeof(obj->'plannedDay')<>'string' or coalesce(obj->>'plannedDay','') !~ '^\d{4}-\d{2}-\d{2}$' or to_char((obj->>'plannedDay')::date,'YYYY-MM-DD')<>(obj->>'plannedDay')
           or (obj ? 'completedAt' and (jsonb_typeof(obj->'completedAt')<>'number' or (obj->>'completedAt')::numeric not between -2208988800 and 7258118400))) then raise invalid_parameter_value using message='Invalid task'; end if;
        if k='subtask' and (jsonb_typeof(obj->'taskID')<>'string' or coalesce(obj->>'taskID','') !~ uuid_re) then raise invalid_parameter_value using message='Invalid subtask'; end if;
        if k='goal' then
          if jsonb_typeof(obj->'period')<>'string' or obj->>'period' not in ('day','week') or jsonb_typeof(obj->'targetMinutes')<>'number' or (obj->>'targetMinutes') !~ '^[0-9]+$' or (obj->>'targetMinutes')::numeric not between 1 and 10080
            or jsonb_typeof(obj->'taskIDs')<>'array' then raise invalid_parameter_value using message='Invalid goal'; end if;
          if exists (select 1 from jsonb_array_elements(obj->'taskIDs') x where jsonb_typeof(x)<>'string' or (x#>>'{}') !~ uuid_re)
            or (select jsonb_agg(x order by x collate "C") from (select distinct x from jsonb_array_elements_text(obj->'taskIDs') x) d) is distinct from nullif(obj->'taskIDs','[]'::jsonb) then raise invalid_parameter_value using message='Invalid task link'; end if;
        end if;
        if k='session' then
          if jsonb_typeof(obj->'status')<>'string' or obj->>'status' not in ('completed','interrupted') or jsonb_typeof(obj->'localDay')<>'string' or coalesce(obj->>'localDay','') !~ '^\d{4}-\d{2}-\d{2}$' or to_char((obj->>'localDay')::date,'YYYY-MM-DD')<>(obj->>'localDay')
            or jsonb_typeof(obj->'startedAt')<>'number' or jsonb_typeof(obj->'endedAt')<>'number' or jsonb_typeof(obj->'focusSeconds')<>'number'
            or (obj->>'startedAt')::numeric not between -2208988800 and 7258118400 or (obj->>'endedAt')::numeric not between -2208988800 and 7258118400
            or (obj->>'endedAt')::numeric < (obj->>'startedAt')::numeric or (obj->>'focusSeconds')::numeric not between 0 and 60000000
            or (obj ? 'taskID' and (jsonb_typeof(obj->'taskID')<>'string' or coalesce(obj->>'taskID','') !~ uuid_re)) or (obj ? 'goalID' and (jsonb_typeof(obj->'goalID')<>'string' or coalesce(obj->>'goalID','') !~ uuid_re))
            or jsonb_typeof(obj->'timeZoneID')<>'string' or octet_length(obj->>'timeZoneID')>128
            or (obj ? 'taskTitle' and (jsonb_typeof(obj->'taskTitle')<>'string' or octet_length(obj->>'taskTitle')>10000))
            or (obj ? 'goalTitle' and (jsonb_typeof(obj->'goalTitle')<>'string' or octet_length(obj->>'goalTitle')>10000))
            or (obj ? 'legacyFocusSeconds' and (jsonb_typeof(obj->'legacyFocusSeconds')<>'number' or (obj->>'legacyFocusSeconds')::numeric not between 0 and 60000000)) then raise invalid_parameter_value using message='Invalid session'; end if;
          if obj ? 'focusSpans' then
            if jsonb_typeof(obj->'focusSpans')<>'array' then raise invalid_parameter_value using message='Invalid spans'; end if;
            if exists (select 1 from jsonb_array_elements(obj->'focusSpans') x where jsonb_typeof(x)<>'object' or not (x ?& array['start','end'])
                or (select count(*) from jsonb_object_keys(x))<>2 or jsonb_typeof(x->'start')<>'number' or jsonb_typeof(x->'end')<>'number'
                or (x->>'start')::numeric not between -2208988800 and 7258118400 or (x->>'end')::numeric not between -2208988800 and 7258118400 or (x->>'end')::numeric < (x->>'start')::numeric) then raise invalid_parameter_value using message='Invalid span'; end if;
          end if;
        end if;
        if k='goalDay' and (jsonb_typeof(obj->'day')<>'string' or jsonb_typeof(obj->'goalID')<>'string' or ((obj->>'day')||'.'||(obj->>'goalID')) is distinct from ident or jsonb_typeof(obj->'targetSeconds')<>'number' or jsonb_typeof(obj->'seconds')<>'number' or (obj->>'targetSeconds')::numeric not between 0.000001 and 604800 or (obj->>'seconds')::numeric not between 0 and 60000000) then raise invalid_parameter_value using message='Invalid goal day'; end if;
      end if;
    end if;
    select * into previous from public.focuselle_sync_records where user_id=uid and kind=k and id=ident;
    if (not found and expected<>0) or (found and previous.revision<>expected and previous.payload is distinct from p) then
      conflicts := conflicts || jsonb_build_array(jsonb_build_object('kind',k,'id',ident));
    end if;
  end loop;
  if jsonb_array_length(conflicts)=0 then
    for c in select value from jsonb_array_elements(changes) loop
      k := c->>'kind'; ident := c->>'id'; p := c->>'payload';
      insert into public.focuselle_sync_records(user_id,kind,id,payload,revision) values(uid,k,ident,p,1)
      on conflict (user_id,kind,id) do update set payload=excluded.payload,revision=focuselle_sync_records.revision+1
      where focuselle_sync_records.payload is distinct from excluded.payload;
    end loop;
  end if;
  -- Bound the full-history protocol. Fail atomically rather than truncate rows
  -- (truncation could be misread as deletions by an older device).
  if (select count(*) from public.focuselle_sync_records where user_id=uid)>10000 then
    raise program_limit_exceeded using message='Account sync limit'; end if;
  select jsonb_build_object('records',coalesce(jsonb_agg(jsonb_build_object('kind',kind,'id',id,'payload',payload,'revision',revision) order by kind,id),'[]'::jsonb),'conflicts',conflicts)
    into result from public.focuselle_sync_records where user_id=uid;
  if octet_length(result::text)>7500000 then raise program_limit_exceeded using message='Account sync limit'; end if;
  return result;
end $$;
revoke all on function public.focuselle_sync_exchange(jsonb) from public, anon;
grant execute on function public.focuselle_sync_exchange(jsonb) to authenticated;
commit;
