-- Account-scoped DayBook records. The v1 RPC remains unchanged, so the
-- currently released Mac client will never receive an unknown record kind.
begin;
create table public.focuselle_day_sync_records(
 user_id uuid not null references auth.users(id) on delete cascade,
 kind text not null check(kind in ('activity','plan','entry','habit','habitCheck','assignment','favorite','hidden','focusLink','proGoalPreference','proTemplate')),
 id text not null check(length(id) between 1 and 160),
 payload text check(payload is null or octet_length(payload)<=100000),
 revision integer not null check(revision between 1 and 2000000000),
 primary key(user_id,kind,id)
);
alter table public.focuselle_day_sync_records enable row level security;
revoke all on public.focuselle_day_sync_records from public,anon,authenticated;
create policy focuselle_day_owner on public.focuselle_day_sync_records for select to authenticated using(auth.uid()=user_id);

create function public.focuselle_day_valid_date(v text) returns boolean
language sql immutable strict set search_path=pg_catalog as $$
 select v ~ '^\d{4}-\d{2}-\d{2}$' and to_char(v::date,'YYYY-MM-DD')=v
$$;
create function public.focuselle_day_valid_id(v text) returns boolean
language sql immutable strict set search_path=pg_catalog as $$
 select v ~ '^[A-Za-z0-9_-]{1,128}$'
$$;
create function public.focuselle_day_valid_item(v jsonb) returns boolean
language plpgsql immutable set search_path=pg_catalog as $$
begin
 if jsonb_typeof(v) is distinct from 'object' or not(v ?& array['id','category','minutes','energy','resource']) or exists(select 1 from jsonb_object_keys(v) x where x not in ('id','category','minutes','energy','resource','name','detail')) then return false; end if;
 return coalesce(jsonb_typeof(v->'id')='string' and public.focuselle_day_valid_id(v->>'id')
 and jsonb_typeof(v->'category')='string' and length(v->>'category') between 1 and 50
 and jsonb_typeof(v->'resource')='string' and length(v->>'resource') between 1 and 50
 and jsonb_typeof(v->'minutes')='number' and (v->>'minutes') ~ '^[0-9]+$' and (v->>'minutes')::numeric between 1 and 1440
 and jsonb_typeof(v->'energy')='number' and (v->>'energy') ~ '^[0-9]+$' and (v->>'energy')::numeric between 0 and 2
 and (not(v?'name') or (jsonb_typeof(v->'name')='string' and octet_length(v->>'name')<=10000))
 and (not(v?'detail') or (jsonb_typeof(v->'detail')='string' and octet_length(v->>'detail')<=80000)),false);
end $$;
create function public.focuselle_day_valid_payload(k text, ident text, obj jsonb) returns boolean
language plpgsql immutable set search_path=pg_catalog as $$
declare allowed text[]; required text[];
begin
 if jsonb_typeof(obj) is distinct from 'object' or jsonb_typeof(obj->'id') is distinct from 'string' or obj->>'id' is distinct from ident then return false; end if;
 if k='activity' then return public.focuselle_day_valid_item(obj); end if;
 allowed:=case k when 'plan' then array['id','item','day','startMinute','completedAt']
 when 'entry' then array['id','item','start','end','goalID','planID','loggedMinutes']
 when 'proGoalPreference' then array['id','priority','deadlineDay'] when 'proTemplate' then array['id','name','items'] when 'focusLink' then array['id','item','start','planID','groupID','finished'] when 'habitCheck' then array['id','itemID','day'] when 'assignment' then array['id','goalID'] else array['id'] end;
 required:=case k when 'plan' then array['id','item','day'] when 'entry' then array['id','item','start','end'] when 'focusLink' then array['id','item','start','finished'] when 'proGoalPreference' then array['id','priority'] else allowed end;
 if not(obj ?& required) or exists(select 1 from jsonb_object_keys(obj) x where x<>all(allowed)) then return false; end if;
 if k in ('plan','entry','focusLink') and not public.focuselle_day_valid_item(obj->'item') then return false; end if;
 if k='plan' then
   return coalesce(jsonb_typeof(obj->'day')='string' and public.focuselle_day_valid_date(obj->>'day')
    and (not(obj?'startMinute') or (jsonb_typeof(obj->'startMinute')='number' and (obj->>'startMinute') ~ '^[0-9]+$' and (obj->>'startMinute')::numeric between 0 and 1439))
    and (not(obj?'completedAt') or (jsonb_typeof(obj->'completedAt')='number' and (obj->>'completedAt')::numeric between -2208988800 and 7258118400)),false);
 elsif k='entry' then
   return coalesce(jsonb_typeof(obj->'start')='number' and jsonb_typeof(obj->'end')='number'
    and (obj->>'start')::numeric between -2208988800 and 7258118400 and (obj->>'end')::numeric between -2208988800 and 7258118400
    and (obj->>'end')::numeric >= (obj->>'start')::numeric and (obj->>'end')::numeric-(obj->>'start')::numeric<=604800
    and (not(obj?'goalID') or (jsonb_typeof(obj->'goalID')='string' and (obj->>'goalID') ~* '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'))
    and (not(obj?'planID') or (jsonb_typeof(obj->'planID')='string' and public.focuselle_day_valid_id(obj->>'planID')))
    and (not(obj?'loggedMinutes') or (jsonb_typeof(obj->'loggedMinutes')='number' and (obj->>'loggedMinutes') ~ '^[0-9]+$' and (obj->>'loggedMinutes')::numeric between 0 and 10080)),false);
 elsif k='proGoalPreference' then
   return coalesce(ident ~* '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
      and jsonb_typeof(obj->'priority')='number' and (obj->>'priority') ~ '^[1-3]$'
      and (not(obj?'deadlineDay') or (jsonb_typeof(obj->'deadlineDay')='string' and public.focuselle_day_valid_date(obj->>'deadlineDay'))),false);
 elsif k='proTemplate' then
   if jsonb_typeof(obj->'name')<>'string' or length(trim(obj->>'name')) not between 1 and 120
     or jsonb_typeof(obj->'items')<>'array' or jsonb_array_length(obj->'items') not between 1 and 100 then return false; end if;
   return not exists(select 1 from jsonb_array_elements(obj->'items') v where jsonb_typeof(v) is distinct from 'object'
     or not(v?'item') or not public.focuselle_day_valid_item(v->'item')
     or exists(select 1 from jsonb_object_keys(v) k2 where k2 not in ('item','startMinute','goalID'))
     or (v?'startMinute' and (jsonb_typeof(v->'startMinute')<>'number' or (v->>'startMinute') !~ '^[0-9]+$' or (v->>'startMinute')::numeric not between 0 and 1439))
     or (v?'goalID' and (jsonb_typeof(v->'goalID')<>'string' or (v->>'goalID') !~* '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$')));
 elsif k='focusLink' then
   return coalesce(jsonb_typeof(obj->'start')='number' and (obj->>'start')::numeric between -2208988800 and 7258118400
    and jsonb_typeof(obj->'finished')='boolean'
    and (not(obj?'planID') or (jsonb_typeof(obj->'planID')='string' and public.focuselle_day_valid_id(obj->>'planID')))
    and (not(obj?'groupID') or (jsonb_typeof(obj->'groupID')='string' and public.focuselle_day_valid_id(obj->>'groupID'))),false);
 elsif k='habitCheck' then
   return coalesce(jsonb_typeof(obj->'itemID')='string' and public.focuselle_day_valid_id(obj->>'itemID') and jsonb_typeof(obj->'day')='string' and public.focuselle_day_valid_date(obj->>'day') and ident=(obj->>'itemID')||'|'||(obj->>'day'),false);
 elsif k='assignment' then
   return coalesce(jsonb_typeof(obj->'goalID')='string' and (obj->>'goalID') ~* '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$',false);
 end if;
 return true;
end $$;

create function public.focuselle_day_sync_exchange(changes jsonb) returns jsonb
language plpgsql security definer set search_path=pg_catalog as $$
declare uid uuid:=auth.uid(); c jsonb; k text; ident text; p text; expected integer;
 prior public.focuselle_day_sync_records%rowtype; conflicts jsonb:='[]'; result jsonb;
begin
 if uid is null then raise insufficient_privilege using message='Authentication required'; end if;
 if changes is null or jsonb_typeof(changes)<>'array' or jsonb_array_length(changes)>10000 or octet_length(changes::text)>8000000 then raise invalid_parameter_value using message='Invalid changes';end if;
 -- Same advisory lock as the installed v1 endpoint.
 perform pg_advisory_xact_lock(hashtextextended(uid::text,4268));
 if exists(select 1 from jsonb_array_elements(changes) x group by x->>'kind',x->>'id' having count(*)>1) then raise invalid_parameter_value using message='Duplicate changes';end if;
 for c in select value from jsonb_array_elements(changes) loop
  if jsonb_typeof(c)<>'object' or not(c?&array['kind','id','revision']) or exists(select 1 from jsonb_object_keys(c) x where x not in ('kind','id','payload','revision'))
   or jsonb_typeof(c->'kind')<>'string' or jsonb_typeof(c->'id')<>'string' or jsonb_typeof(c->'revision')<>'number'
   or (c->>'revision') !~ '^[0-9]{1,10}$' or coalesce(jsonb_typeof(c->'payload'),'null') not in ('string','null') then raise invalid_parameter_value using message='Invalid row'; end if;
  k:=c->>'kind'; ident:=c->>'id'; p:=c->>'payload'; expected:=(c->>'revision')::integer;
  if k not in ('activity','plan','entry','habit','habitCheck','assignment','favorite','hidden','focusLink','proGoalPreference','proTemplate')
   or expected not between 0 and 1999999999 or coalesce(octet_length(p),0)>100000
   or (k<>'habitCheck' and not coalesce(public.focuselle_day_valid_id(ident),false))
   or (k='habitCheck' and (ident !~ '^[A-Za-z0-9_-]{1,128}\|\d{4}-\d{2}-\d{2}$' or not public.focuselle_day_valid_date(split_part(ident,'|',2)))) then raise invalid_parameter_value using message='Invalid row'; end if;
  if p is not null and not public.focuselle_day_valid_payload(k,ident,p::jsonb) then raise invalid_parameter_value using message='Invalid payload';end if;
  select * into prior from public.focuselle_day_sync_records where user_id=uid and kind=k and id=ident;
  if (not found and expected<>0) or (found and prior.revision<>expected and prior.payload is distinct from p) then conflicts:=conflicts||jsonb_build_array(jsonb_build_object('kind',k,'id',ident));end if;
 end loop;
 if jsonb_array_length(conflicts)=0 then
  for c in select value from jsonb_array_elements(changes) loop
   insert into public.focuselle_day_sync_records(user_id,kind,id,payload,revision) values(uid,c->>'kind',c->>'id',c->>'payload',1)
    on conflict(user_id,kind,id) do update set payload=excluded.payload,revision=focuselle_day_sync_records.revision+1
     where focuselle_day_sync_records.payload is distinct from excluded.payload;
  end loop;
 end if;
 if (select count(*) from public.focuselle_day_sync_records where user_id=uid)>10000 then raise program_limit_exceeded using message='Account sync limit';end if;
 select jsonb_build_object('records',coalesce(jsonb_agg(jsonb_build_object('kind',kind,'id',id,'payload',payload,'revision',revision) order by kind,id),'[]'::jsonb),'conflicts',conflicts)
 into result from public.focuselle_day_sync_records where user_id=uid;
 if octet_length(result::text)>7500000 then raise program_limit_exceeded using message='Account sync limit';end if;
 return result;
end $$;
revoke all on function public.focuselle_day_sync_exchange(jsonb) from public,anon,authenticated;
revoke all on function public.focuselle_day_valid_date(text),public.focuselle_day_valid_id(text),public.focuselle_day_valid_item(jsonb),public.focuselle_day_valid_payload(text,text,jsonb) from public,anon,authenticated;

-- Atomic exchange spanning the old task/goal/session protocol and the new
-- DayBook protocol. Both are rolled back if either has a CAS conflict.
create function public.focuselle_workspace_exchange_v3(focus_changes jsonb,day_changes jsonb) returns jsonb
language plpgsql security definer set search_path=pg_catalog as $$
declare uid uuid:=auth.uid(); f jsonb; d jsonb; fc jsonb; dc jsonb; result jsonb;
begin
 if uid is null then raise insufficient_privilege using message='Authentication required';end if;
 if coalesce(octet_length(focus_changes::text),0)+coalesce(octet_length(day_changes::text),0)>8000000 then raise program_limit_exceeded using message='Account sync limit';end if;
 perform pg_advisory_xact_lock(hashtextextended(uid::text,4268));
 begin
  f:=public.focuselle_sync_exchange(focus_changes);
  d:=public.focuselle_day_sync_exchange(day_changes);
  fc:=f->'conflicts'; dc:=d->'conflicts';
  if jsonb_array_length(fc)>0 or jsonb_array_length(dc)>0 then raise exception using errcode='PZ001',message='CAS conflict';end if;
 exception when sqlstate 'PZ001' then
  f:=jsonb_set(public.focuselle_sync_exchange('[]'::jsonb),'{conflicts}',fc);
  d:=jsonb_set(public.focuselle_day_sync_exchange('[]'::jsonb),'{conflicts}',dc);
 end;
 result:=jsonb_build_object('focus',f,'day',d);
 if octet_length(result::text)>15000000 then raise program_limit_exceeded using message='Account sync limit';end if;
 return result;
end $$;
revoke all on function public.focuselle_workspace_exchange_v3(jsonb,jsonb) from public,anon;
grant execute on function public.focuselle_workspace_exchange_v3(jsonb,jsonb) to authenticated;

-- Compatibility boundary: the already staged non-Pro Mac/PWA v2 client
-- continues syncing its existing records and never sees a Pro-only kind.
-- It cannot submit a Pro configuration mutation through this older RPC.
create function public.focuselle_workspace_exchange(focus_changes jsonb,day_changes jsonb) returns jsonb
language plpgsql security definer set search_path=pg_catalog as $$
declare result jsonb; filtered jsonb;
begin
 if auth.uid() is null then raise insufficient_privilege using message='Authentication required'; end if;
 if day_changes is null or jsonb_typeof(day_changes)<>'array' then raise invalid_parameter_value using message='Invalid changes';end if;
 if exists(select 1 from jsonb_array_elements(day_changes) x where x->>'kind' in ('proGoalPreference','proTemplate')) then
   raise invalid_parameter_value using message='Unsupported v2 record kind';
 end if;
 result:=public.focuselle_workspace_exchange_v3(focus_changes,day_changes);
 select coalesce(jsonb_agg(x order by x->>'kind',x->>'id'),'[]'::jsonb) into filtered
 from jsonb_array_elements(result#>'{day,records}') x where x->>'kind' not in ('proGoalPreference','proTemplate');
 return jsonb_set(result,'{day,records}',filtered);
end $$;
revoke all on function public.focuselle_workspace_exchange(jsonb,jsonb) from public,anon;
grant execute on function public.focuselle_workspace_exchange(jsonb,jsonb) to authenticated;
commit;
