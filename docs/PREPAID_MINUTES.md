# Prepaid minutes

A fourth option beside the three subscriptions (issue #108): buy minutes and
dictate through Uttr's own provider account, with no API key. This document
covers the server (#109). The apps call it; they never see the provider key.

- Database: `supabase/migrations/20261231000000_prepaid_minutes.sql`
- Function: `supabase/functions/minutes/`

## What it does

- Keeps a balance in seconds for each account (the lowercased Supabase user ID,
  which is also the RevenueCat App User ID).
- A free trial: 15 minutes, ending 24 hours after it starts, once per account.
  Trial time is spent first. Bought minutes never expire.
- Credits a pack when RevenueCat reports a purchase, once per store transaction,
  and takes it back on a refund. A refund can leave the balance below zero; the
  next purchase pays that off first. The apps are shown zero.
- For each recording: measures its length from the audio, holds that many
  seconds, calls the provider, then charges. A failed transcription is free. If the provider may still
  have billed for it (a timeout or an unreadable answer), its cost stays in the
  spending totals.
- If anything is left, the whole recording goes through and takes no more than
  is left, so a sentence is not cut off by the last few seconds.
- A recording with no words in it is charged: the provider bills for it, and
  free silence could be used to run up the bill.
- A hold that is never finished is given back after 10 minutes.
- Never stores or logs audio or text. It records the account, length, provider,
  model and estimated cost of each request.

Deleting an account removes all of its rows. The per-day spending totals hold no
account ID and stay. A person who deletes their account and signs up again gets a
new trial; the spending limits bound what that can cost.

## API

Base URL: `https://pnwgvugtffgluvkhgcaz.supabase.co/functions/v1/minutes`

`Authorization: Bearer <access token>` is the only thing that says who is asking.
Anonymous Supabase sign-ins are refused.

### `GET /minutes`

Without an `Authorization` header: `{"available": false}`, which is whether
minutes are open to everyone. Do not send the publishable key as a bearer token.

Signed in:

```json
{
  "available": true,
  "paid_seconds": 30000,
  "trial_seconds": 0,
  "trial_state": "not_started",
  "trial_expires_at": null,
  "trial_offer": { "seconds": 900, "hours": 24 },
  "live_enabled": false,
  "max_request_seconds": 305
}
```

`available` is whether this account may use minutes now. `trial_state` is
`not_started`, `active`, `used_up` or `expired`. `trial_offer` is `null` when
there is nothing to offer.

### `POST /minutes/trial`

Starts the trial and answers like `GET /minutes`.

### `POST /minutes/transcribe`

| Header | Value |
| --- | --- |
| `x-uttr-request-id` | A new UUID for every attempt |
| `x-uttr-cleanup` | `on` or `off` |

The body is the WAV file itself, as `WAVEncoder` writes it: a 44-byte header,
then 16 kHz mono 16-bit PCM. Anything else is refused. Longer recordings are sent
in pieces of up to 300 seconds.

```json
{ "text": "Hello.", "seconds_charged": 2, "balance": { "paid_seconds": 29998, "trial_seconds": 0 } }
```

`text` may be empty. If cleanup fails or takes over 15 seconds, `text` is the
transcript as heard, charged as usual. The request can take up to about two
minutes in the worst case, so give it a timeout of at least 130 seconds.

A request ID is never accepted twice. If a response is lost, sending the same ID
again answers `duplicate_request` and charges nothing more; the text is not kept,
so it cannot be sent again.

### Errors

The body is `{"error": "<code>"}`.

| Status | Code | Meaning for the app |
| --- | --- | --- |
| 400 | `bad_request`, `invalid_audio` | A bug in the app |
| 401 | `unauthorized` | Refresh the sign-in; also a deleted account |
| 402 | `no_minutes` | Offer to buy |
| 403 | `not_allowed` | Minutes are not open to this account |
| 404, 405 | `not_found`, `method_not_allowed` | Wrong path or method |
| 408 | `upload_timeout` | Try again |
| 409 | `duplicate_request` | Already handled |
| 409 | `trial_used` | The trial was already started |
| 413 | `too_long` | Send shorter pieces |
| 429 | `account_limit` | This account's limit for today (UTC) |
| 502 | `transcription_failed` | Try again; nothing was charged |
| 503 | `service_limit` | Uttr's spending limit; not the user's fault |
| 503 | `unavailable` | Try again |

### `POST /minutes/purchases`

RevenueCat's webhook, not for apps. It checks the `Authorization` header and,
when signing is on, `X-RevenueCat-Webhook-Signature`.

- Only `NON_RENEWING_PURCHASE` and `CANCELLATION` (a refund) of a product in
  `minutes_packs` change anything. Subscription events are answered 200.
- A `PRODUCTION` purchase or refund is always recorded, whatever the settings
  say, so real money is never dropped. `SANDBOX` ones are ignored once
  `purchase_environment` is `PRODUCTION`.
- The account is the first of `app_user_id`, `original_app_user_id` and
  `aliases` that is an existing user. None: answered 200, not retried (see
  [Paid, but no minutes](#paid-but-no-minutes)).
- A database failure, or a refund that arrives before its purchase, gets 503, and
  RevenueCat retries 5 times over about 80 minutes. After that, use **Retry** on
  the event in the RevenueCat dashboard.

## Settings

One row in `minutes_settings`. Changes apply to the next request; no redeploy.

```sql
update public.minutes_settings set access = 'off';  -- stop everything
```

| Column | Default | Meaning |
| --- | --- | --- |
| `access` | `testers` | `off`, `testers` or `everyone`. Purchases are recorded in all three |
| `purchase_environment` | `SANDBOX` | Which minutes can be spent: `SANDBOX` or `PRODUCTION`. Real purchases are recorded either way |
| `provider` | `openai` | Must be listed in `index.ts` |
| `transcription_model` | `gpt-transcribe` | |
| `cleanup_model` | `gpt-5.6-luna` | Called with `reasoning_effort: none`; a model that refuses it gives uncleaned text |
| `live_enabled` | `false` | Reported to apps. Live transcription is not built |
| `recorded_rate` | 1 | Seconds taken per second of audio |
| `live_rate` | 4 | For live transcription, later |
| `trial_seconds`, `trial_hours` | 900, 24 | Applies to trials started afterwards |
| `max_request_seconds` | 305 | At most 330 |
| `account_daily_seconds` | 7200 | Seconds one account can be charged per UTC day |
| `daily_cost_limit_usd` | 5 | Estimated provider cost for everyone, per UTC day |
| `monthly_cost_limit_usd` | 50 | The same, per UTC month |
| `transcription_usd_per_minute` | 0.0045 | For the estimate; check OpenAI's price list |
| `cleanup_usd_per_minute` | 0.0003 | For the estimate |

The cost limits rest on estimates. Also set a budget on the OpenAI account.

Spending so far:

```sql
select * from public.minutes_spend order by day desc limit 31;
```

## Owner setup, in order

No Supabase CLI is needed.

1. **Database.** Dashboard → SQL Editor. Paste the whole migration file and run
   it once. Running it a second time fails and changes nothing.
2. **Testers.** Sign in to the app with each tester account first, then:

   ```sql
   insert into public.minutes_testers (user_id)
   select id from auth.users where email = 'TESTER EMAIL';
   ```

3. **Packs.** Create the two one-time products ($5 and $10) in Stripe and import
   them into RevenueCat. Then insert each one's product identifier exactly as
   RevenueCat shows it (for Stripe, a `price_…` or `prod_…` ID):

   ```sql
   insert into public.minutes_packs (product_id, seconds) values
     ('PRODUCT ID OF THE $5 PACK', 30000),    -- 500 minutes
     ('PRODUCT ID OF THE $10 PACK', 60000);   -- 1,000 minutes
   ```

   Do not attach these products to the `uttr_pro` entitlement.
4. **Secrets.** Dashboard → Edge Functions → Secrets:
   - `OPENAI_API_KEY`: a key from a project with a budget limit.
   - `REVENUECAT_WEBHOOK_AUTHORIZATION`: a long random value you make up.
   - `REVENUECAT_WEBHOOK_SIGNING_SECRET`: added in step 6.

   Never put any of these in the repository or an app. Supabase provides its own
   keys to the function; add none of those.
5. **Function.** Edge Functions → Deploy a new function → Via Editor. Name it
   exactly `minutes`. Replace `index.ts` with ours, add `handler.ts`,
   `purchases.ts`, `audio.ts`, `provider.ts` and `openai.ts` with their
   contents, and deploy. Do not add the test file. In the function's settings,
   turn JWT verification **off**: the function checks the token itself, and
   RevenueCat sends none.
6. **Webhook.** RevenueCat → Integrations → Webhooks → Add. URL:
   `…/functions/v1/minutes/purchases`. Authorization header: the exact value of
   `REVENUECAT_WEBHOOK_AUTHORIZATION`. Send both sandbox and production events. Turn on HMAC signing
   and copy the secret into `REVENUECAT_WEBHOOK_SIGNING_SECRET`.

## Check with curl

Before any app exists:

```bash
base=https://pnwgvugtffgluvkhgcaz.supabase.co/functions/v1/minutes
```

```bash
curl -i $base
```

answers 200 `{"available":false}`.

```bash
curl -i -X POST $base/trial
```

answers 401.

```bash
curl -i -X POST $base/purchases -d '{}'
```

answers 401. A 503 means the webhook secret is not set.

Then in RevenueCat, **Send test event**: it must be accepted (200). Make a sandbox
purchase of a pack with a tester account and check it arrived:

```sql
select * from public.minutes_ledger order by id desc limit 5;
```

No row, and `purchase of a product that is not a pack` in the function's logs,
means the ID in `minutes_packs` is wrong. Fix it and press **Retry** on the event.

## Paid, but no minutes

Two warnings in the function's logs mean a customer paid and got nothing:

- `purchase of a product that is not a pack`: the ID in `minutes_packs` is
  missing or wrong. Fix it, then press **Retry** on the event in RevenueCat.
- `purchase for no existing account`: none of the event's IDs is a user. The log
  holds no IDs. In RevenueCat, open the webhook's events, find the delivery at
  that time whose response is `unknown_user`, and note its `transaction_id`,
  `product_id` and `environment`. Find the customer there and in Supabase
  Authentication, then credit them in the SQL Editor:

  ```sql
  select public.minutes_apply_purchase(
    array[(select id from auth.users where email = 'CUSTOMER EMAIL')],
    'PRODUCTION', array['PRODUCT ID'], 'TRANSACTION ID', 1);
  ```

  It answers `applied`. Use the event's own transaction ID: it stops the same
  purchase being credited twice and lets a later refund take it back. If they
  deleted their account, refund the payment in Stripe instead.

## Going live

Until real payments work, anyone can "buy" with a Stripe test card, so keep
`access` at `testers`.

1. Finish live payments (#62) and create the live products. Update
   `minutes_packs` with their IDs.
2. Check that the webhook sends production events (if you make a new webhook,
   update the signing secret).
3. **Raise the spending limits.** The defaults are for testing. Reaching either
   one pauses paid dictation for every customer until the next UTC day or month.
   At about $0.0048 a minute with cleanup, $5 is some 1,000 minutes a day and
   $50 some 10,400 minutes a month, for everyone together. Set them above what
   customers could use of the minutes sold, and set the OpenAI budget to match.

   ```sql
   update public.minutes_settings
   set daily_cost_limit_usd = DAILY LIMIT, monthly_cost_limit_usd = MONTHLY LIMIT;
   ```

4. Switch both at once:

   ```sql
   update public.minutes_settings
   set purchase_environment = 'PRODUCTION', access = 'everyone';
   ```

Minutes bought with test cards are kept in their own column and cannot be spent
once `purchase_environment` is `PRODUCTION`. Trials already used stay used.

Before opening it to everyone, finish the list in #108: privacy policy and terms,
a 10-minute recording, Stripe Managed Payments, and an OpenAI budget.

## Moving to another provider

1. Write `supabase/functions/minutes/<name>.ts` like `openai.ts`, reading its own
   secret (for Meta Muse, say `META_API_KEY`).
2. Add it to `providers` in `index.ts`.
3. Add the secret, redeploy, then change `provider`, `transcription_model`,
   `cleanup_model` and the two cost estimates in `minutes_settings`.

## Tests

```bash
node --test supabase/functions/minutes/minutes.test.ts
```

covers the requests, the audio checks, OpenAI's request shapes and the webhook.

```bash
node --test supabase/tests/minutes-db.test.ts
```

starts a temporary Postgres (`initdb`, `pg_ctl` and `psql` must be installed and
working; CI runs it on Ubuntu), runs the migration with stand-ins for Supabase's roles and
`auth.users`, and removes it afterwards.

```bash
npm install --no-save --prefix /tmp/authjs @supabase/auth-js@2.121.0
```

```bash
AUTH_JS=/tmp/authjs node --test supabase/tests/minutes-tokens.test.ts
```

checks forged and expired tokens against the real `getClaims`.
