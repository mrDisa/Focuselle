-- Local review only. Never apply before live merchant & privacy/receipt review.
-- Account billing state, durable order uniqueness, atomic versioned entitlement projection.
begin;
create table public.focuselle_billing_accounts(
 account_id uuid references auth.users(id) on delete cascade,
 is_test boolean not null,
 revision bigint not null check(revision between 1 and 9007199254740991),
 state jsonb not null check(jsonb_typeof(state)='object' and octet_length(state::text)<=2000000),
 next_charge_at bigint,
 updated_at timestamptz not null default clock_timestamp(),
 primary key(account_id,is_test)
);
create table public.focuselle_billing_orders(
 is_test boolean not null,
 order_id uuid not null,
 account_id uuid not null,
 payment_id text check(payment_id ~ '^[A-Za-z0-9_-]{10,100}$'),
 primary key(is_test,order_id),
 unique(is_test,payment_id),
 foreign key(account_id,is_test) references public.focuselle_billing_accounts(account_id,is_test) on delete cascade
);
create index focuselle_billing_due on public.focuselle_billing_accounts(is_test,next_charge_at) where next_charge_at is not null;
alter table public.focuselle_billing_accounts enable row level security;
alter table public.focuselle_billing_orders enable row level security;
revoke all on public.focuselle_billing_accounts,public.focuselle_billing_orders from public,anon,authenticated,service_role;

create function public.focuselle_billing_read(p_account uuid,p_test boolean) returns jsonb
language plpgsql security definer set search_path=pg_catalog as $$
declare r public.focuselle_billing_accounts%rowtype;
begin
 if p_account is null or p_test is null then raise invalid_parameter_value; end if;
 select * into r from public.focuselle_billing_accounts where account_id=p_account and is_test=p_test;
 if not found then return jsonb_build_object('revision',0,'state',null);end if;
 return jsonb_build_object('revision',r.revision,'state',r.state);
end $$;
revoke all on function public.focuselle_billing_read(uuid,boolean) from public,anon,authenticated,service_role;
grant execute on function public.focuselle_billing_read(uuid,boolean) to service_role;

-- Trusted caller only, after validating API response. Never accept p_state from
-- an authenticated user. CAS rejects a second worker acting on the same state.
-- New state, global order/payment ownership, and entitlement change commit together.
create function public.focuselle_billing_commit(p_account uuid,p_test boolean,p_expected bigint,p_state jsonb) returns jsonb
language plpgsql security definer set search_path=pg_catalog as $$
declare
 currentrow public.focuselle_billing_accounts%rowtype;
 currentent public.focuselle_pro_entitlements%rowtype;
 owned public.focuselle_billing_orders%rowtype;
 o jsonb; old jsonb; best jsonb;
 orderuuid uuid; pay text; v_rev bigint;
 startsms bigint; expiresms bigint; active_old bigint; active_new bigint;
 eventhash text; eventrev bigint; eventaction text; startssec bigint; expiressec bigint;
 due bigint; latestprovider text;
begin
 if p_account is null or p_test is null or p_expected is null or p_expected<0
  or jsonb_typeof(p_state) is distinct from 'object' or octet_length(p_state::text)>2000000
  or p_state->>'account' is distinct from p_account::text
  or jsonb_typeof(p_state->'orders') is distinct from 'array'
  or jsonb_typeof(p_state->'renew') is distinct from 'boolean'
  or jsonb_array_length(p_state->'orders')>2000 then raise invalid_parameter_value using message='Invalid billing state'; end if;
 -- Same per-account lock as entitlement RPC; tests and live are still separate.
 perform pg_advisory_xact_lock(hashtextextended(p_account::text,61923410));
 select * into currentrow from public.focuselle_billing_accounts where account_id=p_account and is_test=p_test;
 if coalesce(currentrow.revision,0)<>p_expected then
  return jsonb_build_object('result','conflict','revision',coalesce(currentrow.revision,0));
 end if;
 if exists(select 1 from jsonb_array_elements(p_state->'orders') as j group by j->>'order' having count(*)>1)
 or (select count(*) from jsonb_array_elements(p_state->'orders') j where j->>'status' in ('queued','submitted','pending'))>1
 then raise invalid_parameter_value using message='Duplicate or concurrent order'; end if;
 -- No historical order may disappear or change identity. Refunds only increase.
 for old in select * from jsonb_array_elements(coalesce(currentrow.state->'orders','[]'::jsonb)) loop
  select j into o from jsonb_array_elements(p_state->'orders') j where j->>'order'=old->>'order';
  if not found or o->>'kind' is distinct from old->>'kind' or o->>'createdAt' is distinct from old->>'createdAt'
    or (old->>'payment' is not null and o->>'payment' is distinct from old->>'payment')
    or (old->>'periodStart' is not null and o->>'periodStart' is distinct from old->>'periodStart')
    or (old->>'periodEnd' is not null and o->>'periodEnd' is distinct from old->>'periodEnd')
    or (old->>'status'='canceled' and o->>'status'<>'canceled')
    or (old->>'status'='refunded' and o->>'status'<>'refunded')
    or coalesce((o->>'refund')::numeric,-1)<coalesce((old->>'refund')::numeric,0)
    then raise invalid_parameter_value using message='Immutable order history'; end if;
 end loop;
 for o in select * from jsonb_array_elements(p_state->'orders') loop
  if coalesce(o->>'order','') !~ '^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$'
   or coalesce(o->>'status','') not in ('queued','submitted','pending','succeeded','canceled','refunded','review')
   or coalesce(o->>'kind','') not in ('first','renewal')
   or coalesce(o->>'refund','') !~ '^[0-9]+\.[0-9]{2}$'
   or (o->>'refund')::numeric>249
   or (o->>'payment' is not null and o->>'payment' !~ '^[A-Za-z0-9_-]{10,100}$')
   then raise invalid_parameter_value using message='Invalid billing order'; end if;
  if o->>'status' in ('succeeded','refunded','review') then
   if coalesce(o->>'periodStart','') !~ '^[0-9]{12,13}$' or coalesce(o->>'periodEnd','') !~ '^[0-9]{12,13}$'
    or o->>'payment' is null then raise invalid_parameter_value using message='Missing verified paid period'; end if;
   startsms=(o->>'periodStart')::bigint;expiresms=(o->>'periodEnd')::bigint;
   if startsms<1577836800000 or expiresms>7258118400000 or expiresms<=startsms or expiresms-startsms>32*86400000::bigint
    or (o->>'status'='succeeded' and o->>'refund'<>'0.00')
    or (o->>'status'='refunded' and o->>'refund'<>'249.00')
    then raise invalid_parameter_value using message='Invalid verified period'; end if;
  end if;
 end loop;
 -- Derive access only from paid non-refunded periods. Never trust a client flag.
 select j into best from jsonb_array_elements(p_state->'orders') j
   where j->>'status'='succeeded' order by (j->>'periodEnd')::bigint desc limit 1;
 active_new=(best->>'periodEnd')::bigint;
 active_old=(currentrow.state->>'activeUntil')::bigint;
 if (p_state->>'activeUntil')::bigint is distinct from active_new then raise invalid_parameter_value using message='Invalid access projection'; end if;
 if (p_state->>'renew')::boolean then
  if coalesce(p_state->>'method','') !~ '^[A-Za-z0-9_-]{10,100}$' or p_state->'consent'->>'terms' is distinct from 'focuselle_pro_monthly_v2'
   or p_state->'consent'->>'accepted' is distinct from 'true' or active_new is null
   then raise invalid_parameter_value using message='Explicit consent and paid access required'; end if;
  due=active_new;
 else due=null;end if;
 v_rev=p_expected+1;
 insert into public.focuselle_billing_accounts(account_id,is_test,revision,state,next_charge_at)
 values(p_account,p_test,v_rev,p_state,due)
 on conflict(account_id,is_test) do update set revision=excluded.revision,state=excluded.state,next_charge_at=excluded.next_charge_at,updated_at=clock_timestamp();
 for o in select * from jsonb_array_elements(p_state->'orders') loop
  orderuuid=(o->>'order')::uuid;pay=o->>'payment';
  insert into public.focuselle_billing_orders(is_test,order_id,account_id,payment_id) values(p_test,orderuuid,p_account,pay)
   on conflict(is_test,order_id) do update set payment_id=excluded.payment_id
   where public.focuselle_billing_orders.account_id=p_account
   and (public.focuselle_billing_orders.payment_id is null or public.focuselle_billing_orders.payment_id is not distinct from excluded.payment_id);
  if not found then raise invalid_parameter_value using message='Order belongs to another account';end if;
 end loop;
 -- Sandbox records can never affect real accounts' Pro entitlement.
 if not p_test and active_old is distinct from active_new then
  select * into currentent from public.focuselle_pro_entitlements where account_id=p_account;
  select provider into latestprovider from public.focuselle_pro_events where account_id=p_account and revision=currentent.revision;
  -- Avoid disturbing a longer non-billing entitlement (e.g. beta grants).
  if active_new is not null and (currentent.account_id is null or latestprovider='yookassa_pro' or currentent.action='revoke' or currentent.expires_at<active_new/1000) then
   eventaction='grant';startssec=(best->>'periodStart')::bigint/1000;expiressec=active_new/1000;
  elsif active_new is null and latestprovider='yookassa_pro' then
   eventaction='revoke';startssec=null;expiressec=null;
  end if;
  if eventaction is not null then
   eventrev=coalesce(currentent.revision,0)+1;
   eventhash=encode(sha256(convert_to(p_account::text||':'||v_rev::text||':'||eventaction,'UTF8')),'hex');
   perform public.focuselle_pro_apply_event(p_account,'yookassa_pro',eventhash,eventrev,eventaction,startssec,expiressec);
  end if;
 end if;
 return jsonb_build_object('result','applied','revision',v_rev);
end $$;
revoke all on function public.focuselle_billing_commit(uuid,boolean,bigint,jsonb) from public,anon,authenticated,service_role;
grant execute on function public.focuselle_billing_commit(uuid,boolean,bigint,jsonb) to service_role;

create function public.focuselle_billing_due(p_test boolean,p_limit integer default 50) returns setof uuid
language sql security definer set search_path=pg_catalog as $$
 select account_id from public.focuselle_billing_accounts
 where is_test=p_test and next_charge_at<=floor(extract(epoch from clock_timestamp())*1000)::bigint
 and not exists(select 1 from jsonb_array_elements(state->'orders') j where j->>'status' in ('queued','submitted','pending'))
 order by next_charge_at,account_id limit least(greatest(p_limit,1),100)
$$;
revoke all on function public.focuselle_billing_due(boolean,integer) from public,anon,authenticated,service_role;
grant execute on function public.focuselle_billing_due(boolean,integer) to service_role;

create function public.focuselle_billing_lookup(p_test boolean,p_order uuid) returns uuid
language sql stable security definer set search_path=pg_catalog as $$
 select account_id from public.focuselle_billing_orders where is_test=p_test and order_id=p_order
$$;
revoke all on function public.focuselle_billing_lookup(boolean,uuid) from public,anon,authenticated,service_role;
grant execute on function public.focuselle_billing_lookup(boolean,uuid) to service_role;

create function public.focuselle_billing_pending(p_test boolean,p_limit integer default 50) returns setof uuid
language sql security definer set search_path=pg_catalog as $$
 select account_id from public.focuselle_billing_accounts where is_test=p_test
 and exists(select 1 from jsonb_array_elements(state->'orders') j where j->>'status' in ('queued','submitted','pending'))
 order by updated_at,account_id limit least(greatest(p_limit,1),100)
$$;
revoke all on function public.focuselle_billing_pending(boolean,integer) from public,anon,authenticated,service_role;
grant execute on function public.focuselle_billing_pending(boolean,integer) to service_role;
commit;
