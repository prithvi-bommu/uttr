// The trial protections (the second migration), including running it over data
// the first one already holds. Run with: node --test supabase/tests/minutes-trial.test.ts

import assert from "node:assert/strict";
import { createHmac, randomUUID } from "node:crypto";
import { afterEach, beforeEach, describe, test } from "node:test";
import { count, statement, together } from "./helpers.ts";
import { migration, MIGRATIONS, startPostgres } from "./postgres.ts";

type Database = ReturnType<typeof startPostgres>;
let db: Database;

const call = (name: string, args: Record<string, unknown>) => JSON.parse(db.sql(statement(name, args)));
const number = (query: string) => Number(db.sql(query));
const rows = (query: string) => db.sql(query).split("\n").filter(Boolean);
const upgrade = () => db.sql(migration(MIGRATIONS[1]));

function settings() {
  db.sql(`update public.minutes_settings set access = 'everyone';
    insert into public.minutes_packs values ('price_500', 30000);`);
}

type Identity = [provider: string, id: string];
const apple = (): Identity => ["apple", randomUUID()];

function user({ identities = [apple()], paid = 0 }: { identities?: Identity[]; paid?: number } = {}) {
  const id = randomUUID();
  db.sql(`insert into auth.users values ('${id}');`);
  for (const identity of identities) connect(id, identity);
  if (paid) {
    db.sql(`insert into public.minutes_packs values ('test_${paid}', ${paid}) on conflict do nothing;`);
    call("minutes_apply_purchase", {
      p_users: [id],
      p_environment: "SANDBOX",
      p_products: [`test_${paid}`],
      p_transaction: randomUUID(),
      p_quantity: 1,
    });
  }
  return id;
}

const connect = (id: string, [provider, providerID]: Identity) =>
  db.sql(`insert into auth.identities (user_id, provider, provider_id)
    values ('${id}', '${provider}', '${providerID}');`);
const remove = (id: string) => db.sql(`delete from auth.users where id = '${id}';`);
const start = (id: string) => call("minutes_start_trial", { p_user: id }).result;
const status = (id: string) => call("minutes_status", { p_user: id });
const reserve = (id: string, seconds: number, request = randomUUID() as string) => ({
  request,
  ...call("minutes_reserve", { p_user: id, p_request: request, p_audio_ms: seconds * 1000, p_cleanup: false }),
});
const settle = (id: string, request: string) => call("minutes_settle", { p_user: id, p_request: request });
const release = (id: string, request: string, notBilled = true) =>
  call("minutes_release", { p_user: id, p_request: request, p_not_billed: notBilled });
/** Today's spending: paid cost, trial cost, trials started. */
const today = () =>
  db.sql(`select cost_usd::float8, trial_cost_usd::float8, trials from public.minutes_spend
    where day = (now() at time zone 'utc')::date`).split("|").map(Number);
const fingerprints = () => number("select count(*) from public.minutes_trial_fingerprints");

describe("over an existing database", () => {
  beforeEach(() => {
    db = startPostgres({ migrations: 1 });
    settings();
  });
  afterEach(() => db.stop());

  const snapshot = () =>
    [
      "select * from public.minutes_balances order by user_id",
      "select * from public.minutes_ledger order by id",
      `select user_id, request_id, state, trial_held, paid_held, environment, audio_ms,
        estimated_cost_usd, created_at, finished_at from public.minutes_requests order by request_id`,
      "select day, cost_usd from public.minutes_spend order by day",
    ].map((query) => db.sql(query));

  test("balances, trials and spending survive, and started trials are fingerprinted", () => {
    const linked: Identity[] = [apple(), ["google", "g-1"]];
    const trying = user({ identities: linked, paid: 100 });
    const yesterday = user();
    const buyer = user({ paid: 1000 });
    assert.equal(start(trying), "started");
    assert.equal(start(yesterday), "started");
    db.sql(`update public.minutes_balances set
      trial_started_at = trial_started_at - interval '1 day',
      trial_expires_at = trial_expires_at - interval '1 day' where user_id = '${yesterday}';`);
    settle(trying, reserve(trying, 60).request);
    const inFlight = reserve(trying, 60);
    const before = snapshot();
    const total = number("select sum(cost_usd) from public.minutes_spend");

    upgrade();

    // The new day for yesterday's trial has no cost; everything else is as it was.
    const after = snapshot();
    assert.deepEqual(after.slice(0, 3), before.slice(0, 3));
    assert.equal(number("select sum(cost_usd) from public.minutes_spend"), total);
    assert.equal(number("select sum(trial_cost_usd) from public.minutes_spend"), 0);
    assert.deepEqual(rows("select trials from public.minutes_spend order by day"), ["1", "1"]);
    assert.equal(fingerprints(), 3);

    // The trial in progress goes on, and a hold made before comes back whole.
    assert.equal(release(trying, inFlight.request), "released");
    assert.deepEqual([today()[0], today()[1]], [0.0045, 0]);
    assert.equal(status(trying).trial_seconds, 840);
    assert.equal(reserve(trying, 60).result, "reserved");

    remove(trying);
    for (const identity of linked) assert.equal(start(user({ identities: [identity] })), "trial_used");
    assert.equal(start(buyer), "started");
  });

  test("running it a second time fails and changes nothing", () => {
    const id = user();
    start(id);
    upgrade();
    const state = () => [
      ...snapshot(),
      db.sql("select encode(key, 'hex') from public.minutes_fingerprint_key"),
      db.sql("select * from public.minutes_trial_fingerprints"),
      db.sql("select * from public.minutes_spend"),
    ];
    const once = state();

    assert.throws(upgrade, /already exists/);
    assert.deepEqual(state(), once);
  });

  test("signatures and grants are what they were", () => {
    const grants = () =>
      rows(`select p.oid::regprocedure::text || ' ' || pg_get_function_result(p.oid) || ' '
          || has_function_privilege('service_role', p.oid, 'execute')
        from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname like 'minutes%'
        order by 1`);
    const before = grants();

    upgrade();

    const after = grants();
    assert.deepEqual(after.filter((line) => before.includes(line)), before);
    const added = after.filter((line) => !before.includes(line));
    assert.equal(added.length, 3);
    assert.ok(added.every((line) => line.endsWith(" false")), added.join());
    for (const table of ["minutes_fingerprint_key", "minutes_trial_fingerprints"]) {
      for (const role of ["anon", "authenticated", "service_role"]) {
        assert.throws(() => db.sql(`set role ${role}; select * from public.${table};`), /permission denied/);
      }
      assert.equal(db.sql(`select relrowsecurity from pg_class where oid = 'public.${table}'::regclass`), "t");
    }
  });

  test("it can run while requests are being served", async () => {
    const ids = Array.from({ length: 12 }, () => user({ paid: 10_000 }));
    // One request in the middle of things, holding its lock for a moment.
    const slow = db.connection(`begin;
      select 1 from public.minutes_balances where user_id = '${ids[0]}' for update;
      select pg_sleep(1);
      commit;`);
    const requests = ids.map((id) =>
      db.connection(statement("minutes_reserve", {
        p_user: id,
        p_request: randomUUID(),
        p_audio_ms: 60_000,
        p_cleanup: false,
      }))
    );
    const purchases = ids.map((id) =>
      db.connection(statement("minutes_apply_purchase", {
        p_users: [id],
        p_environment: "SANDBOX",
        p_products: ["price_500"],
        p_transaction: randomUUID(),
        p_quantity: 1,
      }))
    );
    const migrated = db.connection(migration(MIGRATIONS[1]));

    const [, , results, bought] = await Promise.all([slow, migrated, Promise.all(requests), Promise.all(purchases)]);

    assert.deepEqual(count(results), { reserved: 12 });
    assert.deepEqual(bought.map((text) => JSON.parse(text)), Array(12).fill("applied"));
    assert.equal(number("select count(*) from public.minutes_fingerprint_key"), 1);
  });

  test("if the tables stay busy it gives up and changes nothing", async () => {
    const holder = db.connection(`begin;
      lock table public.minutes_spend in row exclusive mode;
      select pg_sleep(13);
      commit;`);
    while (number("select count(*) from pg_locks where mode = 'RowExclusiveLock' and granted") === 0) {
      await new Promise((resolve) => setTimeout(resolve, 20));
    }

    assert.throws(upgrade, /run this again/);

    assert.equal(db.sql("select to_regclass('public.minutes_fingerprint_key') is null"), "t");
    await holder;
    upgrade();
  });
});

describe("with both migrations", () => {
  beforeEach(() => {
    db = startPostgres();
    settings();
  });
  afterEach(() => db.stop());

  test("a deleted account that signs up again gets no second trial", () => {
    const identity = apple();
    const first = user({ identities: [identity] });
    assert.equal(start(first), "started");
    remove(first);

    const again = user({ identities: [identity] });
    assert.deepEqual([status(again).trial_offer, status(again).trial_state], [null, "not_started"]);
    assert.equal(start(again), "trial_used");
    assert.equal(status(again).trial_seconds, 0);
    // Someone else, and the same subject at another provider, are new.
    assert.equal(start(user()), "started");
    assert.equal(start(user({ identities: [["google", identity[1]]] })), "started");
  });

  test("either of two linked sign-ins blocks, and one connected later is not recorded", () => {
    const first: Identity = apple();
    const second: Identity = ["google", "g-2"];
    const id = user({ identities: [first, second] });
    start(id);
    const late: Identity = ["google", "g-late"];
    connect(id, late);
    assert.equal(fingerprints(), 2);
    remove(id);

    for (const identities of [[first], [second], [apple(), second]]) {
      const again = user({ identities });
      assert.equal(start(again), "trial_used");
      assert.equal(status(again).trial_offer, null);
      remove(again);
    }
    assert.equal(start(user({ identities: [late] })), "started");
  });

  test("an account with no sign-in identity gets no trial", () => {
    const id = user({ identities: [] });
    assert.equal(status(id).trial_offer, null);
    assert.equal(start(id), "not_allowed");
    assert.equal(fingerprints(), 0);
  });

  test("only a keyed hash and the day are kept", () => {
    const identity = apple();
    start(user({ identities: [identity] }));

    const key = Buffer.from(db.sql("select encode(key, 'hex') from public.minutes_fingerprint_key"), "hex");
    assert.equal(key.length, 32);
    assert.equal(
      db.sql("select encode(fingerprint, 'hex') from public.minutes_trial_fingerprints"),
      createHmac("sha256", key).update(`["${identity[0]}", "${identity[1]}"]`).digest("hex"),
    );
    assert.deepEqual(
      rows(`select column_name from information_schema.columns
        where table_name = 'minutes_trial_fingerprints' order by 1`),
      ["day", "fingerprint"],
    );
    assert.equal(
      number(`select count(*) from pg_constraint
        where conrelid = 'public.minutes_trial_fingerprints'::regclass and contype = 'f'`),
      0,
    );
  });

  test("only so many trials start in a day, even at the same moment", async () => {
    db.sql("update public.minutes_settings set new_trials_per_day = 3;");
    const ids = Array.from({ length: 8 }, () => user());

    const results = await together(db, ids.map((id) => statement("minutes_start_trial", { p_user: id })));

    assert.deepEqual(count(results), { started: 3, service_limit: 5 });
    assert.deepEqual([today()[2], fingerprints()], [3, 3]);
    const waiting = ids.find((id) => status(id).trial_state === "not_started")!;
    const trying = ids.find((id) => status(id).trial_state === "active")!;
    assert.equal(status(waiting).trial_offer, null);
    assert.equal(reserve(trying, 60).result, "reserved");

    // Deleting accounts gives no places back.
    for (const id of ids) if (id !== waiting) remove(id);
    assert.equal(start(waiting), "service_limit");

    // Tomorrow is another day.
    db.sql("update public.minutes_spend set day = day - 1;");
    assert.deepEqual(status(waiting).trial_offer, { seconds: 900, hours: 24 });
    assert.equal(start(waiting), "started");
    db.sql("update public.minutes_settings set new_trials_per_day = 0;");
    assert.equal(start(user()), "service_limit");
  });

  test("trials and paid dictation do not use up each other's limits", () => {
    // A minute is estimated at $0.0045: one paid minute fits.
    db.sql("update public.minutes_settings set daily_cost_limit_usd = 0.005;");
    const trying = user();
    const buyer = user({ paid: 1000 });
    start(trying);
    for (let i = 0; i < 5; i++) assert.equal(reserve(trying, 60).result, "reserved");
    assert.deepEqual(today(), [0, 0.0225, 1]);

    assert.equal(reserve(buyer, 60).result, "reserved");
    assert.equal(reserve(buyer, 60).result, "service_limit");
    assert.equal(reserve(trying, 60).result, "reserved");

    // The same for the month.
    db.sql("update public.minutes_settings set daily_cost_limit_usd = 5, monthly_cost_limit_usd = 0.005;");
    assert.equal(reserve(buyer, 60).result, "service_limit");
    assert.equal(reserve(trying, 60).result, "reserved");
  });

  test("a request using both kinds of minute is split by its share", () => {
    db.sql("update public.minutes_settings set trial_seconds = 30;");
    const id = user({ paid: 1000 });
    start(id);

    const mixed = reserve(id, 120);

    assert.deepEqual([mixed.seconds, mixed.trial_seconds, mixed.paid_seconds], [120, 0, 910]);
    assert.deepEqual([today()[0], today()[1]], [0.00675, 0.00225]);
    assert.equal(release(id, mixed.request), "released");
    assert.deepEqual([today()[0], today()[1]], [0, 0]);
    assert.equal(status(id).trial_seconds, 30);

    // The paid share is what the paid limit sees.
    db.sql("update public.minutes_settings set daily_cost_limit_usd = 0.006;");
    assert.equal(reserve(id, 120).result, "service_limit");
    assert.equal(status(id).trial_seconds, 30);
    db.sql("update public.minutes_settings set daily_cost_limit_usd = 0.007;");
    assert.equal(reserve(id, 120).result, "reserved");
  });

  test("a billed or abandoned request stays counted where it was", () => {
    db.sql("update public.minutes_settings set trial_seconds = 60;");
    const id = user({ paid: 1000 });
    start(id);
    const billed = reserve(id, 120);
    release(id, billed.request, false);
    assert.deepEqual([today()[0], today()[1]], [0.0045, 0.0045]);

    const lost = reserve(id, 120);
    db.sql(`update public.minutes_requests set created_at = now() - interval '11 minutes'
      where request_id = '${lost.request}';`);
    assert.equal(status(id).trial_seconds, 60);
    assert.equal(status(id).paid_seconds, 1000);
    assert.deepEqual([today()[0], today()[1]], [0.009, 0.009]);
  });
});
