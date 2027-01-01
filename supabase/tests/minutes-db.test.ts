// The migration, against a real temporary Postgres (see postgres.ts). The app
// requests also run through it here, so argument names and results are checked.
// Run with: node --test supabase/tests/minutes-db.test.ts

import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { after, before, beforeEach, test } from "node:test";
import { type Dependencies, handle } from "../functions/minutes/handler.ts";
import { ProviderError } from "../functions/minutes/provider.ts";
import { startPostgres } from "./postgres.ts";

let db: ReturnType<typeof startPostgres>;
before(() => db = startPostgres());
after(() => db?.stop());

beforeEach(() => {
  db.sql(`
    delete from auth.users;
    delete from public.minutes_spend;
    delete from public.minutes_packs;
    delete from public.minutes_settings;
    insert into public.minutes_settings (access) values ('everyone');
    insert into public.minutes_packs values ('price_500', 30000), ('price_1000', 60000);
  `);
});

function literal(value: unknown): string {
  if (value === null) return "null";
  if (typeof value === "number" || typeof value === "boolean") return String(value);
  const quoted = (text: unknown) => `'${String(text).replaceAll("'", "''")}'`;
  if (Array.isArray(value)) {
    const type = value.every((item) => /^[0-9a-f-]{36}$/.test(String(item))) ? "uuid" : "text";
    return `array[${value.map(quoted).join(",")}]::${type}[]`;
  }
  return quoted(value);
}

/** Calls a function as `service_role`, with named arguments as PostgREST does. */
function statement(name: string, args: Record<string, unknown>) {
  const list = Object.entries(args).map(([key, value]) => `${key} => ${literal(value)}`).join(", ");
  return `set role service_role; select to_json(public.${name}(${list}));`;
}

const call = (name: string, args: Record<string, unknown>) => JSON.parse(db.sql(statement(name, args)));

function user({ paid = 0, tester = false } = {}) {
  const id = randomUUID();
  db.sql(`insert into auth.users values ('${id}');`);
  if (tester) db.sql(`insert into public.minutes_testers values ('${id}');`);
  if (paid) buy(id, { seconds: paid });
  return id;
}

function buy(id: string, { seconds = 0, transaction = randomUUID() as string, environment = "SANDBOX" } = {}) {
  let product = "price_500";
  if (seconds) {
    product = `price_test_${seconds}`;
    db.sql(`insert into public.minutes_packs values ('${product}', ${seconds}) on conflict do nothing;`);
  }
  return call("minutes_apply_purchase", {
    p_users: [id],
    p_environment: environment,
    p_products: [product],
    p_transaction: transaction,
    p_quantity: 1,
  });
}

const refund = (id: string, transaction: string, environment = "SANDBOX") =>
  call("minutes_apply_refund", {
    p_users: [id],
    p_environment: environment,
    p_products: ["price_500"],
    p_transaction: transaction,
  });

const reserve = (id: string, seconds: number, request = randomUUID() as string, cleanup = false) => ({
  request,
  ...call("minutes_reserve", { p_user: id, p_request: request, p_audio_ms: seconds * 1000, p_cleanup: cleanup }),
});
const settle = (id: string, request: string) => call("minutes_settle", { p_user: id, p_request: request });
const release = (id: string, request: string, notBilled = true) =>
  call("minutes_release", { p_user: id, p_request: request, p_not_billed: notBilled });
const status = (id: string) => call("minutes_status", { p_user: id });
const number = (query: string) => Number(db.sql(query));
const spent = () => number("select coalesce(sum(cost_usd), 0) from public.minutes_spend");
const age = (request: string) =>
  db.sql(`update public.minutes_requests set created_at = now() - interval '11 minutes'
          where request_id = '${request}';`);

/**
 * Runs each statement on its own connection, all at the same moment: they wait
 * on a lock that is released only once every one of them is queued.
 */
async function together(statements: string[]): Promise<string[]> {
  const gate = db.connection(`
    select pg_advisory_lock(1);
    do $$ begin
      for i in 1..1000 loop
        exit when (select count(*) from pg_locks where locktype = 'advisory' and not granted)
          = ${statements.length};
        perform pg_sleep(0.01);
      end loop;
    end $$;
    select count(*) from pg_locks where locktype = 'advisory' and not granted;
  `);
  while (number("select count(*) from pg_locks where locktype = 'advisory' and granted") === 0) {
    await new Promise((resolve) => setTimeout(resolve, 10));
  }
  const results = statements.map((text) => db.connection(`
    \\o /dev/null
    select pg_advisory_lock_shared(1);
    \\o
    ${text}
  `));
  assert.equal((await gate).split("\n").pop(), String(statements.length), "all connections queued");
  return await Promise.all(results);
}

const reserveStatement = (id: string, seconds: number, request = randomUUID() as string) =>
  statement("minutes_reserve", { p_user: id, p_request: request, p_audio_ms: seconds * 1000, p_cleanup: false });

const count = (results: string[]) => {
  const totals: Record<string, number> = {};
  for (const result of results.map((text) => JSON.parse(text).result)) totals[result] = (totals[result] ?? 0) + 1;
  return totals;
};

test("concurrent reserves cannot spend the same minutes", async () => {
  const id = user({ paid: 100 });
  const results = await together(Array.from({ length: 12 }, () => reserveStatement(id, 60)));

  assert.deepEqual(count(results), { reserved: 2, no_minutes: 10 });
  assert.equal(number("select sum(paid_held) from public.minutes_requests"), 100);
  assert.equal(number(`select sandbox_seconds from public.minutes_balances where user_id = '${id}'`), 0);
});

test("concurrent reserves cannot pass the account's daily limit", async () => {
  db.sql("update public.minutes_settings set account_daily_seconds = 150;");
  const id = user({ paid: 10_000 });
  const results = await together(Array.from({ length: 10 }, () => reserveStatement(id, 60)));

  assert.deepEqual(count(results), { reserved: 2, account_limit: 8 });
});

test("concurrent reserves by different accounts cannot pass the service limits", async () => {
  // A minute of audio is estimated at $0.0045, so two fit under a cent.
  for (const limit of ["daily_cost_limit_usd", "monthly_cost_limit_usd"]) {
    db.sql(`delete from auth.users; delete from public.minutes_spend;
      update public.minutes_settings set daily_cost_limit_usd = 5, monthly_cost_limit_usd = 50;
      update public.minutes_settings set ${limit} = 0.01;`);
    const ids = Array.from({ length: 8 }, () => user({ paid: 10_000 }));
    const results = await together(ids.map((id) => reserveStatement(id, 60)));

    assert.deepEqual(count(results), { reserved: 2, service_limit: 6 }, limit);
    assert.equal(spent(), 0.009);
  }
});

test("the same request id, even at the same moment, is held once", async () => {
  const id = user({ paid: 1000 });
  const request = randomUUID();
  const results = await together(Array.from({ length: 6 }, () => reserveStatement(id, 60, request)));

  assert.deepEqual(count(results), { reserved: 1, duplicate_request: 5 });
  assert.equal(status(id).paid_seconds, 940);
  // A finished request cannot be reused either.
  release(id, request);
  assert.equal(reserve(id, 60, request).result, "duplicate_request");
  // Another account is free to use the same id.
  assert.equal(reserve(user({ paid: 100 }), 60, request).result, "reserved");
});

test("the last few seconds do not cut a recording off", () => {
  const id = user({ paid: 10 });
  const hold = reserve(id, 60);

  assert.deepEqual([hold.result, hold.seconds, hold.paid_seconds], ["reserved", 10, 0]);
  assert.equal(reserve(id, 1).result, "no_minutes");
});

test("rates multiply, part seconds round up, and long recordings are refused", () => {
  db.sql("update public.minutes_settings set recorded_rate = 1.5;");
  const id = user({ paid: 1000 });

  const hold = call("minutes_reserve", { p_user: id, p_request: randomUUID(), p_audio_ms: 2100, p_cleanup: true });
  assert.equal(hold.seconds, 4);
  assert.equal(reserve(id, 306).result, "too_long");
  assert.equal(reserve(id, 305).result, "reserved");
});

test("settling charges once and releasing gives back once", () => {
  const id = user({ paid: 1000 });
  const kept = reserve(id, 60);
  const failed = reserve(id, 30);

  assert.equal(settle(id, kept.request), "settled");
  assert.equal(settle(id, kept.request), "settled");
  assert.equal(release(id, kept.request), "settled");
  assert.equal(release(id, failed.request), "released");
  assert.equal(release(id, failed.request), "released");
  assert.equal(settle(id, failed.request), "released");
  assert.equal(status(id).paid_seconds, 940);
  assert.equal(number("select sum(paid_delta) from public.minutes_ledger where kind = 'usage'"), -60);
  // Only the dictation that worked is counted as spending.
  assert.equal(spent(), 0.0045);
});

test("a release keeps the cost when the provider may have billed", () => {
  const id = user({ paid: 1000 });
  const request = reserve(id, 60).request;

  assert.equal(release(id, request, false), "released");
  assert.equal(status(id).paid_seconds, 1000);
  assert.equal(spent(), 0.0045);
  // A second release cannot give the cost back.
  assert.equal(release(id, request, true), "released");
  assert.equal(spent(), 0.0045);
});

test("an abandoned hold comes back, and a late settle changes nothing", () => {
  const id = user({ paid: 100 });
  const first = reserve(id, 100);
  assert.equal(reserve(id, 10).result, "no_minutes");

  age(first.request);
  assert.equal(status(id).paid_seconds, 100);
  assert.equal(settle(id, first.request), "abandoned");
  assert.equal(release(id, first.request), "abandoned");
  assert.equal(status(id).paid_seconds, 100);
  assert.equal(number("select count(*) from public.minutes_ledger where kind = 'usage'"), 0);
  // The provider may have been paid, so the spending stays counted.
  assert.equal(spent(), 0.0075);

  // The next reserve gives holds back too.
  const second = reserve(id, 100);
  age(second.request);
  assert.equal(reserve(id, 100).result, "reserved");
});

test("a purchase is credited once", async () => {
  const id = user();
  const transaction = randomUUID();
  const apply = statement("minutes_apply_purchase", {
    p_users: [id],
    p_environment: "SANDBOX",
    p_products: ["price_500"],
    p_transaction: transaction,
    p_quantity: 1,
  });
  const results = await together(Array.from({ length: 6 }, () => apply));

  assert.deepEqual(results.map((text) => JSON.parse(text)).sort(), ["applied", ...Array(5).fill("duplicate")]);
  assert.equal(status(id).paid_seconds, 30000);
});

test("a purchase goes to the first existing account and only for a listed pack", () => {
  const id = user();
  const purchase = (users: string[], products: string[]) =>
    call("minutes_apply_purchase", {
      p_users: users,
      p_environment: "SANDBOX",
      p_products: products,
      p_transaction: randomUUID(),
      p_quantity: 2,
    });

  assert.equal(purchase([randomUUID()], ["price_500"]), "unknown_user");
  assert.equal(purchase([id], ["price_weekly"]), "unknown_product");
  assert.equal(purchase([randomUUID(), id], ["prod_x", "price_500"]), "applied");
  assert.equal(status(id).paid_seconds, 60000);
});

test("a refund is applied once, may go below zero, and waits for its purchase", () => {
  const id = user();
  const transaction = randomUUID();

  assert.equal(refund(id, transaction), "no_purchase");
  assert.equal(refund(randomUUID(), transaction), "unknown_user");
  buy(id, { transaction });
  settle(id, reserve(id, 300).request);
  assert.equal(refund(id, transaction), "applied");
  assert.equal(refund(id, transaction), "duplicate");

  assert.equal(number(`select sandbox_seconds from public.minutes_balances where user_id = '${id}'`), -300);
  assert.equal(status(id).paid_seconds, 0);
  assert.equal(reserve(id, 1).result, "no_minutes");
  // The next purchase pays the debt first.
  buy(id);
  assert.equal(status(id).paid_seconds, 29700);
});

test("test-card minutes cannot be spent once purchases are live", () => {
  const id = user({ paid: 500 });
  db.sql("update public.minutes_settings set purchase_environment = 'PRODUCTION';");

  assert.equal(status(id).paid_seconds, 0);
  assert.equal(reserve(id, 10).result, "no_minutes");
  const transaction = randomUUID();
  assert.equal(buy(id, { environment: "SANDBOX", transaction }), "ignored_environment");
  assert.equal(refund(id, transaction, "SANDBOX"), "ignored_environment");
  assert.equal(buy(id, { environment: "PRODUCTION" }), "applied");
  assert.equal(status(id).paid_seconds, 30000);
});

test("a real purchase and refund are recorded while the setting is still SANDBOX", () => {
  const id = user();
  const transaction = randomUUID();
  const paid = () => number(`select paid_seconds from public.minutes_balances where user_id = '${id}'`);

  assert.equal(buy(id, { environment: "PRODUCTION", transaction }), "applied");
  assert.equal(buy(id, { environment: "PRODUCTION", transaction }), "duplicate");
  assert.equal(paid(), 30000);
  // Not spendable until the setting changes.
  assert.equal(reserve(id, 10).result, "no_minutes");
  db.sql("update public.minutes_settings set purchase_environment = 'PRODUCTION';");
  assert.equal(status(id).paid_seconds, 30000);

  db.sql("update public.minutes_settings set purchase_environment = 'SANDBOX';");
  assert.equal(refund(id, transaction, "PRODUCTION"), "applied");
  assert.equal(paid(), 0);
  assert.equal(buy(id, { environment: "STAGING" }), "ignored_environment");
});

test("a hold taken before going live goes back where it came from", () => {
  const id = user({ paid: 500 });
  const hold = reserve(id, 100);
  db.sql("update public.minutes_settings set purchase_environment = 'PRODUCTION';");
  release(id, hold.request);

  assert.equal(db.sql(`select sandbox_seconds, paid_seconds from public.minutes_balances
    where user_id = '${id}'`), "500|0");
});

test("the trial starts once, is spent first, and expires", async () => {
  const id = user({ paid: 100 });
  assert.deepEqual(status(id).trial_offer, { seconds: 900, hours: 24 });
  const start = statement("minutes_start_trial", { p_user: id });
  assert.deepEqual(count(await together([start, start, start, start])), { started: 1, trial_used: 3 });

  assert.deepEqual([status(id).trial_state, status(id).trial_seconds, status(id).trial_offer], ["active", 900, null]);
  assert.equal(number("select extract(epoch from trial_expires_at - trial_started_at) from public.minutes_balances"), 86400);
  const hold = reserve(id, 100);
  settle(id, hold.request);
  assert.deepEqual([hold.trial_seconds, hold.paid_seconds], [800, 100]);

  db.sql("update public.minutes_balances set trial_expires_at = now() - interval '1 second';");
  assert.deepEqual([status(id).trial_state, status(id).trial_seconds], ["expired", 0]);
  assert.equal(reserve(id, 100).paid_seconds, 0);
  assert.equal(reserve(id, 100).result, "no_minutes");
  assert.equal(call("minutes_start_trial", { p_user: id }).result, "trial_used");
});

test("a recording can use the end of the trial and then paid minutes", () => {
  const id = user({ paid: 100 });
  db.sql("update public.minutes_settings set trial_seconds = 30;");
  call("minutes_start_trial", { p_user: id });

  const hold = reserve(id, 50);
  assert.deepEqual([hold.seconds, hold.trial_seconds, hold.paid_seconds], [50, 0, 80]);
  assert.equal(status(id).trial_state, "used_up");
});

test("access limits who can use minutes, but not who is credited", () => {
  const tester = user({ tester: true });
  const other = user();
  for (const [access, allowed] of [["testers", [true, false]], ["off", [false, false]]] as const) {
    db.sql(`update public.minutes_settings set access = '${access}';`);
    assert.deepEqual([status(tester).available, status(other).available], allowed, access);
    assert.equal(call("minutes_status", { p_user: null }).available, false);
  }
  assert.equal(buy(other), "applied");
  assert.equal(reserve(other, 10).result, "not_allowed");
  assert.equal(call("minutes_start_trial", { p_user: other }).result, "not_allowed");
  assert.equal(status(other).trial_offer, null);

  db.sql("update public.minutes_settings set access = 'everyone';");
  assert.equal(call("minutes_status", { p_user: null }).available, true);
});

test("deleting an account removes everything about it but not the spending totals", () => {
  const id = user({ paid: 1000, tester: true });
  call("minutes_start_trial", { p_user: id });
  settle(id, reserve(id, 60).request);
  const open = reserve(id, 60);
  const total = spent();

  db.sql(`delete from auth.users where id = '${id}';`);
  for (const table of ["balances", "ledger", "requests", "testers"]) {
    assert.equal(number(`select count(*) from public.minutes_${table}`), 0, table);
  }
  assert.equal(spent(), total);
  assert.equal(settle(id, open.request), "unknown");
  for (const result of [status(id), reserve(id, 1), call("minutes_start_trial", { p_user: id })]) {
    assert.equal(result.result, "no_account");
  }
});

test("there is only one settings row", () => {
  assert.throws(() => db.sql("insert into public.minutes_settings default values;"), /duplicate key/);
  assert.throws(() => db.sql("insert into public.minutes_settings (id) values (false);"), /check constraint/);
});

test("anon and authenticated can reach no table, sequence or function", () => {
  const names = (query: string) => db.sql(query).split("\n").filter(Boolean);
  const tables = names(`select oid::regclass from pg_class
    where relnamespace = 'public'::regnamespace and relname like 'minutes%' and relkind = 'r'`);
  const functions = names(`select oid::regprocedure from pg_proc
    where pronamespace = 'public'::regnamespace and proname like 'minutes%'`);
  assert.equal(tables.length, 7);
  assert.equal(functions.length, 12);

  for (const role of ["anon", "authenticated"]) {
    for (const table of tables) {
      for (const privilege of ["select", "insert", "update", "delete", "truncate", "references", "trigger"]) {
        assert.equal(db.sql(`select has_table_privilege('${role}', '${table}', '${privilege}')`), "f", table);
      }
      assert.throws(() => db.sql(`set role ${role}; select * from ${table};`), /permission denied/, table);
    }
    for (const name of functions) {
      assert.equal(db.sql(`select has_function_privilege('${role}', '${name}', 'execute')`), "f", name);
    }
    assert.throws(() => db.sql(`set role ${role}; select public.minutes_status(null);`), /permission denied/);
    assert.equal(db.sql(`select has_sequence_privilege('${role}', 'public.minutes_ledger_id_seq', 'usage')`), "f");
  }
  for (const table of tables) {
    assert.equal(db.sql(`select relrowsecurity from pg_class where oid = '${table}'::regclass`), "t", table);
  }
  assert.equal(number(`select count(*) from pg_policies where tablename like 'minutes%'`), 0);
  assert.equal(
    number(`select count(*) from pg_proc where proname like 'minutes%'
      and (proconfig is null or proconfig::text not like '%search_path=%')`),
    0,
  );
});

// The handler against the real functions.

function dependencies(userID: string, overrides: Partial<Dependencies> = {}): Dependencies {
  return {
    identify: () => Promise.resolve({ kind: "user", id: userID }),
    database: (name, args) => Promise.resolve(call(name, args)),
    provider: () => ({
      transcribe: () => Promise.resolve("um hello"),
      cleanUp: () => Promise.resolve("Hello."),
    }),
    webhookAuthorization: "webhook-value",
    webhookSigningSecret: undefined,
    now: () => Date.now(),
    ...overrides,
  };
}

function wav(seconds: number): BodyInit {
  const data = seconds * 32_000;
  const bytes = new Uint8Array(44 + data);
  const view = new DataView(bytes.buffer);
  bytes.set(new TextEncoder().encode("RIFF"), 0);
  view.setUint32(4, 36 + data, true);
  bytes.set(new TextEncoder().encode("WAVEfmt "), 8);
  for (const [at, value] of [[16, 16], [24, 16_000], [28, 32_000]]) view.setUint32(at, value, true);
  for (const [at, value] of [[20, 1], [22, 1], [32, 2], [34, 16]]) view.setUint16(at, value, true);
  bytes.set(new TextEncoder().encode("data"), 36);
  view.setUint32(40, data, true);
  return bytes;
}

async function send(path: string, all: Dependencies, init: RequestInit = {}) {
  const response = await handle(
    new Request(`https://example.test/functions/v1/minutes${path}`, {
      method: "POST",
      headers: {
        authorization: path === "/purchases" ? "webhook-value" : "Bearer token",
        "x-uttr-request-id": randomUUID(),
        "x-uttr-cleanup": "on",
      },
      ...init,
    }),
    all,
  );
  return [response.status, await response.json()];
}

test("a purchase, a trial and a dictation through the handler", async () => {
  const id = user();
  const all = dependencies(id);
  const event = {
    type: "NON_RENEWING_PURCHASE",
    environment: "SANDBOX",
    app_user_id: id,
    product_id: "price_500",
    transaction_id: "txn_1",
  };
  const webhook = (fields = {}) => send("/purchases", all, { body: JSON.stringify({ event: { ...event, ...fields } }) });

  assert.deepEqual(await webhook(), [200, { status: "applied" }]);
  assert.deepEqual(await webhook(), [200, { status: "duplicate" }]);
  assert.equal((await send("/trial", all))[0], 200);
  assert.deepEqual(await send("/trial", all), [409, { error: "trial_used" }]);
  assert.deepEqual(await send("/transcribe", all, { body: wav(2) }), [200, {
    text: "Hello.",
    seconds_charged: 2,
    balance: { paid_seconds: 30000, trial_seconds: 898 },
  }]);
  const [code, body] = await send("", all, { method: "GET" });
  assert.equal(code, 200);
  assert.deepEqual(Object.keys(body).sort(), [
    "available",
    "live_enabled",
    "max_request_seconds",
    "paid_seconds",
    "trial_expires_at",
    "trial_offer",
    "trial_seconds",
    "trial_state",
  ]);
  assert.deepEqual(await webhook({ type: "CANCELLATION" }), [200, { status: "applied" }]);
});

test("through the handler, a failed transcription is free", async () => {
  const id = user({ paid: 100 });
  const failing = (error: Error) =>
    dependencies(id, {
      provider: () => ({ transcribe: () => Promise.reject(error), cleanUp: () => Promise.reject(error) }),
    });
  const attempt = async (error: Error) => {
    assert.deepEqual(await send("/transcribe", failing(error), { body: wav(2) }), [502, {
      error: "transcription_failed",
    }]);
    assert.equal(status(id).paid_seconds, 100);
  };

  // Refused: nothing is billed, so nothing is counted.
  await attempt(new ProviderError(500));
  assert.equal(spent(), 0);
  // Timed out: the provider may have billed, so the estimate stays.
  await attempt(new DOMException("", "TimeoutError"));
  assert.equal(spent(), 0.00016);
});
