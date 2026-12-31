-- Run ONLY against a disposable PostgreSQL database with mock Supabase auth.uid().
-- Assumes old focus sync and new workspace migrations were applied on this DB.
\set ON_ERROR_STOP on
begin;
insert into auth.users(id) values ('11111111-1111-4111-8111-111111111111'),('22222222-2222-4222-8222-222222222222');
DO $$begin
  if has_table_privilege('authenticated','public.focuselle_day_sync_records','select') or has_table_privilege('authenticated','public.focuselle_day_sync_records','insert') or has_function_privilege('anon','public.focuselle_workspace_exchange_v3(jsonb,jsonb)','execute') or has_function_privilege('service_role','public.focuselle_workspace_exchange_v3(jsonb,jsonb)','execute') or has_schema_privilege('authenticated','focuselle_sync_private','usage') or has_function_privilege('authenticated','focuselle_sync_private.day_exchange(jsonb,boolean)','execute') or not has_function_privilege('authenticated','public.focuselle_workspace_exchange_v3(jsonb,jsonb)','execute') then raise exception 'Unexpected grants'; end if;
end$$;
set local role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',true);
DO $$
declare
  item jsonb:='{"id":"icsitem-abc","category":"work","minutes":30,"energy":1,"resource":"none","name":"Занятие 🎧"}';
  p jsonb; moved jsonb; change jsonb; task jsonb; f jsonb; res jsonb; prior jsonb; row jsonb; bad jsonb;
begin
  p:=jsonb_build_object('id','ics-abc-20261231','item',item,'day','2026-12-31','startMinute',600);
  moved:=jsonb_set(p,'{startMinute}','720');
  change:=jsonb_build_array(jsonb_build_object('kind','plan','id',p->>'id','revision',0,'payload',p::text));
  task:='{"id":"33333333-3333-4333-8333-333333333333","title":"Fixture task","plannedDay":"2026-12-31","estimate":1,"isCompleted":false,"sortOrder":0,"details":""}';
  f:=jsonb_build_array(jsonb_build_object('kind','task','id',task->>'id','revision',0,'payload',task::text));
  res:=public.focuselle_workspace_exchange_v3(f,change);
  if res#>>'{focus,records,0,revision}'<>'1' or res#>>'{day,records,0,revision}'<>'1' then raise exception 'Initial exchange %',res; end if;
  -- Same lost-response write or duplicate deterministic import is idempotent.
  res:=public.focuselle_workspace_exchange_v3(f,change);
  if res#>>'{day,records,0,revision}'<>'1' or jsonb_array_length(res#>'{day,conflicts}')<>0 then raise exception 'Idempotence'; end if;
  res:=public.focuselle_workspace_exchange_v3('[]',jsonb_build_array(jsonb_build_object('kind','plan','id',p->>'id','revision',1,'payload',moved::text)));
  if res#>>'{day,records,0,revision}'<>'2' then raise exception 'Move'; end if;
  -- A second device sends stale plan plus a new valid focus row: all writes roll back.
  f:=jsonb_build_array(jsonb_build_object('kind','visit','id','2026-12-31','revision',0,'payload',to_jsonb('2026-12-31'::text)::text));
  res:=public.focuselle_workspace_exchange_v3(f,change);
  if jsonb_array_length(res#>'{day,conflicts}')<>1 or jsonb_array_length(res#>'{focus,records}')<>1 or res#>>'{day,records,0,revision}'<>'2' then raise exception 'Atomic day conflict rollback %',res; end if;
  -- A focus conflict also rolls back a successful independent day insertion.
  task:=jsonb_set(task,'{title}','"Edited"');
  f:=jsonb_build_array(jsonb_build_object('kind','task','id',task->>'id','revision',0,'payload',task::text));
  bad:=jsonb_set(p,'{id}','"ics-abc-other"');
  res:=public.focuselle_workspace_exchange_v3(f,jsonb_build_array(jsonb_build_object('kind','plan','id',bad->>'id','revision',0,'payload',bad::text)));
  if jsonb_array_length(res#>'{focus,conflicts}')<>1 or jsonb_array_length(res#>'{day,records}')<>1 then raise exception 'Atomic focus conflict rollback %',res; end if;
  -- Review with no matching history must not commit; paired review+entry succeeds.
  prior:=jsonb_set(moved,'{review}','{"outcome":"partial","entryID":"entry-abc","minutes":10}');
  change:=jsonb_build_array(jsonb_build_object('kind','plan','id',p->>'id','revision',2,'payload',prior::text));
  res:=public.focuselle_workspace_exchange_v3('[]',change);
  if jsonb_array_length(res#>'{day,conflicts}')<>1 or res#>>'{day,records,0,revision}'<>'2' then raise exception 'Review rollback %',res; end if;
  row:=jsonb_build_object('id','entry-abc','item',item,'start',1798675200,'end',1798675200,'planID',p->>'id','loggedMinutes',10);
  res:=public.focuselle_workspace_exchange_v3('[]',change||jsonb_build_array(jsonb_build_object('kind','entry','id','entry-abc','revision',0,'payload',row::text)));
  if jsonb_array_length(res#>'{day,conflicts}')<>0 or jsonb_array_length(res#>'{day,records}')<>2 then raise exception 'Review entry pair %',res; end if;
  -- A competing history deletion cannot silently break an existing review.
  res:=public.focuselle_workspace_exchange_v3('[]','[{"kind":"entry","id":"entry-abc","revision":1}]');
  if jsonb_array_length(res#>'{day,conflicts}')<>1 then raise exception 'Dependent entry deletion %',res; end if;
  res:=public.focuselle_workspace_exchange_v3('[]',jsonb_build_array(jsonb_build_object('kind','plan','id',p->>'id','revision',3),jsonb_build_object('kind','entry','id','entry-abc','revision',1)));
  if not exists (select 1 from jsonb_array_elements(res#>'{day,records}') x where x->>'kind'='plan' and x->>'payload' is null and x->>'revision'='4') then raise exception 'Tombstone %',res; end if;
  res:=public.focuselle_workspace_exchange_v3('[]',jsonb_build_array(jsonb_build_object('kind','plan','id',p->>'id','revision',1,'payload',p::text)));
  if jsonb_array_length(res#>'{day,conflicts}')<>1 then raise exception 'Stale resurrection'; end if;
  -- Future/legacy kind partition: v3 persists Pro, v2 cannot read/write it.
  row:=jsonb_build_object('id','template-abc','name','Мой день 🎬','items',jsonb_build_array(jsonb_build_object('item',item,'startMinute',600)));
  res:=public.focuselle_workspace_exchange_v3('[]',jsonb_build_array(jsonb_build_object('kind','proTemplate','id','template-abc','revision',0,'payload',row::text)));
  if jsonb_array_length(res#>'{day,records}')<>3 then raise exception 'Pro record %',res; end if;
  res:=public.focuselle_workspace_exchange('[]','[]');
  if jsonb_array_length(res#>'{day,records}')<>2 then raise exception 'Legacy filter'; end if;
  begin
    perform public.focuselle_workspace_exchange('[]',jsonb_build_array(jsonb_build_object('kind','proTemplate','id','template-abc','revision',1)));
    raise exception 'Legacy accepted Pro'; exception when invalid_parameter_value then null; end;
  -- Remaining native v3 kinds and nested Unicode payloads, with actual
  -- seconds-since-1970 date values used by SyncCodec.
  res:=public.focuselle_workspace_exchange_v3('[]',jsonb_build_array(
    jsonb_build_object('kind','activity','id',item->>'id','revision',0,'payload',item::text),
    jsonb_build_object('kind','habit','id',item->>'id','revision',0,'payload',jsonb_build_object('id',item->>'id')::text),
    jsonb_build_object('kind','hidden','id',item->>'id','revision',0,'payload',jsonb_build_object('id',item->>'id')::text),
    jsonb_build_object('kind','favorite','id',item->>'id','revision',0,'payload',jsonb_build_object('id',item->>'id')::text),
    jsonb_build_object('kind','habitCheck','id',(item->>'id')||'|2026-12-31','revision',0,'payload',jsonb_build_object('id',(item->>'id')||'|2026-12-31','itemID',item->>'id','day','2026-12-31')::text),
    jsonb_build_object('kind','assignment','id',item->>'id','revision',0,'payload',jsonb_build_object('id',item->>'id','goalID','33333333-3333-4333-8333-333333333333')::text),
    jsonb_build_object('kind','focusLink','id','link-abc','revision',0,'payload',jsonb_build_object('id','link-abc','item',item,'start',1798675200,'finished',true)::text),
    jsonb_build_object('kind','proGoalPreference','id','33333333-3333-4333-8333-333333333333','revision',0,'payload','{"id":"33333333-3333-4333-8333-333333333333","priority":2,"deadlineDay":"2027-01-01"}')));
  if jsonb_array_length(res#>'{day,records}')<>11 or jsonb_array_length(res#>'{day,conflicts}')<>0 then raise exception 'Missing v3 record types %',res; end if;
  -- Bad IDs, wrong dates, oversized/foreign fields, nested malformed review.
  foreach bad in array array[jsonb_set(p,'{day}','"2026-99-99"'),jsonb_set(p,'{startMinute}','1439'),p||'{"user_id":"other"}',jsonb_set(p,'{item,minutes}','0'),jsonb_set(p,'{item,detail}','{}'),p||'{"review":{"outcome":"done","entryID":"x","minutes":20}}'] loop
    begin
      perform public.focuselle_workspace_exchange_v3('[]',jsonb_build_array(jsonb_build_object('kind','plan','id',p->>'id','revision',4,'payload',bad::text)));
      raise exception 'Invalid nested payload accepted %',bad; exception when invalid_parameter_value then null; end;
  end loop;
end $$;
-- Same logical IDs on another account cannot read prior account records.
select set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',true);
DO $$begin
 if jsonb_array_length(public.focuselle_workspace_exchange_v3('[]','[]')#>'{day,records}')<>0 or jsonb_array_length(public.focuselle_workspace_exchange_v3('[]','[]')#>'{focus,records}')<>0 then raise exception 'Cross-account read'; end if;
end$$;
select set_config('request.jwt.claim.sub','',true);
DO $$begin
 begin perform public.focuselle_workspace_exchange_v3('[]','[]'); raise exception 'Unauthenticated accepted'; exception when insufficient_privilege then null; end;
end$$;
rollback;
