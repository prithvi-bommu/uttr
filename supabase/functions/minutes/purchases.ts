// RevenueCat's webhook: minute packs bought and refunded.
// https://www.revenuecat.com/docs/integrations/webhooks
//
// Any answer but 200 makes RevenueCat send the event again (5 times over about
// 80 minutes), so only failures worth repeating get one.

import { readBody } from "./audio.ts";
import { type Dependencies, fail, reply } from "./handler.ts";

const MAX_BYTES = 64 * 1024;
const SIGNATURE_TOLERANCE_SECONDS = 300;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

const bytes = (text: string) => new TextEncoder().encode(text);

/** Compares digests, so the time taken does not depend on where they differ. */
async function sameSecret(given: string, expected: string): Promise<boolean> {
  const [a, b] = await Promise.all(
    [given, expected].map(async (value) => new Uint8Array(await crypto.subtle.digest("SHA-256", bytes(value)))),
  );
  let difference = 0;
  for (let i = 0; i < a.length; i++) difference |= a[i] ^ b[i];
  return difference === 0;
}

/** `t=<seconds>,v1=<hex HMAC-SHA256 of "<t>.<raw body>">` */
export async function validSignature(
  header: string,
  body: Uint8Array,
  secret: string,
  now: number,
): Promise<boolean> {
  const match = /^t=(\d+),v1=([0-9a-f]{64})$/i.exec(header.replaceAll(" ", ""));
  if (!match) return false;
  const [, time, hex] = match;
  if (Math.abs(now / 1000 - Number(time)) > SIGNATURE_TOLERANCE_SECONDS) return false;

  const signed = new Uint8Array([...bytes(`${time}.`), ...body]);
  const signature = Uint8Array.from(hex.match(/../g)!, (pair) => parseInt(pair, 16));
  const key = await crypto.subtle.importKey("raw", bytes(secret), { name: "HMAC", hash: "SHA-256" }, false, [
    "verify",
  ]);
  return await crypto.subtle.verify("HMAC", key, signature, signed);
}

const text = (value: unknown): value is string => typeof value === "string" && value.length > 0;

export async function handlePurchase(request: Request, dependencies: Dependencies): Promise<Response> {
  if (request.method !== "POST") return fail(405, "method_not_allowed");
  const expected = dependencies.webhookAuthorization;
  // Not set up yet: have RevenueCat try again.
  if (!expected) return fail(503, "unavailable");
  if (!await sameSecret(request.headers.get("authorization") ?? "", expected)) {
    return fail(401, "unauthorized");
  }

  const raw = await readBody(request, MAX_BYTES, 10_000);
  if (typeof raw === "string") return fail(raw === "too_large" ? 413 : 400, "bad_request");
  const secret = dependencies.webhookSigningSecret;
  if (secret) {
    const header = request.headers.get("x-revenuecat-webhook-signature") ?? "";
    if (!await validSignature(header, raw, secret, dependencies.now())) return fail(401, "unauthorized");
  }

  let event: Record<string, unknown>;
  try {
    event = JSON.parse(new TextDecoder().decode(raw)).event;
    if (typeof event !== "object" || event === null) throw new Error();
  } catch {
    return fail(400, "bad_request");
  }

  const ignored = reply(200, { status: "ignored" });
  const purchase = event.type === "NON_RENEWING_PURCHASE";
  // For a one-time purchase, CANCELLATION means it was refunded.
  if (!purchase && event.type !== "CANCELLATION") return ignored;

  const products = [event.product_id, event.price_id].filter(text);
  if (!products.length || !text(event.transaction_id) || !text(event.environment)) return ignored;

  // The account id is the App User ID; anything else is an anonymous RevenueCat id.
  const users = [event.app_user_id, event.original_app_user_id, ...[event.aliases].flat()]
    .filter((id): id is string => text(id) && UUID.test(id))
    .map((id) => id.toLowerCase());

  const quantity = Number(event.quantity);
  const result = await dependencies.database(
    purchase ? "minutes_apply_purchase" : "minutes_apply_refund",
    {
      p_users: [...new Set(users)],
      p_environment: event.environment,
      p_products: products,
      p_transaction: event.transaction_id,
      ...(purchase ? { p_quantity: Number.isInteger(quantity) && quantity > 0 ? quantity : 1 } : {}),
    },
  );

  // A refund that arrived before its purchase.
  if (result === "no_purchase") return fail(503, "no_purchase");
  // Both are money paid with no minutes given. See docs/PREPAID_MINUTES.md.
  if (result === "unknown_product" && purchase) {
    // A pack missing from minutes_packs. Fix it, then use Retry in RevenueCat.
    console.warn("minutes: purchase of a product that is not a pack", products[0].slice(0, 100));
  }
  if (result === "unknown_user" && purchase) {
    // No ids here: RevenueCat's copy of the event has them.
    console.warn("minutes: purchase for no existing account", event.environment === "PRODUCTION" ? "PRODUCTION" : "SANDBOX");
  }
  return reply(200, { status: result });
}
