-- Two protections for the free trial (issue #108): an account that is deleted
-- and made again gets no second one, and trials cannot use up the spending
-- limits of paying customers. Needs 20261231000000_prepaid_minutes.sql. Paste
-- the whole file into the Supabase SQL editor and run it once; nothing needs
-- redeploying. Running it a second time fails and changes nothing.

begin;

-- Waits for a moment when nothing is using these tables, and takes them all at
-- once. Taking them one by one could deadlock with a request being served.
do $$
begin
  for attempt in 1..100 loop
    begin
      lock table public.minutes_settings, public.minutes_balances,
        public.minutes_requests, public.minutes_spend
        in access exclusive mode nowait;
      return;
    exception when lock_not_available then
      perform pg_sleep(0.1);
    end;
  end loop;
  raise exception 'Minutes are busy. Nothing was changed: run this again.';
end
$$;

-- ---------------------------------------------------------------------------
-- Tables
-- ---------------------------------------------------------------------------

-- A random key for the fingerprints, made here and never shown.
create table public.minutes_fingerprint_key (
  id boolean primary key default true check (id),
  key bytea not null
);
insert into public.minutes_fingerprint_key (key)
  values (sha256(uuid_send(gen_random_uuid()) || uuid_send(gen_random_uuid())));

-- One row for each sign-in identity of each account that started a trial. It
-- holds no user id and references nothing, so deleting the account keeps it.
create table public.minutes_trial_fingerprints (
  fingerprint bytea primary key,
  day date not null
);

alter table public.minutes_settings
  add column new_trials_per_day integer not null default 20 check (new_trials_per_day >= 0);

-- cost_usd is now the cost of paid minutes only. Days before this migration
-- keep their whole cost there.
alter table public.minutes_spend
  add column trial_cost_usd numeric not null default 0,
  add column trials integer not null default 0;

-- The part of estimated_cost_usd that trial minutes caused. Requests made
-- before this migration have none, as their whole cost is in cost_usd.
alter table public.minutes_requests
  add column trial_cost_usd numeric not null default 0;

-- ---------------------------------------------------------------------------
-- Internal helpers (not callable through the API)
-- ---------------------------------------------------------------------------

-- HMAC-SHA256 (RFC 2104) of one identity, with Postgres's own sha256.
create function public.minutes_fingerprint(p_provider text, p_provider_id text) returns bytea
language plpgsql stable security definer set search_path = '' as $$
declare
  secret bytea;
  inner_pad bytea := decode(repeat('36', 64), 'hex');
  outer_pad bytea := decode(repeat('5c', 64), 'hex');
begin
  select k.key into strict secret from public.minutes_fingerprint_key k;
  for i in 0..length(secret) - 1 loop
    inner_pad := set_byte(inner_pad, i, get_byte(inner_pad, i) # get_byte(secret, i));
    outer_pad := set_byte(outer_pad, i, get_byte(outer_pad, i) # get_byte(secret, i));
  end loop;
  return sha256(outer_pad || sha256(
    inner_pad || convert_to(jsonb_build_array(p_provider, p_provider_id)::text, 'UTF8')));
end
$$;

-- False if any way this account signs in has had a trial before, and for an
-- account with none.
create function public.minutes_identity_is_new(p_user uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select count(*) > 0 and count(f.fingerprint) = 0
  from auth.identities i
  left join public.minutes_trial_fingerprints f
    on f.fingerprint = public.minutes_fingerprint(i.provider, i.provider_id)
  where i.user_id = p_user
$$;

-- How many more trials may start today (UTC).
create function public.minutes_trials_left() returns integer
language sql stable security definer set search_path = '' as $$
  select s.new_trials_per_day - coalesce(
    (select d.trials from public.minutes_spend d where d.day = (now() at time zone 'utc')::date), 0)
  from public.minutes_settings s
$$;

-- ---------------------------------------------------------------------------
-- Trials already started
-- ---------------------------------------------------------------------------

insert into public.minutes_trial_fingerprints (fingerprint, day)
  select public.minutes_fingerprint(i.provider, i.provider_id),
    min((b.trial_started_at at time zone 'utc')::date)
  from public.minutes_balances b
  join auth.identities i on i.user_id = b.user_id
  where b.trial_started_at is not null
  group by 1;

insert into public.minutes_spend (day, trials)
  select (trial_started_at at time zone 'utc')::date, count(*)
  from public.minutes_balances
  where trial_started_at is not null
  group by 1
  on conflict (day) do update set trials = excluded.trials;

-- ---------------------------------------------------------------------------
-- The functions that change. Same names, arguments, results and grants.
-- ---------------------------------------------------------------------------

create or replace function public.minutes_status(p_user uuid default null) returns jsonb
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
        and public.minutes_identity_is_new(p_user) and public.minutes_trials_left() > 0
      then jsonb_build_object('seconds', s.trial_seconds, 'hours', s.trial_hours) end,
    'live_enabled', s.live_enabled,
    'max_request_seconds', s.max_request_seconds);
end
$$;

create or replace function public.minutes_start_trial(p_user uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  s public.minutes_settings;
  b public.minutes_balances;
  today date := (now() at time zone 'utc')::date;
begin
  if not exists (select 1 from auth.users u where u.id = p_user) then
    return jsonb_build_object('result', 'no_account');
  end if;
  b := public.minutes_lock_balance(p_user);
  -- Locking the settings row makes trial starts take turns, so that two cannot
  -- both take the day's last one.
  select * into s from public.minutes_settings for update;
  if b.trial_started_at is not null then
    return jsonb_build_object('result', 'trial_used');
  end if;
  if not public.minutes_allowed(p_user) or s.trial_seconds = 0 then
    return jsonb_build_object('result', 'not_allowed');
  end if;
  -- An account with no sign-in identity could not be recognised again.
  if not exists (select 1 from auth.identities i where i.user_id = p_user) then
    return jsonb_build_object('result', 'not_allowed');
  end if;
  if not public.minutes_identity_is_new(p_user) then
    return jsonb_build_object('result', 'trial_used');
  end if;
  if public.minutes_trials_left() <= 0 then
    return jsonb_build_object('result', 'service_limit');
  end if;

  insert into public.minutes_trial_fingerprints (fingerprint, day)
    select public.minutes_fingerprint(i.provider, i.provider_id), today
    from auth.identities i where i.user_id = p_user
    on conflict do nothing;
  insert into public.minutes_spend (day, trials) values (today, 1)
    on conflict (day) do update set trials = public.minutes_spend.trials + 1;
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

create or replace function public.minutes_reserve(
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
  trial_cost numeric;
  paid_cost numeric;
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
  -- Split by which minutes it uses. Only the paid share counts against the
  -- service limits, so that trials can never pause paid dictation, and paid
  -- dictation never stops a trial: trials are bounded by how many start a day.
  trial_cost := cost * trial_take / (trial_take + paid_take);
  paid_cost := cost - trial_cost;
  if paid_take > 0 and (
    coalesce((select cost_usd from public.minutes_spend where day = today), 0) + paid_cost
      > s.daily_cost_limit_usd
    or coalesce((select sum(cost_usd) from public.minutes_spend
                 where day >= date_trunc('month', today)::date), 0) + paid_cost
      > s.monthly_cost_limit_usd)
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
     provider, model, estimated_cost_usd, trial_cost_usd)
  values
    (p_user, p_request, trial_take, paid_take, s.purchase_environment, p_audio_ms,
     s.provider, s.transcription_model, cost, trial_cost);

  insert into public.minutes_spend (day, cost_usd, trial_cost_usd)
    values (today, paid_cost, trial_cost)
    on conflict (day) do update set
      cost_usd = public.minutes_spend.cost_usd + excluded.cost_usd,
      trial_cost_usd = public.minutes_spend.trial_cost_usd + excluded.trial_cost_usd;

  return public.minutes_left(p_user) || jsonb_build_object(
    'result', 'reserved',
    'seconds', trial_take + paid_take,
    'provider', s.provider,
    'model', s.transcription_model,
    'cleanup_model', s.cleanup_model);
end
$$;

create or replace function public.minutes_release(p_user uuid, p_request uuid, p_not_billed boolean)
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
    update public.minutes_spend set
      cost_usd = greatest(0, cost_usd - (r.estimated_cost_usd - r.trial_cost_usd)),
      trial_cost_usd = greatest(0, trial_cost_usd - r.trial_cost_usd)
      where day = (r.created_at at time zone 'utc')::date;
  end if;
  return 'released';
end
$$;

-- ---------------------------------------------------------------------------
-- Access: server only. Nothing new is for the Edge Function to use directly.
-- ---------------------------------------------------------------------------

alter table public.minutes_fingerprint_key enable row level security;
alter table public.minutes_trial_fingerprints enable row level security;

revoke all on public.minutes_fingerprint_key, public.minutes_trial_fingerprints
from public, anon, authenticated, service_role;

revoke all on function
  public.minutes_fingerprint(text, text),
  public.minutes_identity_is_new(uuid),
  public.minutes_trials_left()
from public, anon, authenticated, service_role;

commit;
