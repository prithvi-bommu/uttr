// The request handling, with the Supabase and RevenueCat calls passed in.
// Nothing here is logged: requests carry tokens and users carry emails.

import { decide } from "./decision.ts";

export type Caller =
  | { kind: "user"; id: string }
  /** A valid token for a user who no longer exists. */
  | { kind: "gone" }
  | { kind: "rejected" }
  /** The token could not be checked. */
  | { kind: "unavailable" };

export interface Dependencies {
  /** Verifies the access token with Supabase Auth. */
  identify(accessToken: string): Promise<Caller>;
  /** RevenueCat's customer response. Throws when it cannot be read. */
  subscriber(userID: string): Promise<unknown>;
  /** Resolves when the user is deleted, including if they already were. */
  deleteUser(userID: string): Promise<void>;
  now(): number;
}

function reply(status: number, body: Record<string, string>): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json", "cache-control": "no-store" },
  });
}

const deleted = () => reply(200, { status: "deleted" });

export async function handle(request: Request, dependencies: Dependencies): Promise<Response> {
  // Only the Mac app calls this, so there is no CORS and no OPTIONS.
  if (request.method !== "POST") return reply(405, { error: "method_not_allowed" });

  const token = /^Bearer (\S+)$/i.exec(request.headers.get("authorization") ?? "")?.[1];
  if (!token) return reply(401, { error: "unauthorized" });

  // The token is the only thing that says who is asking. The body and the query
  // are never read.
  let caller: Caller;
  try {
    caller = await dependencies.identify(token);
  } catch {
    caller = { kind: "unavailable" };
  }
  if (caller.kind === "gone") return deleted();
  if (caller.kind === "rejected") return reply(401, { error: "unauthorized" });
  if (caller.kind === "unavailable") return reply(503, { error: "check_failed" });

  let decision;
  try {
    decision = decide(await dependencies.subscriber(caller.id), dependencies.now());
  } catch {
    decision = "check_failed";
  }
  if (decision === "active_subscription") return reply(409, { error: decision });
  if (decision !== "allow") return reply(503, { error: "check_failed" });

  try {
    await dependencies.deleteUser(caller.id);
  } catch {
    return reply(500, { error: "delete_failed" });
  }
  return deleted();
}
