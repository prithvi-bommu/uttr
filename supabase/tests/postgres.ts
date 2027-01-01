// A throwaway Postgres for the database tests: its own cluster in a temporary
// directory, reachable only through a unix socket there, removed afterwards.
// Needs `initdb`, `pg_ctl` and `psql` (`brew install postgresql`).

import { execFileSync, spawn } from "node:child_process";
import { mkdtempSync, readdirSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

// The parts of Supabase the migration relies on, including its default grants:
// new objects in `public` are open to anon and authenticated unless revoked.
const SUPABASE_STUB = `
create role anon nologin;
create role authenticated nologin;
create role service_role nologin bypassrls;
create schema auth;
create table auth.users (id uuid primary key);
-- The columns of Supabase Auth's table that matter here, named as it names them.
create table auth.identities (
  id uuid primary key default gen_random_uuid(),
  provider_id text not null,
  user_id uuid not null references auth.users (id) on delete cascade,
  identity_data jsonb not null default '{}',
  provider text not null,
  unique (provider_id, provider)
);
grant usage on schema public to anon, authenticated, service_role;
alter default privileges in schema public grant all on tables to anon, authenticated, service_role;
alter default privileges in schema public grant all on sequences to anon, authenticated, service_role;
alter default privileges in schema public grant all on functions to anon, authenticated, service_role;
`;

const DIRECTORY = new URL("../migrations/", import.meta.url);
/** In the order they are run. */
export const MIGRATIONS = readdirSync(DIRECTORY).filter((name) => name.endsWith(".sql")).sort();
export const migration = (name: string) => readFileSync(new URL(name, DIRECTORY), "utf8");

/** With `migrations` fewer than all, the test applies the rest itself. */
export function startPostgres({ migrations = MIGRATIONS.length } = {}) {
  // Unix socket paths are short, so avoid deep temporary directories.
  const directory = mkdtempSync(join(tmpdir().length < 60 ? tmpdir() : "/tmp", "pg-"));
  const data = join(directory, "data");
  let running = false;

  const interrupted = () => process.exit(1);
  function stop() {
    process.off("exit", stop).off("SIGINT", interrupted).off("SIGTERM", interrupted);
    if (running) {
      running = false;
      execFileSync("pg_ctl", ["-D", data, "-m", "immediate", "-w", "stop"], { stdio: "ignore" });
    }
    rmSync(directory, { recursive: true, force: true });
  }

  const environment = { ...process.env, LC_ALL: "C", PGHOST: directory, PGUSER: "postgres", PGDATABASE: "postgres" };
  try {
    execFileSync("initdb", ["-D", data, "-U", "postgres", "-A", "trust", "-E", "UTF8"], {
      env: environment,
      stdio: "ignore",
    });
    execFileSync("pg_ctl", ["-D", data, "-l", join(directory, "log"), "-w", "-o", `-k '${directory}' -h ''`, "start"], {
      env: environment,
      stdio: "ignore",
    });
    running = true;
  } catch (error) {
    let log = "";
    try {
      log = readFileSync(join(directory, "log"), "utf8");
    } catch { /* it never got that far */ }
    stop();
    throw new Error(`Postgres did not start. ${log}`, { cause: error });
  }
  // Also covers an interrupted run.
  process.once("exit", stop);
  process.once("SIGINT", interrupted).once("SIGTERM", interrupted);

  const args = ["-X", "-q", "-t", "-A", "-v", "ON_ERROR_STOP=1"];

  /** Runs SQL and returns what it printed. Throws with Postgres's message. */
  function sql(statement: string): string {
    try {
      return execFileSync("psql", args, { env: environment, input: statement, stdio: "pipe" }).toString().trim();
    } catch (error) {
      throw new Error(String((error as { stderr?: Buffer }).stderr ?? error).trim());
    }
  }

  /** The same on a separate connection that runs alongside others. */
  function connection(statement: string): Promise<string> {
    return new Promise((resolve, reject) => {
      const child = spawn("psql", args, { env: environment });
      let output = "";
      let errors = "";
      child.stdout.on("data", (chunk) => output += chunk);
      child.stderr.on("data", (chunk) => errors += chunk);
      child.on("close", (code) => code === 0 ? resolve(output.trim()) : reject(new Error(errors.trim())));
      child.stdin.end(statement);
    });
  }

  sql(SUPABASE_STUB);
  for (const name of MIGRATIONS.slice(0, migrations)) sql(migration(name));
  return { sql, connection, stop };
}
