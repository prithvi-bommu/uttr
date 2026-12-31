// Supabase Edge Function: deletes the caller's own account.
// Deploying it is described in docs/ACCOUNT_DELETION.md.

import { createClient } from "npm:@supabase/supabase-js@2";
import { type Caller, handle } from "./handler.ts";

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

function admin() {
  return createClient(required("SUPABASE_URL"), secretKey(), {
    auth: { persistSession: false, autoRefreshToken: false },
  }).auth;
}

Deno.serve((request) =>
  handle(request, {
    async identify(accessToken): Promise<Caller> {
      const { data, error } = await admin().getUser(accessToken);
      if (data.user) return { kind: "user", id: data.user.id };
      // Auth checks the signature before looking the user up.
      if (error?.code === "user_not_found") return { kind: "gone" };
      const status = error?.status ?? 0;
      return status >= 400 && status < 500 ? { kind: "rejected" } : { kind: "unavailable" };
    },

    async subscriber(userID) {
      // A public RevenueCat key, set as a function secret so that moving from
      // sandbox to live (issue #62) is a settings change.
      const response = await fetch(
        `https://api.revenuecat.com/v1/subscribers/${encodeURIComponent(userID)}`,
        {
          headers: { authorization: `Bearer ${required("REVENUECAT_PUBLIC_KEY")}` },
          signal: AbortSignal.timeout(10_000),
        },
      );
      if (!response.ok) throw new Error("RevenueCat lookup failed");
      return await response.json();
    },

    async deleteUser(userID) {
      const { error } = await admin().admin.deleteUser(userID);
      if (error && error.code !== "user_not_found") throw error;
    },

    now: () => Date.now(),
  })
);
