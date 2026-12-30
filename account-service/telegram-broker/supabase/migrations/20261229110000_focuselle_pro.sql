-- Provider-neutral account entitlement. This migration creates NO grants.
-- No browser, Mac or authenticated user can write subscription rows. A future
-- server integration must verify payment/ownership before using the service RPC.
begin;

create table public.focuselle_pro_entitlements (
    account_id uuid primary key references auth.users(id) on delete cascade,
    revision bigint not null check (revision between 1 and 9007199254740991),
    action text not null check (action in ('grant', 'revoke')),
    starts_at bigint,
    expires_at bigint,
    check (
        (action = 'grant' and starts_at is not null and expires_at is not null
          and starts_at between 1 and 7258118400
          and expires_at between 1 and 7258118400 and starts_at < expires_at)
        or (action = 'revoke' and starts_at is null and expires_at is null)
    )
);

-- A minimal receipt log holds provider-scoped opaque event IDs only. The
-- stable account revision must come from verified authoritative state, not
-- webhook arrival order; older deliveries cannot resurrect revoked access.
create table public.focuselle_pro_events (
    provider text not null check (provider ~ '^[a-z0-9][a-z0-9_-]{0,62}$'),
    event_id text not null check (event_id ~ '^[a-f0-9]{64}$'),
    account_id uuid not null references auth.users(id) on delete cascade,
    revision bigint not null check (revision between 1 and 9007199254740991),
    action text not null check (action in ('grant','revoke')),
    starts_at bigint,
    expires_at bigint,
    primary key (provider, event_id),
    unique (account_id, revision),
    check (
        (action = 'grant' and starts_at is not null and expires_at is not null
          and starts_at between 1 and 7258118400
          and expires_at between 1 and 7258118400 and starts_at < expires_at)
        or (action = 'revoke' and starts_at is null and expires_at is null)
    )
);

alter table public.focuselle_pro_entitlements enable row level security;
alter table public.focuselle_pro_events enable row level security;
-- No client policies, and no direct reads or writes even for service_role:
-- the two narrow RPCs are the only intended access surface.
revoke all on public.focuselle_pro_entitlements, public.focuselle_pro_events
    from public, anon, authenticated, service_role;

create function public.focuselle_pro_entitlement() returns jsonb
language plpgsql security definer set search_path = pg_catalog as $$
declare
    uid uuid := auth.uid();
    now_seconds bigint := floor(extract(epoch from clock_timestamp()))::bigint;
    item public.focuselle_pro_entitlements%rowtype;
    state text;
begin
    if uid is null then
        raise insufficient_privilege using message = 'Authentication required';
    end if;
    select * into item from public.focuselle_pro_entitlements where account_id = uid;
    if not found then
        state := 'free';
    elsif item.action = 'revoke' then
        state := 'revoked';
    elsif now_seconds >= item.expires_at then
        state := 'expired';
    elsif now_seconds < item.starts_at then
        state := 'pending';
    else
        state := 'active';
    end if;
    return jsonb_build_object(
        'account_id', uid, 'status', state,
        'expires_at', case when state in ('active','pending','expired') then item.expires_at end,
        'checked_at', now_seconds
    );
end $$;
revoke all on function public.focuselle_pro_entitlement() from public, anon, authenticated, service_role;
grant execute on function public.focuselle_pro_entitlement() to authenticated;

-- SERVER ONLY. This deliberately is not a purchase endpoint.
-- p_event_id is SHA-256 of an opaque provider event identifier. The service
-- must map the paid order to the exact auth.users UUID server-side and use a
-- persistent monotonic account revision for a verified state transition.
create function public.focuselle_pro_apply_event(
    p_account_id uuid,
    p_provider text,
    p_event_id text,
    p_revision bigint,
    p_action text,
    p_starts_at bigint,
    p_expires_at bigint
) returns jsonb
language plpgsql security definer set search_path = pg_catalog as $$
declare
    current_revision bigint;
    original public.focuselle_pro_events%rowtype;
    event_inserted boolean;
begin
    if p_account_id is null or p_provider is null or p_event_id is null
        or p_revision is null or p_action is null
        or p_provider !~ '^[a-z0-9][a-z0-9_-]{0,62}$'
        or p_event_id !~ '^[a-f0-9]{64}$'
        or p_revision not between 1 and 9007199254740991
        or p_action not in ('grant','revoke')
        or (p_action = 'grant' and (
            p_starts_at is null or p_expires_at is null
            or p_starts_at not between 1 and 7258118400
            or p_expires_at not between 1 and 7258118400
            or p_starts_at >= p_expires_at
        ))
        or (p_action = 'revoke' and (p_starts_at is not null or p_expires_at is not null))
    then
        raise invalid_parameter_value using message = 'Invalid entitlement event';
    end if;

    -- Serialize updates to each account; the provider event PK separately
    -- makes conflicting deliveries across accounts fail instead of relinking.
    perform pg_advisory_xact_lock(hashtextextended(p_account_id::text, 61923410));
    select revision into current_revision
      from public.focuselle_pro_entitlements where account_id = p_account_id;

    insert into public.focuselle_pro_events(provider, event_id, account_id, revision, action, starts_at, expires_at)
      values (p_provider, p_event_id, p_account_id, p_revision, p_action, p_starts_at, p_expires_at)
      on conflict (provider, event_id) do nothing;
    event_inserted := found;
    if not event_inserted then
        select * into original from public.focuselle_pro_events where provider = p_provider and event_id = p_event_id;
        if not found or original.account_id is distinct from p_account_id
            or original.revision is distinct from p_revision or original.action is distinct from p_action
            or original.starts_at is distinct from p_starts_at or original.expires_at is distinct from p_expires_at
        then
            raise invalid_parameter_value using message = 'Conflicting entitlement event';
        end if;
        return jsonb_build_object('result','duplicate','revision',current_revision);
    end if;

    if current_revision is not null and p_revision <= current_revision then
        return jsonb_build_object('result','stale','revision',current_revision);
    end if;
    insert into public.focuselle_pro_entitlements(account_id, revision, action, starts_at, expires_at)
      values (p_account_id, p_revision, p_action, p_starts_at, p_expires_at)
      on conflict (account_id) do update set
          revision = excluded.revision, action = excluded.action,
          starts_at = excluded.starts_at, expires_at = excluded.expires_at
      where focuselle_pro_entitlements.revision < excluded.revision;
    return jsonb_build_object('result','applied','revision',p_revision);
end $$;
revoke all on function public.focuselle_pro_apply_event(uuid,text,text,bigint,text,bigint,bigint)
    from public, anon, authenticated, service_role;
grant execute on function public.focuselle_pro_apply_event(uuid,text,text,bigint,text,bigint,bigint)
    to service_role;

commit;
