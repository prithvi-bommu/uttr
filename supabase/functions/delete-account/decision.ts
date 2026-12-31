// Whether an account may be deleted, judged from RevenueCat's
// GET /v1/subscribers/{app_user_id} response. No network and no platform APIs,
// so it runs under Deno and under `node --test`.

export type Decision = "allow" | "active_subscription" | "check_failed";

type Json = Record<string, unknown>;

function isObject(value: unknown): value is Json {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

/** `null` for absent, `undefined` for something that is not a date. */
function date(value: unknown): number | null | undefined {
  if (value === null || value === undefined) return null;
  if (typeof value !== "string") return undefined;
  const time = Date.parse(value);
  return Number.isNaN(time) ? undefined : time;
}

/**
 * Blocks while any subscription could still charge the customer. A cancelled
 * one does not block, even inside its paid period. Anything unreadable is
 * `check_failed`, so the account is kept. Sandbox and live subscriptions are
 * treated alike.
 */
export function decide(body: unknown, now: number): Decision {
  if (!isObject(body) || !isObject(body.subscriber)) return "check_failed";
  const subscriptions = body.subscriber.subscriptions;
  if (!isObject(subscriptions)) return "check_failed";

  let blocked = false;
  for (const subscription of Object.values(subscriptions)) {
    if (!isObject(subscription) || !("expires_date" in subscription)) return "check_failed";
    const expires = date(subscription.expires_date);
    const grace = date(subscription.grace_period_expires_date);
    const unsubscribed = date(subscription.unsubscribe_detected_at);
    const billingIssue = date(subscription.billing_issues_detected_at);
    const refunded = date(subscription.refunded_at);
    const resumes = date(subscription.auto_resume_date);
    if ([expires, grace, unsubscribed, billingIssue, refunded, resumes].includes(undefined)) {
      return "check_failed";
    }
    // Granted from the RevenueCat dashboard: it never charges.
    if (subscription.store === "promotional") continue;
    if (refunded !== null) continue;
    // A paused subscription starts charging again by itself.
    if (resumes !== null) blocked = true;
    if (unsubscribed !== null) continue;
    const running = expires === null || expires! > now || (grace !== null && grace! > now);
    // A failed payment is retried until the subscription is cancelled.
    if (running || billingIssue !== null) blocked = true;
  }
  return blocked ? "active_subscription" : "allow";
}
