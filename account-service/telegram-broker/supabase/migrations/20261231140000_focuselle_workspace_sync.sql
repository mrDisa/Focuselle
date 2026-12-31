-- Add calendar/activity workspace CAS without changing the deployed focus RPC.
begin;
create schema focuselle_sync_private;
revoke all on schema focuselle_sync_private from public, anon, authenticated, service_role;
create table public.focuselle_day_sync_records (
  user_id uuid not null references auth.users(id) on delete cascade,
  kind text not null check (kind in ('activity','plan','entry','habit','habitCheck','assignment','favorite','hidden','focusLink','proGoalPreference','proTemplate')),
  id text not null check (length(id) between 1 and 160),
  payload text check (payload is null or octet_length(payload)<=100000),
  revision integer not null check (revision between 1 and 2000000000),
  primary key(user_id,kind,id)
);
alter table public.focuselle_day_sync_records enable row level security;
create policy focuselle_day_sync_owner_select on public.focuselle_day_sync_records for select to authenticated using (auth.uid()=user_id);
revoke all on public.focuselle_day_sync_records from public, anon, authenticated, service_role;

create function focuselle_sync_private.valid_id(v text) returns boolean language sql immutable set search_path=pg_catalog as $$
select coalesce(v ~ '^[A-Za-z0-9_-]{1,128}$',false) $$;
create function focuselle_sync_private.valid_uuid(v text) returns boolean language sql immutable set search_path=pg_catalog as $$
select coalesce(v ~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',false) $$;
create function focuselle_sync_private.valid_day(v text) returns boolean language plpgsql stable set search_path=pg_catalog as $$
begin
  return coalesce(v ~ '^\d{4}-\d{2}-\d{2}$' and to_char(v::date,'YYYY-MM-DD')=v,false);
exception when datetime_field_overflow or invalid_datetime_format then return false;
end $$;
create function focuselle_sync_private.shape(v jsonb, required text[], allowed text[]) returns boolean language plpgsql immutable set search_path=pg_catalog as $$
begin
  if coalesce(jsonb_typeof(v),'')<>'object' then return false; end if;
  return v ?& required and not exists(select 1 from jsonb_object_keys(v) k where k<>all(allowed));
end $$;
create function focuselle_sync_private.valid_string(v jsonb, lo integer, hi integer) returns boolean language sql immutable set search_path=pg_catalog as $$
select coalesce(jsonb_typeof(v)='string' and octet_length(v#>>'{}') between lo and hi,false) $$;
create function focuselle_sync_private.valid_int(v jsonb, lo numeric, hi numeric) returns boolean language sql immutable set search_path=pg_catalog as $$
select case when jsonb_typeof(v)='number' and (v#>>'{}') ~ '^-?[0-9]+$' then (v#>>'{}')::numeric between lo and hi else false end $$;
create function focuselle_sync_private.valid_instant(v jsonb) returns boolean language sql immutable set search_path=pg_catalog as $$
select case when jsonb_typeof(v)='number' then (v#>>'{}')::numeric between -2208988800 and 7258118400 else false end $$;
create function focuselle_sync_private.valid_pastime(v jsonb) returns boolean language plpgsql immutable set search_path=pg_catalog as $$
begin
  return focuselle_sync_private.shape(v,array['id','category','minutes','energy','resource'],array['id','category','minutes','energy','resource','name','detail'])
    and focuselle_sync_private.valid_string(v->'id',1,128) and focuselle_sync_private.valid_id(v->>'id')
    and focuselle_sync_private.valid_string(v->'category',1,200) and length(v->>'category')<=50
    and focuselle_sync_private.valid_string(v->'resource',1,200) and length(v->>'resource')<=50
    and focuselle_sync_private.valid_int(v->'minutes',1,1440) and focuselle_sync_private.valid_int(v->'energy',0,2)
    and (not v?'name' or focuselle_sync_private.valid_string(v->'name',0,10000))
    and (not v?'detail' or focuselle_sync_private.valid_string(v->'detail',0,80000));
end $$;

create function focuselle_sync_private.valid_payload(k text, ident text, v jsonb) returns boolean language plpgsql stable set search_path=pg_catalog as $$
declare x jsonb; r jsonb; need text[]; allow text[];
begin
  -- Key restrictions apply to tombstones as well as live records.
  if k='habitCheck' then
    if ident !~ '^[A-Za-z0-9_-]{1,128}\|\d{4}-\d{2}-\d{2}$' or not focuselle_sync_private.valid_day(split_part(ident,'|',2)) then return false; end if;
  elsif k='proGoalPreference' then
    if not focuselle_sync_private.valid_uuid(ident) then return false; end if;
  elsif not focuselle_sync_private.valid_id(ident) then return false;
  end if;
  if v is null then return true; end if;
  need := case k when 'activity' then array['id','category','minutes','energy','resource']
    when 'plan' then array['id','item','day'] when 'entry' then array['id','item','start','end']
    when 'focusLink' then array['id','item','start','finished'] when 'habitCheck' then array['id','itemID','day']
    when 'assignment' then array['id','goalID'] when 'proGoalPreference' then array['id','priority']
    when 'proTemplate' then array['id','name','items'] else array['id'] end;
  allow := case k when 'activity' then need||array['name','detail'] when 'plan' then need||array['startMinute','completedAt','review']
    when 'entry' then need||array['goalID','planID','loggedMinutes'] when 'focusLink' then need||array['planID','groupID']
    when 'proGoalPreference' then need||array['deadlineDay'] else need end;
  if not focuselle_sync_private.shape(v,need,allow) or not focuselle_sync_private.valid_string(v->'id',1,160) or v->>'id' is distinct from ident then return false; end if;
  if k='activity' then return focuselle_sync_private.valid_pastime(v); end if;
  if k='plan' then
    if not focuselle_sync_private.valid_pastime(v->'item') or not focuselle_sync_private.valid_string(v->'day',10,10) or not focuselle_sync_private.valid_day(v->>'day') then return false; end if;
    if v?'startMinute' and (not focuselle_sync_private.valid_int(v->'startMinute',0,1439) or (v->>'startMinute')::numeric+(v->'item'->>'minutes')::numeric>1440) then return false; end if;
    if v?'completedAt' and not focuselle_sync_private.valid_instant(v->'completedAt') then return false; end if;
    if v?'review' then
      r:=v->'review';
      if not focuselle_sync_private.shape(r,array['outcome'],array['outcome','entryID','minutes']) or not focuselle_sync_private.valid_string(r->'outcome',1,7) then return false; end if;
      if r->>'outcome'='skipped' then return not (r?'entryID' or r?'minutes' or v?'completedAt'); end if;
      return coalesce(r->>'outcome' in ('done','partial') and ((r->>'outcome'='done')=(v?'completedAt'))
        and focuselle_sync_private.valid_string(r->'entryID',1,128) and focuselle_sync_private.valid_id(r->>'entryID') and focuselle_sync_private.valid_int(r->'minutes',1,1440),false);
    end if;
    return true;
  elsif k='entry' then
    return focuselle_sync_private.valid_pastime(v->'item') and focuselle_sync_private.valid_instant(v->'start') and focuselle_sync_private.valid_instant(v->'end')
      and (v->>'end')::numeric-(v->>'start')::numeric between 0 and 604800
      and (not v?'goalID' or (focuselle_sync_private.valid_string(v->'goalID',36,36) and focuselle_sync_private.valid_uuid(v->>'goalID')))
      and (not v?'planID' or (focuselle_sync_private.valid_string(v->'planID',1,128) and focuselle_sync_private.valid_id(v->>'planID')))
      and (not v?'loggedMinutes' or focuselle_sync_private.valid_int(v->'loggedMinutes',0,10080));
  elsif k='focusLink' then
    return focuselle_sync_private.valid_pastime(v->'item') and focuselle_sync_private.valid_instant(v->'start') and jsonb_typeof(v->'finished')='boolean'
      and (not v?'planID' or (focuselle_sync_private.valid_string(v->'planID',1,128) and focuselle_sync_private.valid_id(v->>'planID')))
      and (not v?'groupID' or (focuselle_sync_private.valid_string(v->'groupID',1,128) and focuselle_sync_private.valid_id(v->>'groupID')));
  elsif k='habitCheck' then
    return focuselle_sync_private.valid_string(v->'itemID',1,128) and focuselle_sync_private.valid_id(v->>'itemID') and focuselle_sync_private.valid_string(v->'day',10,10)
      and focuselle_sync_private.valid_day(v->>'day') and (v->>'itemID')||'|'||(v->>'day')=ident;
  elsif k='assignment' then return focuselle_sync_private.valid_string(v->'goalID',36,36) and focuselle_sync_private.valid_uuid(v->>'goalID');
  elsif k='proGoalPreference' then return focuselle_sync_private.valid_int(v->'priority',1,3) and
      (not v?'deadlineDay' or (focuselle_sync_private.valid_string(v->'deadlineDay',10,10) and focuselle_sync_private.valid_day(v->>'deadlineDay')));
  elsif k='proTemplate' then
    if not focuselle_sync_private.valid_string(v->'name',1,120) or v->>'name' ~ '^[[:space:]]|[[:space:]]$' or jsonb_typeof(v->'items')<>'array' then return false; end if;
    if jsonb_array_length(v->'items') not between 1 and 100 then return false; end if;
    for x in select value from jsonb_array_elements(v->'items') loop
      if not focuselle_sync_private.shape(x,array['item'],array['item','startMinute','goalID']) or not focuselle_sync_private.valid_pastime(x->'item')
        or (x?'startMinute' and not focuselle_sync_private.valid_int(x->'startMinute',0,1439))
        or (x?'goalID' and (not focuselle_sync_private.valid_string(x->'goalID',1,128) or not focuselle_sync_private.valid_id(x->>'goalID'))) then return false; end if;
    end loop;
    return not exists(select 1 from jsonb_array_elements(v->'items') q where q?'goalID' group by q->'item'->>'id' having count(distinct q->>'goalID')>1);
  end if;
  return k in ('habit','hidden','favorite');
exception when data_exception then return false;
end $$;

-- Internal day-only exchange. Caller must hold the same account advisory lock
-- as the deployed focus RPC; no privileged function accepts a caller's UUID.
create function focuselle_sync_private.day_exchange(changes jsonb, allow_pro boolean) returns jsonb
language plpgsql set search_path=pg_catalog as $$
declare uid uuid:=auth.uid(); c jsonb; k text; ident text; p text; expected integer; old_row public.focuselle_day_sync_records%rowtype;
  conflicts jsonb:='[]'; result jsonb;
begin
  if uid is null then raise insufficient_privilege using message='Authentication required'; end if;
  if coalesce(jsonb_typeof(changes),'')<>'array' or jsonb_array_length(changes)>10000 or octet_length(changes::text)>8000000 then raise invalid_parameter_value using message='Invalid changes'; end if;
  if exists(select 1 from jsonb_array_elements(changes) x group by x->>'kind',x->>'id' having count(*)>1) then raise invalid_parameter_value using message='Duplicate changes'; end if;
  for c in select value from jsonb_array_elements(changes) loop
    if not focuselle_sync_private.shape(c,array['kind','id','revision'],array['kind','id','revision','payload'])
      or not focuselle_sync_private.valid_string(c->'kind',1,32) or not focuselle_sync_private.valid_string(c->'id',1,160)
      or not focuselle_sync_private.valid_int(c->'revision',0,1999999999) or coalesce(jsonb_typeof(c->'payload'),'null') not in ('string','null') then raise invalid_parameter_value using message='Invalid row'; end if;
    k:=c->>'kind'; ident:=c->>'id'; p:=c->>'payload'; expected:=(c->>'revision')::integer;
    if k not in ('activity','plan','entry','habit','habitCheck','assignment','favorite','hidden','focusLink','proGoalPreference','proTemplate')
      or (not allow_pro and k in ('proGoalPreference','proTemplate')) or coalesce(octet_length(p),0)>100000
      or focuselle_sync_private.valid_payload(k,ident,p::jsonb) is not true then raise invalid_parameter_value using message='Invalid day payload'; end if;
    select * into old_row from public.focuselle_day_sync_records where user_id=uid and kind=k and id=ident;
    -- Compare JSON semantics; key order/whitespace can differ across native encoders.
    if (not found and expected<>0) or (found and old_row.revision<>expected and old_row.payload::jsonb is distinct from p::jsonb) then
      conflicts:=conflicts||jsonb_build_array(jsonb_build_object('kind',k,'id',ident));
    end if;
  end loop;
  if jsonb_array_length(conflicts)=0 then
    for c in select value from jsonb_array_elements(changes) loop
      k:=c->>'kind'; ident:=c->>'id'; p:=c->>'payload';
      insert into public.focuselle_day_sync_records(user_id,kind,id,payload,revision) values(uid,k,ident,p,1)
      on conflict (user_id,kind,id) do update set payload=excluded.payload,revision=focuselle_day_sync_records.revision+1
      where focuselle_day_sync_records.payload::jsonb is distinct from excluded.payload::jsonb;
    end loop;
  end if;
  if (select count(*) from public.focuselle_day_sync_records where user_id=uid)>10000 then raise program_limit_exceeded using message='Account sync limit'; end if;
  select jsonb_build_object('records',coalesce(jsonb_agg(jsonb_build_object('kind',kind,'id',id,'payload',payload,'revision',revision) order by kind,id),'[]'::jsonb),'conflicts',conflicts)
    into result from public.focuselle_day_sync_records where user_id=uid and (allow_pro or kind not in ('proGoalPreference','proTemplate'));
  if octet_length(result::text)>7000000 then raise program_limit_exceeded using message='Account sync limit'; end if;
  return result;
end $$;

-- A reviewed calendar plan and its history row are one decision. Detect a
-- valid local edit that would become inconsistent when merged with another
-- device, before committing either partition. Return only sent conflict keys.
create function focuselle_sync_private.review_conflicts(changes jsonb, before_rows jsonb) returns jsonb
language sql stable set search_path=pg_catalog as $$
with live as (
  select kind,id,payload::jsonb p from public.focuselle_day_sync_records where user_id=auth.uid() and payload is not null
), bad as (
  select p.id from live p where p.kind='plan' and p.p?'review' and (
    exists(select 1 from live f where f.kind='focusLink' and f.p->>'planID'=p.id) or
    case when p.p->'review'->>'outcome'='skipped' then exists(select 1 from live e where e.kind='entry' and e.p->>'planID'=p.id)
    else (select count(*) from live e where e.kind='entry' and e.p->>'planID'=p.id)<>1 or not exists(
      select 1 from live e where e.kind='entry' and e.p->>'planID'=p.id and e.id=p.p->'review'->>'entryID'
        and e.p->'loggedMinutes'=p.p->'review'->'minutes' and e.p->'start'=e.p->'end') end
  )
), input as (
  select c->>'kind' kind,c->>'id' id,(c->>'payload')::jsonb p from jsonb_array_elements(changes) c
), previous as (
  select r->>'kind' kind,r->>'id' id,(r->>'payload')::jsonb p from jsonb_array_elements(before_rows) r
)
select coalesce(jsonb_agg(jsonb_build_object('kind',i.kind,'id',i.id)),'[]'::jsonb)
from input i left join previous o on o.kind=i.kind and o.id=i.id
where exists(select 1 from bad b where (i.kind='plan' and i.id=b.id) or
  (i.kind in ('entry','focusLink') and (i.p->>'planID'=b.id or o.p->>'planID'=b.id)))
$$;

-- Atomic focus+day transaction: preserve the old, deployed focus RPC exactly.
-- Roll both partitions back on a conflict in either one, then return the real
-- pre-write snapshots with conflict keys, not snapshots of rolled-back writes.
create function focuselle_sync_private.workspace_exchange(focus_changes jsonb, day_changes jsonb, allow_pro boolean) returns jsonb
language plpgsql set search_path=pg_catalog as $$
declare uid uuid:=auth.uid(); f jsonb; d jsonb; fc jsonb; dc jsonb; before_day jsonb; result jsonb;
begin
  if uid is null then raise insufficient_privilege using message='Authentication required'; end if;
  if coalesce(octet_length(focus_changes::text),0)+coalesce(octet_length(day_changes::text),0)>8000000 then raise invalid_parameter_value using message='Invalid changes'; end if;
  perform pg_advisory_xact_lock(hashtextextended(uid::text,4268));
  begin
    before_day:=focuselle_sync_private.day_exchange('[]'::jsonb,allow_pro)->'records';
    f:=public.focuselle_sync_exchange(focus_changes);
    d:=focuselle_sync_private.day_exchange(day_changes,allow_pro);
    fc:=f->'conflicts'; dc:=d->'conflicts';
    if jsonb_array_length(dc)=0 then dc:=focuselle_sync_private.review_conflicts(day_changes,before_day); end if;
    if jsonb_array_length(fc)>0 or jsonb_array_length(dc)>0 then raise exception using errcode='PZ001',message='Sync conflict'; end if;
  exception when sqlstate 'PZ001' then
    f:=jsonb_set(public.focuselle_sync_exchange('[]'::jsonb),'{conflicts}',fc);
    d:=jsonb_set(focuselle_sync_private.day_exchange('[]'::jsonb,allow_pro),'{conflicts}',dc);
  end;
  result:=jsonb_build_object('focus',f,'day',d);
  if octet_length(result::text)>14500000 then raise program_limit_exceeded using message='Account sync limit'; end if;
  return result;
end $$;

create function public.focuselle_workspace_exchange(focus_changes jsonb,day_changes jsonb) returns jsonb
language sql security definer set search_path=pg_catalog as $$ select focuselle_sync_private.workspace_exchange(focus_changes,day_changes,false) $$;
create function public.focuselle_workspace_exchange_v3(focus_changes jsonb,day_changes jsonb) returns jsonb
language sql security definer set search_path=pg_catalog as $$ select focuselle_sync_private.workspace_exchange(focus_changes,day_changes,true) $$;
revoke all on all functions in schema focuselle_sync_private from public, anon, authenticated, service_role;
revoke all on function public.focuselle_workspace_exchange(jsonb,jsonb), public.focuselle_workspace_exchange_v3(jsonb,jsonb) from public,anon,authenticated,service_role;
grant execute on function public.focuselle_workspace_exchange(jsonb,jsonb), public.focuselle_workspace_exchange_v3(jsonb,jsonb) to authenticated;
notify pgrst, 'reload schema';
commit;
