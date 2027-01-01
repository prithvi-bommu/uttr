// What the database tests share.

import assert from "node:assert/strict";
import type { startPostgres } from "./postgres.ts";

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
export function statement(name: string, args: Record<string, unknown>) {
  const list = Object.entries(args).map(([key, value]) => `${key} => ${literal(value)}`).join(", ");
  return `set role service_role; select to_json(public.${name}(${list}));`;
}

/**
 * Runs each statement on its own connection, all at the same moment: they wait
 * on a lock that is released only once every one of them is queued.
 */
export async function together(db: ReturnType<typeof startPostgres>, statements: string[]): Promise<string[]> {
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
  while (db.sql("select count(*) from pg_locks where locktype = 'advisory' and granted") === "0") {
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

export const count = (results: string[]) => {
  const totals: Record<string, number> = {};
  for (const result of results.map((text) => JSON.parse(text).result)) totals[result] = (totals[result] ?? 0) + 1;
  return totals;
};
