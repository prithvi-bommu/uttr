// Run with: node --test supabase/functions/delete-account/delete-account.test.ts

import assert from "node:assert/strict";
import { test } from "node:test";
import { decide } from "./decision.ts";
import { type Caller, type Dependencies, handle } from "./handler.ts";

const now = Date.parse("2027-01-10T00:00:00Z");
const past = "2027-01-01T00:00:00Z";
const future = "2027-02-01T00:00:00Z";

function subscriber(...subscriptions: Record<string, unknown>[]) {
  return {
    subscriber: {
      subscriptions: Object.fromEntries(
        subscriptions.map((fields, index) => [`price_${index}`, { store: "stripe", expires_date: future, ...fields }]),
      ),
    },
  };
}

test("subscriptions that can still charge block deletion", () => {
  for (const fields of [
    {},
    { is_sandbox: true },
    { expires_date: null },
    { expires_date: past, grace_period_expires_date: future },
    { expires_date: past, billing_issues_detected_at: past },
    { expires_date: past, unsubscribe_detected_at: past, auto_resume_date: future },
  ]) {
    assert.equal(decide(subscriber(fields), now), "active_subscription", JSON.stringify(fields));
  }
});

test("cancelled, finished, refunded and granted subscriptions do not block", () => {
  assert.equal(decide(subscriber(), now), "allow");
  for (const fields of [
    { unsubscribe_detected_at: past },
    { expires_date: past },
    { refunded_at: past },
    { store: "promotional" },
  ]) {
    assert.equal(decide(subscriber(fields), now), "allow", JSON.stringify(fields));
  }
});

test("one renewing subscription among cancelled ones blocks", () => {
  assert.equal(decide(subscriber({ unsubscribe_detected_at: past }, {}), now), "active_subscription");
});

test("an unreadable answer is a failed check", () => {
  for (const body of [
    null,
    {},
    { subscriber: {} },
    { subscriber: { subscriptions: [] } },
    { subscriber: { subscriptions: { a: {} } } },
    subscriber({ expires_date: "soon" }),
    subscriber({ unsubscribe_detected_at: 5 }),
  ]) {
    assert.equal(decide(body, now), "check_failed", JSON.stringify(body));
  }
});

function dependencies(overrides: Partial<Dependencies> = {}) {
  const deletedIDs: string[] = [];
  const lookups: string[] = [];
  const all: Dependencies = {
    identify: () => Promise.resolve<Caller>({ kind: "user", id: "me" }),
    subscriber: (id) => {
      lookups.push(id);
      return Promise.resolve(subscriber());
    },
    deleteUser: (id) => {
      deletedIDs.push(id);
      return Promise.resolve();
    },
    now: () => now,
    ...overrides,
  };
  return { all, deletedIDs, lookups };
}

function post(init: RequestInit = {}, url = "https://example.test/delete-account") {
  return new Request(url, { method: "POST", headers: { authorization: "Bearer token" }, ...init });
}

async function result(request: Request, all: Dependencies) {
  const response = await handle(request, all);
  assert.equal(response.headers.get("access-control-allow-origin"), null);
  return [response.status, await response.json()];
}

test("deletes only the user the token belongs to", async () => {
  const { all, deletedIDs, lookups } = dependencies();
  const request = post({ body: JSON.stringify({ user_id: "someone-else" }) }, "https://example.test/?user_id=other");

  assert.deepEqual(await result(request, all), [200, { status: "deleted" }]);
  assert.deepEqual(lookups, ["me"]);
  assert.deepEqual(deletedIDs, ["me"]);
});

test("refuses other methods and missing or bad tokens", async () => {
  const { all, deletedIDs } = dependencies();
  for (const method of ["GET", "DELETE", "OPTIONS"]) {
    assert.equal((await handle(post({ method }), all)).status, 405, method);
  }
  assert.equal((await handle(post({ headers: {} }), all)).status, 401);
  const rejected = dependencies({ identify: () => Promise.resolve({ kind: "rejected" }) });
  assert.equal((await handle(post(), rejected.all)).status, 401);
  assert.deepEqual([...deletedIDs, ...rejected.deletedIDs], []);
});

test("an already deleted account ends cleanly", async () => {
  const { all, deletedIDs } = dependencies({ identify: () => Promise.resolve({ kind: "gone" }) });

  assert.deepEqual(await result(post(), all), [200, { status: "deleted" }]);
  assert.deepEqual(deletedIDs, []);
});

test("keeps the account when subscribed or when a check fails", async () => {
  const cases: [Partial<Dependencies>, number, string][] = [
    [{ subscriber: () => Promise.resolve(subscriber({})) }, 409, "active_subscription"],
    [{ subscriber: () => Promise.reject(new Error()) }, 503, "check_failed"],
    [{ subscriber: () => Promise.resolve({}) }, 503, "check_failed"],
    [{ identify: () => Promise.resolve({ kind: "unavailable" }) }, 503, "check_failed"],
    [{ identify: () => Promise.reject(new Error()) }, 503, "check_failed"],
  ];
  for (const [override, status, error] of cases) {
    const { all, deletedIDs } = dependencies(override);
    assert.deepEqual(await result(post(), all), [status, { error }]);
    assert.deepEqual(deletedIDs, []);
  }
});

test("reports a delete that failed", async () => {
  const { all } = dependencies({ deleteUser: () => Promise.reject(new Error()) });

  assert.deepEqual(await result(post(), all), [500, { error: "delete_failed" }]);
});
