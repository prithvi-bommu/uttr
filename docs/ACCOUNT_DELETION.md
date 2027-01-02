# Account deletion and connected sign-ins

"Delete Account…" in Settings → Subscription calls the Supabase Edge Function in
`supabase/functions/delete-account/`. Until the function is deployed, the button
reports that the account could not be deleted and changes nothing.

## What the function does

1. Accepts `POST` only, and identifies the user from the access token alone. It
   reads no body and no query.
2. Asks RevenueCat for that user's subscriptions. A subscription that will renew
   blocks deletion, as does one with a billing problem or a paused one that will
   resume. A cancelled one still in its paid period does not. If the answer
   cannot be read, nothing is deleted. Sandbox and live count the same.
3. Deletes the Supabase user. Asking again answers "deleted".

RevenueCat and Stripe keep their purchase records. Uttr does not delete them.
Apple's sign-in grant is not revoked either; a customer can remove Uttr under
their Apple Account's "Sign in with Apple" settings.

## Owner setup, in order

No Supabase CLI is needed.

1. **Secret.** Dashboard → Edge Functions → Secrets. Add
   `REVENUECAT_PUBLIC_KEY` with the *public* Web Billing key that the app uses,
   from `Uttr/Resources/PricingConfig.json` (`strp_…`, the live one). Never a secret
   key. Supabase provides its own keys to the function; add none of those.
2. **Function.** Edge Functions → Deploy a new function → Via Editor. Name it
   exactly `delete-account`. Replace `index.ts` with ours, add files named
   `handler.ts` and `decision.ts` with their contents, and deploy. Do not add
   the test file.
3. **JWT verification.** In the function's settings, turn JWT verification
   **off** (the switch may be labelled "Verify JWT with legacy secret"). The
   function checks the token itself with Supabase Auth, and the platform check
   does not support the current signing keys.
4. **Manual linking.** In the Authentication sign-in settings, turn on "Allow
   manual linking". `uttr://auth-callback` is already an allowed redirect URL.
5. **Customer portal (optional).** Put the Stripe customer portal login link in
   `customerPortalLink` in `PricingConfig.json`. RevenueCat's own management
   link is used first when it sends one.

## Test before merging

- `curl -i -X POST https://pnwgvugtffgluvkhgcaz.supabase.co/functions/v1/delete-account`
  answers 401.
- With an **active sandbox subscription**, deletion is refused with "cancel
  first". This matters most: if the account is deleted instead, the key in step 1
  is not seeing sandbox purchases.
- After cancelling, the app warns that Pro ends now, and deletion succeeds.
- With an account that never bought anything, deletion succeeds. (RevenueCat's
  lookup creates an empty customer record if there was none.)
- Connect the other sign-in; the account and Pro stay the same. Try connecting
  one that already has its own Uttr account: it is refused.

## Going live (#62)

Change `REVENUECAT_PUBLIC_KEY` to the live public key, the one in
`PricingConfig.json`, before anyone can pay.

## Tests

`node --experimental-strip-types --test supabase/functions/delete-account/delete-account.test.ts`
covers the decision and request handling. `index.ts` only connects them to
Supabase and RevenueCat, and runs only when deployed.
