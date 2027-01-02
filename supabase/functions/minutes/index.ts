// Supabase Edge Function: prepaid minutes.
// Deploying it is described in docs/PREPAID_MINUTES.md.

import { createClient } from "npm:@supabase/supabase-js@2.121.0";
import { callerFromToken, type Dependencies, handle } from "./handler.ts";
import { openai } from "./openai.ts";
import type { ProviderFactory } from "./provider.ts";

const providers: Record<string, ProviderFactory> = { openai };

/** Supabase's own; absent when run with plain Deno. */
declare const EdgeRuntime: { waitUntil(work: Promise<unknown>): void } | undefined;

function required(name: string): string {
  const value = Deno.env.get(name);
  if (!value) throw new Error(`${name} is not set`);
  return value;
}

/** Supabase provides the secret key to functions; it is never in the repository. */
function secretKey(): string {
  const keys = Deno.env.get("SUPABASE_SECRET_KEYS");
  return keys ? JSON.parse(keys).default : required("SUPABASE_SERVICE_ROLE_KEY");
}

// Kept between requests so that the signing keys `getClaims` fetches are too.
const client = createClient(required("SUPABASE_URL"), secretKey(), {
  auth: { persistSession: false, autoRefreshToken: false },
});

const dependencies: Dependencies = {
  identify: (token) => callerFromToken(token, (jwt) => client.auth.getClaims(jwt)),

  async database(name, args) {
    const { data, error } = await client.rpc(name, args).abortSignal(AbortSignal.timeout(5_000));
    if (error) throw new Error("database call failed");
    return data;
  },

  provider: (name) =>
    Object.hasOwn(providers, name) ? providers[name]((key) => Deno.env.get(key), fetch) : undefined,

  webhookAuthorization: Deno.env.get("REVENUECAT_WEBHOOK_AUTHORIZATION"),
  webhookSigningSecret: Deno.env.get("REVENUECAT_WEBHOOK_SIGNING_SECRET"),
  now: () => Date.now(),

  background(work) {
    if (typeof EdgeRuntime !== "undefined") EdgeRuntime.waitUntil(work);
  },

  upgrade: (request) => Deno.upgradeWebSocket(request),
};

Deno.serve((request) => handle(request, dependencies));
