// The app-facing requests, with the Supabase and provider calls passed in.
// Nothing here logs audio, text, tokens or user ids.

import { MAX_WAV_BYTES, readBody, wavMilliseconds } from "./audio.ts";
import { type Provider, ProviderError } from "./provider.ts";
import { handlePurchase } from "./purchases.ts";
import { receive, type Socket } from "./stream.ts";

export type Caller =
  | { kind: "user"; id: string }
  | { kind: "rejected" }
  /** The token could not be checked. */
  | { kind: "unavailable" };

export interface Dependencies {
  /** Verifies the access token. */
  identify(accessToken: string): Promise<Caller>;
  /** Runs one of the migration's `minutes_…` functions. Throws on failure. */
  database(name: string, args: Record<string, unknown>): Promise<unknown>;
  /** The provider with this name, if its key is set. */
  provider(name: string): Provider | undefined;
  /** The `Authorization` value set on the RevenueCat webhook. */
  webhookAuthorization: string | undefined;
  /** Set only when webhook signing is turned on in RevenueCat. */
  webhookSigningSecret: string | undefined;
  now(): number;
  /** Keeps the function running for this after the answer is sent. */
  background(work: Promise<unknown>): void;
  /** Turns the request into a WebSocket. Throws if it cannot be one. */
  upgrade(request: Request): { socket: Socket; response: Response };
}

// Together with the database calls these stay well under Supabase's 150 s.
const UPLOAD_MS = 30_000;
const TRANSCRIBE_MS = 50_000;
const CLEANUP_MS = 15_000;

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export const reply = (status: number, body: Record<string, unknown>): Response =>
  new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json", "cache-control": "no-store" },
  });

export const fail = (status: number, error: string) => reply(status, { error });

/** The database's refusals, as the apps see them. */
const REFUSALS: Record<string, number> = {
  no_minutes: 402,
  not_allowed: 403,
  duplicate_request: 409,
  trial_used: 409,
  too_long: 413,
  account_limit: 429,
  service_limit: 503,
};

function refusal(result: string): Response {
  if (result === "no_account") return fail(401, "unauthorized");
  const status = REFUSALS[result];
  return status ? fail(status, result) : fail(503, "unavailable");
}

type Row = Record<string, unknown> & { result: string };

interface Claims {
  sub?: unknown;
  role?: unknown;
  is_anonymous?: unknown;
}

/**
 * `getClaims` checks the signature and expiry. This adds that the token is a
 * signed-in person's: an anonymous sign-in would get a new free trial each time.
 */
export async function callerFromToken(
  token: string,
  getClaims: (token: string) => Promise<{
    data: { claims: Claims } | null;
    error: { name?: string; status?: number } | null;
  }>,
): Promise<Caller> {
  try {
    const { data, error } = await getClaims(token);
    if (error) {
      const outage = error.name === "AuthRetryableFetchError" || (error.status ?? 0) >= 500;
      return { kind: outage ? "unavailable" : "rejected" };
    }
    const claims = data?.claims;
    if (
      !claims || claims.role !== "authenticated" || claims.is_anonymous === true ||
      typeof claims.sub !== "string" || !UUID.test(claims.sub)
    ) {
      return { kind: "rejected" };
    }
    return { kind: "user", id: claims.sub.toLowerCase() };
  } catch {
    return { kind: "unavailable" };
  }
}

/** Milliseconds since the last call, to log which step of a dictation is slow. */
function stopwatch(now: () => number): () => number {
  let last = now();
  return () => {
    const previous = last;
    last = now();
    return last - previous;
  };
}

export async function handle(request: Request, dependencies: Dependencies): Promise<Response> {
  // Supabase may or may not include /functions/v1 in the path.
  const route = new URL(request.url).pathname.replace(/^.*?\/minutes(?=\/|$)/, "").replace(/\/$/, "");
  try {
    if (route === "/purchases") return await handlePurchase(request, dependencies);

    // Only the apps call this, so there is no CORS and no OPTIONS.
    const method = { "": "GET", "/trial": "POST", "/transcribe": "POST", "/stream": "GET" }[route];
    if (!method) return fail(404, "not_found");
    if (request.method !== method) return fail(405, "method_not_allowed");

    const authorization = request.headers.get("authorization");
    if (authorization === null && route === "") {
      const row = await dependencies.database("minutes_status", { p_user: null }) as Row;
      return reply(200, { available: row.available === true });
    }

    const token = /^Bearer (\S+)$/i.exec(authorization ?? "")?.[1];
    if (!token) return fail(401, "unauthorized");
    const lap = stopwatch(dependencies.now);
    const caller = await dependencies.identify(token);
    if (caller.kind === "rejected") return fail(401, "unauthorized");
    if (caller.kind === "unavailable") return fail(503, "unavailable");

    if (route === "") return await status(caller.id, dependencies);
    if (route === "/trial") {
      const row = await dependencies.database("minutes_start_trial", { p_user: caller.id }) as Row;
      return row.result === "started" ? await status(caller.id, dependencies) : refusal(row.result);
    }
    if (route === "/stream") return stream(request, caller.id, dependencies, lap);
    return await transcribe(request, caller.id, dependencies, lap);
  } catch {
    // A database call failed or timed out.
    console.warn("minutes: request failed");
    return fail(503, "unavailable");
  }
}

async function status(userID: string, dependencies: Dependencies): Promise<Response> {
  const row = await dependencies.database("minutes_status", { p_user: userID }) as Row;
  if (row.result !== "ok") return refusal(row.result);
  const { result: _, ...body } = row;
  return reply(200, body);
}

/** The same dictation as `/transcribe`, sent while the person is talking. */
function stream(request: Request, userID: string, dependencies: Dependencies, lap: () => number): Response {
  const took: Record<string, number> = { sign_in: lap() };
  const requestID = request.headers.get("x-uttr-request-id") ?? "";
  if (!UUID.test(requestID)) return fail(400, "bad_request");
  if (request.headers.get("upgrade")?.toLowerCase() !== "websocket") return fail(400, "bad_request");

  const { socket, response } = dependencies.upgrade(request);
  dependencies.background(receive(socket, async (wav, milliseconds) => {
    took.talking = lap();
    try {
      return await transcribeRecording({ wav, milliseconds, requestID, cleanup: false }, userID, dependencies, lap, took);
    } catch {
      console.warn("minutes: request failed");
      return fail(503, "unavailable");
    }
  }));
  return response;
}

async function transcribe(
  request: Request,
  userID: string,
  dependencies: Dependencies,
  lap: () => number,
): Promise<Response> {
  const took: Record<string, number> = { sign_in: lap() };
  const requestID = request.headers.get("x-uttr-request-id") ?? "";
  const cleanup = request.headers.get("x-uttr-cleanup");
  if (!UUID.test(requestID) || (cleanup !== "on" && cleanup !== "off")) return fail(400, "bad_request");

  const wav = await readBody(request, MAX_WAV_BYTES, UPLOAD_MS);
  if (wav === "too_large") return fail(413, "too_long");
  if (wav === "too_slow") return fail(408, "upload_timeout");
  if (wav === "failed") return fail(400, "bad_request");
  took.upload = lap();
  const milliseconds = wavMilliseconds(wav);
  if (milliseconds === null) return fail(400, "invalid_audio");
  return await transcribeRecording(
    { wav, milliseconds, requestID, cleanup: cleanup === "on" },
    userID,
    dependencies,
    lap,
    took,
  );
}

interface Recording {
  wav: Uint8Array;
  milliseconds: number;
  requestID: string;
  cleanup: boolean;
}

/** Holds the minutes, gets the words, then charges. */
async function transcribeRecording(
  { wav, milliseconds, requestID, cleanup }: Recording,
  userID: string,
  dependencies: Dependencies,
  lap: () => number,
  took: Record<string, number>,
): Promise<Response> {
  const hold = await dependencies.database("minutes_reserve", {
    p_user: userID,
    p_request: requestID.toLowerCase(),
    p_audio_ms: milliseconds,
    p_cleanup: cleanup,
  }) as Row;
  if (hold.result !== "reserved") return refusal(hold.result);
  took.reserve = lap();

  const ids = { p_user: userID, p_request: requestID.toLowerCase() };
  let provider: Provider | undefined;
  let text: string;
  try {
    provider = dependencies.provider(String(hold.provider));
    if (!provider) throw new Error("no provider");
    text = await provider.transcribe(wav, String(hold.model), AbortSignal.timeout(TRANSCRIBE_MS));
  } catch (error) {
    console.warn("minutes: transcription failed", error instanceof ProviderError ? error.status : "error");
    // Only a refusal, or no call at all, is certainly unbilled. After a timeout
    // or an unreadable answer the estimated cost stays counted.
    const notBilled = !provider ||
      (error instanceof ProviderError && (error.status < 200 || error.status > 299));
    // If this fails too, the hold is given back after 10 minutes.
    await dependencies.database("minutes_release", { ...ids, p_not_billed: notBilled }).catch(() => {});
    return provider ? fail(502, "transcription_failed") : fail(503, "unavailable");
  }

  took.transcribe = lap();

  // Silence gives empty text, and is charged: the provider bills for it.
  if (cleanup && text) {
    try {
      const signal = AbortSignal.timeout(CLEANUP_MS);
      text = await provider.cleanUp(text, String(hold.cleanup_model), signal) || text;
    } catch (error) {
      // The words matter more than the tidying: send them as heard.
      console.warn("minutes: cleanup failed", error instanceof ProviderError ? error.status : "error");
    }
    took.cleanup = lap();
  }

  // Nobody waits for this. The minutes are already held, so the balance below is
  // right. If it cannot be recorded they are given back: that dictation is free.
  dependencies.background(
    dependencies.database("minutes_settle", ids)
      .catch(() => dependencies.database("minutes_settle", ids))
      .catch(() => console.warn("minutes: settle failed"))
      .then(() => {
        took.settle_after_reply = lap();
        console.info("minutes: took ms", JSON.stringify(took));
      }),
  );

  return reply(200, {
    text,
    seconds_charged: hold.seconds,
    balance: { paid_seconds: hold.paid_seconds, trial_seconds: hold.trial_seconds },
  });
}
