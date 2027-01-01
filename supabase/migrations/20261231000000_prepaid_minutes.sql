-- Prepaid minutes (issue #109). Paste the whole file into the Supabase SQL
-- editor and run it once. Setup and settings: docs/PREPAID_MINUTES.md.
--
-- Only the `minutes` Edge Function (service_role) reads or writes any of this.
-- No audio, text, email or token is ever stored.

begin;

-- ---------------------------------------------------------------------------
-- Tables
-- ---------------------------------------------------------------------------

-- One row. Change it in the SQL editor; no redeploy is needed.
create table public.minutes_settings (
  id boolean primary key default true check (id),
  access text not null default 'testers' check (access in ('off', 'testers', 'everyone')),
  -- Which minutes can be spent. Real purchases are recorded either way; test
  -- card purchases are ignored once this is PRODUCTION.
  purchase_environment text not null default 'SANDBOX'
    check (purchase_environment in ('SANDBOX', 'PRODUCTION')),
  provider text not null default 'openai',
  transcription_model text not null default 'gpt-transcribe',
  cleanup_model text not null default 'gpt-5.6-luna',
  live_enabled boolean not null default false,
  -- Seconds taken from the balance per second of audio.
  recorded_rate numeric not null default 1 check (recorded_rate > 0),
  live_rate numeric not null default 4 check (live_rate > 0),
  trial_seconds integer not null default 900 check (trial_seconds >= 0),
  trial_hours integer not null default 24 check (trial_hours > 0),
  -- The function refuses anything over 330 seconds whatever this says.
  max_request_seconds integer not null default 305 check (max_request_seconds between 1 and 330),
  account_daily_seconds integer not null default 7200 check (account_daily_seconds >= 0),
  daily_cost_limit_usd numeric not null default 5 check (daily_cost_limit_usd >= 0),
  monthly_cost_limit_usd numeric not null default 50 check (monthly_cost_limit_usd >= 0),
  transcription_usd_per_minute numeric not null default 0.0045
    check (transcription_usd_per_minute >= 0),
  cleanup_usd_per_minute numeric not null default 0.0003 check (cleanup_usd_per_minute >= 0)
);
insert into public.minutes_settings default values;

create table public.minutes_testers (
  user_id uuid primary key references auth.users (id) on delete cascade
);

-- RevenueCat product id (a Stripe price or product id) to seconds.
create table public.minutes_packs (
  product_id text primary key,
  seconds integer not null check (seconds > 0)
);

create table public.minutes_balances (
  user_id uuid primary key references auth.users (id) on delete cascade,
  -- Bought with real money. Never expires. A refund may take it below zero.
  paid_seconds integer not null default 0,
  -- Bought with test cards. Spendable only while purchases are SANDBOX.
  sandbox_seconds integer not null default 0,
  trial_seconds integer not null default 0 check (trial_seconds >= 0),
  trial_started_at timestamptz,
  trial_expires_at timestamptz
);

-- Append only. The deltas are signed: positive adds minutes.
create table public.minutes_ledger (
  id bigint generated always as identity primary key,
  user_id uuid not null references auth.users (id) on delete cascade,
  kind text not null check (kind in ('purchase', 'refund', 'trial', 'usage')),
  trial_delta integer not null default 0,
  paid_delta integer not null default 0,
  environment text check (environment in ('SANDBOX', 'PRODUCTION')),
  transaction_id text,
  request_id uuid,
  created_at timestamptz not null default now()
);
create unique index minutes_ledger_one_purchase on public.minutes_ledger (transaction_id)
  where kind = 'purchase';
create unique index minutes_ledger_one_refund on public.minutes_ledger (transaction_id)
  where kind = 'refund';
create index minutes_ledger_user on public.minutes_ledger (user_id, created_at);

create table public.minutes_requests (
  user_id uuid not null references auth.users (id) on delete cascade,
  request_id uuid not null,
  state text not null default 'held'
    check (state in ('held', 'settled', 'released', 'abandoned')),
  trial_held integer not null,
  paid_held integer not null,
  -- Which paid balance the hold came from.
  environment text not null check (environment in ('SANDBOX', 'PRODUCTION')),
  audio_ms integer not null,
  provider text not null,
  model text not null,
  estimated_cost_usd numeric not null,
  created_at timestamptz not null default now(),
  finished_at timestamptz,
  primary key (user_id, request_id)
);
create index minutes_requests_recent on public.minutes_requests (user_id, created_at);

-- Estimated provider spending per UTC day. It has no user id, so deleting an
-- account does not lower it.
create table public.minutes_spend (
  day date primary key,
  cost_usd numeric not null default 0
);

-- ---------------------------------------------------------------------------
-- Internal helpers (not callable through the API)
-- ---------------------------------------------------------------------------

create function public.minutes_allowed(p_user uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select case s.access
    when 'everyone' then true
    when 'testers' then exists (select 1 from public.minutes_testers t where t.user_id = p_user)
    else false
  end
  from public.minutes_settings s
$$;

-- Whether a purchase or refund from this environment is written down. Real
-- money always is, so that a setting cannot lose what a customer paid. Test
-- cards count only while the setting is SANDBOX.
create function public.minutes_records(p_environment text) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce(
    p_environment = 'PRODUCTION'
      or (p_environment = 'SANDBOX' and s.purchase_environment = 'SANDBOX'),
    false)
  from public.minutes_settings s
$$;

-- Gives back holds that were never settled or released. The caller holds the
-- balance lock. The estimated cost stays counted: the provider may have run.
create function public.minutes_return_abandoned(p_user uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  r public.minutes_requests;
begin
  for r in
    update public.minutes_requests
      set state = 'abandoned', finished_at = now()
      where user_id = p_user and state = 'held' and created_at < now() - interval '10 minutes'
      returning *
  loop
    update public.minutes_balances set
      trial_seconds = trial_seconds + r.trial_held,
      paid_seconds = paid_seconds + case when r.environment = 'PRODUCTION' then r.paid_held else 0 end,
      sandbox_seconds = sandbox_seconds + case when r.environment = 'SANDBOX' then r.paid_held else 0 end
    where user_id = p_user;
  end loop;
end
$$;

-- Creates the balance row if needed and locks it. Every change to an account's
-- minutes goes through this lock.
create function public.minutes_lock_balance(p_user uuid) returns public.minutes_balances
language plpgsql security definer set search_path = '' as $$
declare
  b public.minutes_balances;
begin
  insert into public.minutes_balances (user_id) values (p_user) on conflict do nothing;
  select * into b from public.minutes_balances where user_id = p_user for update;
  return b;
end
$$;

-- What is left to spend, as the app sees it.
create function public.minutes_left(p_user uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'paid_seconds', greatest(0, coalesce(
      case s.purchase_environment when 'PRODUCTION' then b.paid_seconds else b.sandbox_seconds end, 0)),
    'trial_seconds', case when b.trial_expires_at > now() then b.trial_seconds else 0 end)
  from public.minutes_settings s
  left join public.minutes_balances b on b.user_id = p_user
$$;

-- ---------------------------------------------------------------------------
-- Functions the Edge Function calls
-- ---------------------------------------------------------------------------

-- With no user: only whether minutes are open to everyone.
create function public.minutes_status(p_user uuid default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  s public.minutes_settings;
  b public.minutes_balances;
  allowed boolean;
begin
  select * into s from public.minutes_settings;
  if p_user is null then
    return jsonb_build_object('result', 'ok', 'available', s.access = 'everyone');
  end if;
  if not exists (select 1 from auth.users u where u.id = p_user) then
    return jsonb_build_object('result', 'no_account');
  end if;

  select * into b from public.minutes_balances where user_id = p_user for update;
  if found then
    perform public.minutes_return_abandoned(p_user);
    select * into b from public.minutes_balances where user_id = p_user;
  end if;
  allowed := public.minutes_allowed(p_user);

  return public.minutes_left(p_user) || jsonb_build_object(
    'result', 'ok',
    'available', allowed,
    'trial_state', case
      when b.trial_started_at is null then 'not_started'
      when b.trial_expires_at <= now() then 'expired'
      when b.trial_seconds = 0 then 'used_up'
      else 'active'
    end,
    'trial_expires_at', b.trial_expires_at,
    'trial_offer', case when allowed and b.trial_started_at is null and s.trial_seconds > 0
      then jsonb_build_object('seconds', s.trial_seconds, 'hours', s.trial_hours) end,
    'live_enabled', s.live_enabled,
    'max_request_seconds', s.max_request_seconds);
end
$$;

create function public.minutes_start_trial(p_user uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  s public.minutes_settings;
  b public.minutes_balances;
begin
  if not exists (select 1 from auth.users u where u.id = p_user) then
    return jsonb_build_object('result', 'no_account');
  end if;
  b := public.minutes_lock_balance(p_user);
  select * into s from public.minutes_settings;
  if b.trial_started_at is not null then
    return jsonb_build_object('result', 'trial_used');
  end if;
  if not public.minutes_allowed(p_user) or s.trial_seconds = 0 then
    return jsonb_build_object('result', 'not_allowed');
  end if;

  update public.minutes_balances set
    trial_seconds = s.trial_seconds,
    trial_started_at = now(),
    trial_expires_at = now() + make_interval(hours => s.trial_hours)
  where user_id = p_user;
  insert into public.minutes_ledger (user_id, kind, trial_delta)
    values (p_user, 'trial', s.trial_seconds);
  return jsonb_build_object('result', 'started');
end
$$;

-- Sets minutes aside before the provider is called. If anything is left, the
-- whole recording is allowed and takes no more than is left.
create function public.minutes_reserve(
  p_user uuid, p_request uuid, p_audio_ms integer, p_cleanup boolean
) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  s public.minutes_settings;
  b public.minutes_balances;
  trial_left integer;
  paid_left integer;
  required integer;
  trial_take integer;
  paid_take integer;
  used_today integer;
  cost numeric;
  today date := (now() at time zone 'utc')::date;
begin
  if p_audio_ms is null or p_audio_ms < 0 or p_cleanup is null then
    raise exception 'invalid reserve arguments';
  end if;
  if not exists (select 1 from auth.users u where u.id = p_user) then
    return jsonb_build_object('result', 'no_account');
  end if;

  b := public.minutes_lock_balance(p_user);
  perform public.minutes_return_abandoned(p_user);
  select * into b from public.minutes_balances where user_id = p_user;

  if exists (select 1 from public.minutes_requests r
             where r.user_id = p_user and r.request_id = p_request) then
    return jsonb_build_object('result', 'duplicate_request');
  end if;

  -- Locking the settings row makes reserves take turns, so that two accounts
  -- cannot both slip under a service-wide limit.
  select * into s from public.minutes_settings for update;

  if not public.minutes_allowed(p_user) then
    return jsonb_build_object('result', 'not_allowed');
  end if;
  if p_audio_ms > s.max_request_seconds * 1000 then
    return jsonb_build_object('result', 'too_long');
  end if;

  trial_left := case when b.trial_expires_at > now() then b.trial_seconds else 0 end;
  paid_left := greatest(0,
    case s.purchase_environment when 'PRODUCTION' then b.paid_seconds else b.sandbox_seconds end);
  required := greatest(1, ceil(p_audio_ms * s.recorded_rate / 1000))::integer;
  trial_take := least(trial_left, required);
  paid_take := least(paid_left, required - trial_take);
  if trial_take + paid_take = 0 then
    return jsonb_build_object('result', 'no_minutes');
  end if;

  select coalesce(sum(r.trial_held + r.paid_held), 0) into used_today
    from public.minutes_requests r
    where r.user_id = p_user and r.state in ('held', 'settled')
      and r.created_at >= today::timestamp at time zone 'utc';
  if used_today + trial_take + paid_take > s.account_daily_seconds then
    return jsonb_build_object('result', 'account_limit');
  end if;

  -- The provider is paid for the audio sent, not for the minutes taken.
  cost := p_audio_ms / 60000.0
    * (s.transcription_usd_per_minute + case when p_cleanup then s.cleanup_usd_per_minute else 0 end);
  if coalesce((select cost_usd from public.minutes_spend where day = today), 0) + cost
       > s.daily_cost_limit_usd
     or coalesce((select sum(cost_usd) from public.minutes_spend
                  where day >= date_trunc('month', today)::date), 0) + cost
       > s.monthly_cost_limit_usd
  then
    return jsonb_build_object('result', 'service_limit');
  end if;

  update public.minutes_balances set
    trial_seconds = trial_seconds - trial_take,
    paid_seconds = paid_seconds
      - case when s.purchase_environment = 'PRODUCTION' then paid_take else 0 end,
    sandbox_seconds = sandbox_seconds
      - case when s.purchase_environment = 'SANDBOX' then paid_take else 0 end
  where user_id = p_user;

  insert into public.minutes_requests
    (user_id, request_id, trial_held, paid_held, environment, audio_ms,
     provider, model, estimated_cost_usd)
  values
    (p_user, p_request, trial_take, paid_take, s.purchase_environment, p_audio_ms,
     s.provider, s.transcription_model, cost);

  insert into public.minutes_spend (day, cost_usd) values (today, cost)
    on conflict (day) do update set cost_usd = public.minutes_spend.cost_usd + excluded.cost_usd;

  return public.minutes_left(p_user) || jsonb_build_object(
    'result', 'reserved',
    'seconds', trial_take + paid_take,
    'provider', s.provider,
    'model', s.transcription_model,
    'cleanup_model', s.cleanup_model);
end
$$;

-- The dictation worked: the hold becomes a charge.
create function public.minutes_settle(p_user uuid, p_request uuid) returns text
language plpgsql security definer set search_path = '' as $$
declare
  r public.minutes_requests;
begin
  perform 1 from public.minutes_balances where user_id = p_user for update;
  select * into r from public.minutes_requests
    where user_id = p_user and request_id = p_request;
  if not found then return 'unknown'; end if;
  -- Already settled, released, or given back: nothing more is taken.
  if r.state <> 'held' then return r.state; end if;

  update public.minutes_requests set state = 'settled', finished_at = now()
    where user_id = p_user and request_id = p_request;
  insert into public.minutes_ledger (user_id, kind, trial_delta, paid_delta, environment, request_id)
    values (p_user, 'usage', -r.trial_held, -r.paid_held, r.environment, p_request);
  return 'settled';
end
$$;

-- The dictation failed: the minutes go back. The estimated cost goes back only
-- if the provider certainly did not bill for the request.
create function public.minutes_release(p_user uuid, p_request uuid, p_not_billed boolean)
returns text
language plpgsql security definer set search_path = '' as $$
declare
  r public.minutes_requests;
begin
  perform 1 from public.minutes_balances where user_id = p_user for update;
  select * into r from public.minutes_requests
    where user_id = p_user and request_id = p_request;
  if not found then return 'unknown'; end if;
  if r.state <> 'held' then return r.state; end if;

  update public.minutes_requests set state = 'released', finished_at = now()
    where user_id = p_user and request_id = p_request;
  update public.minutes_balances set
    trial_seconds = trial_seconds + r.trial_held,
    paid_seconds = paid_seconds + case when r.environment = 'PRODUCTION' then r.paid_held else 0 end,
    sandbox_seconds = sandbox_seconds + case when r.environment = 'SANDBOX' then r.paid_held else 0 end
  where user_id = p_user;
  if p_not_billed then
    update public.minutes_spend set cost_usd = greatest(0, cost_usd - r.estimated_cost_usd)
      where day = (r.created_at at time zone 'utc')::date;
  end if;
  return 'released';
end
$$;

-- p_users: the ids RevenueCat sent, best first. The first one that is an
-- existing account is credited. Access settings are not checked: money paid is
-- always recorded.
create function public.minutes_apply_purchase(
  p_users uuid[], p_environment text, p_products text[], p_transaction text, p_quantity integer
) returns text
language plpgsql security definer set search_path = '' as $$
declare
  buyer uuid;
  bought integer;
begin
  if p_transaction is null or p_quantity is null or p_quantity < 1 then
    raise exception 'invalid purchase arguments';
  end if;
  if not public.minutes_records(p_environment) then return 'ignored_environment'; end if;
  select p.seconds * p_quantity into bought
    from unnest(p_products) with ordinality as given (product_id, n)
    join public.minutes_packs p using (product_id)
    order by given.n limit 1;
  if bought is null then return 'unknown_product'; end if;
  select u.id into buyer
    from unnest(p_users) with ordinality as given (id, n)
    join auth.users u on u.id = given.id
    order by given.n limit 1;
  if buyer is null then return 'unknown_user'; end if;

  perform public.minutes_lock_balance(buyer);
  insert into public.minutes_ledger (user_id, kind, paid_delta, environment, transaction_id)
    values (buyer, 'purchase', bought, p_environment, p_transaction)
    on conflict do nothing;
  if not found then return 'duplicate'; end if;

  update public.minutes_balances set
    paid_seconds = paid_seconds + case when p_environment = 'PRODUCTION' then bought else 0 end,
    sandbox_seconds = sandbox_seconds + case when p_environment = 'SANDBOX' then bought else 0 end
  where user_id = buyer;
  return 'applied';
end
$$;

-- Takes back exactly what the purchase added, from whoever received it.
-- 'no_purchase' means the refund arrived first and should be sent again.
create function public.minutes_apply_refund(
  p_users uuid[], p_environment text, p_products text[], p_transaction text
) returns text
language plpgsql security definer set search_path = '' as $$
declare
  purchase public.minutes_ledger;
begin
  if p_transaction is null then raise exception 'invalid refund arguments'; end if;
  if not public.minutes_records(p_environment) then return 'ignored_environment'; end if;

  select * into purchase from public.minutes_ledger
    where kind = 'purchase' and transaction_id = p_transaction;
  if not found then
    if not exists (select 1 from public.minutes_packs where product_id = any (p_products)) then
      return 'unknown_product';
    end if;
    if not exists (select 1 from auth.users u where u.id = any (p_users)) then
      return 'unknown_user';
    end if;
    return 'no_purchase';
  end if;

  perform public.minutes_lock_balance(purchase.user_id);
  insert into public.minutes_ledger (user_id, kind, paid_delta, environment, transaction_id)
    values (purchase.user_id, 'refund', -purchase.paid_delta, purchase.environment, p_transaction)
    on conflict do nothing;
  if not found then return 'duplicate'; end if;

  update public.minutes_balances set
    paid_seconds = paid_seconds
      - case when purchase.environment = 'PRODUCTION' then purchase.paid_delta else 0 end,
    sandbox_seconds = sandbox_seconds
      - case when purchase.environment = 'SANDBOX' then purchase.paid_delta else 0 end
  where user_id = purchase.user_id;
  return 'applied';
end
$$;

-- ---------------------------------------------------------------------------
-- Access: server only. Supabase grants new objects to anon and authenticated
-- by default, so everything is revoked here.
-- ---------------------------------------------------------------------------

alter table public.minutes_settings enable row level security;
alter table public.minutes_testers enable row level security;
alter table public.minutes_packs enable row level security;
alter table public.minutes_balances enable row level security;
alter table public.minutes_ledger enable row level security;
alter table public.minutes_requests enable row level security;
alter table public.minutes_spend enable row level security;

revoke all on
  public.minutes_settings, public.minutes_testers, public.minutes_packs,
  public.minutes_balances, public.minutes_ledger, public.minutes_requests,
  public.minutes_spend
from public, anon, authenticated;
revoke all on sequence public.minutes_ledger_id_seq from public, anon, authenticated;

revoke all on function
  public.minutes_allowed(uuid),
  public.minutes_records(text),
  public.minutes_return_abandoned(uuid),
  public.minutes_lock_balance(uuid),
  public.minutes_left(uuid),
  public.minutes_status(uuid),
  public.minutes_start_trial(uuid),
  public.minutes_reserve(uuid, uuid, integer, boolean),
  public.minutes_settle(uuid, uuid),
  public.minutes_release(uuid, uuid, boolean),
  public.minutes_apply_purchase(uuid[], text, text[], text, integer),
  public.minutes_apply_refund(uuid[], text, text[], text)
from public, anon, authenticated, service_role;

grant execute on function
  public.minutes_status(uuid),
  public.minutes_start_trial(uuid),
  public.minutes_reserve(uuid, uuid, integer, boolean),
  public.minutes_settle(uuid, uuid),
  public.minutes_release(uuid, uuid, boolean),
  public.minutes_apply_purchase(uuid[], text, text[], text, integer),
  public.minutes_apply_refund(uuid[], text, text[], text)
to service_role;

commit;
