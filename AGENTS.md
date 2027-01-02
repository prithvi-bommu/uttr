# AGENTS.md

Conventions for any AI agent or contributor working in this repository.

## Creating GitHub Issues

Issues in this repo follow a parent/child hierarchy. Follow these rules exactly.

### Before creating any issue

1. **Draft the title and body first and get explicit confirmation.** Never create an issue without showing the draft.
2. **Ask whether it is a parent task or a child task.** Never assume.
3. **If it is a child task, ask which parent issue number it belongs to.**

### Titles

- Parent issues: a plain descriptive title.
- Child issues: prefix the title with the parent issue number in brackets.
  ```
  [#22] Add local LLM option for text post-processing to eliminate API latency
  ```

### Labels

Every issue gets `parent` or `child`, plus any topical labels that apply. Topical labels are not mutually exclusive with the hierarchy labels.

| Label | Purpose |
| --- | --- |
| `parent` | Parent/epic issue |
| `child` | Sub-issue of a parent task |
| `ux` | User experience improvements |
| `payments` | Payment gateway / monetization work |
| `performance` | Performance improvements — latency, speed, resource usage |

Create a new topical label only when the repository owner asks for one.

### Linking a child to its parent

Creating the issue with a `[#N]` prefix and a `child` label is not enough — also register it as a GitHub sub-issue so the parent shows the nested checklist:

```bash
gh api repos/prithvi-bommu/uttr/issues/<PARENT>/sub_issues --method POST -F sub_issue_id="$(gh api repos/prithvi-bommu/uttr/issues/<CHILD> --jq '.id')"
```

The endpoint requires the numeric `.id`, not the GraphQL `node_id`. Passing `node_id` returns a 422.

Note that GitHub's issue list is flat — sub-issues still appear alongside their parents. The `[#N]` title prefix and the `parent`/`child` labels are what make the hierarchy readable in that list, which is why both are required.

### Body structure

Create issues with `gh issue create --repo prithvi-bommu/uttr`, using a heredoc for the body. Typical sections:

- `## Summary` — what and why, in a couple of sentences.
- `## Current Behavior` / `## Problem` — for bugs and improvements.
- `## Requirements` or `## Areas to Investigate` — a `- [ ]` checklist so items can be added and reordered as priorities shift.
- `## Success Criteria` — how we know it is done, where measurable.
- `## Open Questions` — unresolved decisions, rather than guessing at them.

## Payment gateway (Issues #27, #51)

Uttr gates premium features behind a RevenueCat **Web Billing** subscription.
Uttr is distributed as a Developer ID DMG, not through the Mac App Store, so
StoreKit in-app purchase is unavailable — checkout happens in the browser. Pro
belongs to an account: the customer signs in with Apple or Google (Supabase),
and the account ID is their RevenueCat App User ID (ADR-014).

Entitlement plumbing lives in the shared
[entitlement-kit-swift](https://github.com/prithvi-bommu/entitlement-kit-swift)
package (pinned to `0.4.0`). Business logic depends on the `PaymentGateway`
protocol, not on RevenueCat or EntitlementKit directly.

### Free vs premium features

| Free (always available) | Premium (Uttr Pro) |
| --- | --- |
| Hold-to-talk dictation | AI Content mode (⌥A hotkey) |
| On-device transcription (WhisperKit, System Speech) | Cloud transcription (OpenAI / Gemini / Meta Muse) |
| Local polish (rule-based, offline) | |

### Subscription plans

Three plans configured in RevenueCat and `PricingConfig.json`, all
auto-renewable: **Weekly**, **Monthly** and **Annual**. There is no free trial
(`trialDurationDays` is 0): with the Stripe integration RevenueCat still offered
one to an account that had already subscribed.

`weeklyProductID` / `monthlyProductID` / `annualProductID` hold the **Stripe
price IDs** (`price_…`), because that is the product identifier RevenueCat Web
Billing reports for an active entitlement. Plain names like `weekly` never
match, and the mapper then shows every plan as Monthly. Read them from the
RevenueCat offering's packages (the store product under each `$rc_…`
package). Production uses different (live) Stripe price IDs, so update them
together with the production key (#62).

Uttr does not sell a lifetime plan — deliberately. `SubscriptionStatus` still
carries a `.lifetime` case with no associated plan, kept as the fallback for
an active entitlement RevenueCat reports with no expiration date (e.g. a
dashboard-granted comp), independent of the sellable plan catalog above.

The entitlement identifier is **`uttr_pro`** and must match the RevenueCat
dashboard exactly.

### Key files

| File | Purpose |
| --- | --- |
| `Uttr/Domain/Subscription.swift` | `SubscriptionStatus`, `SubscriptionPlan`, value types |
| `Uttr/Domain/PaymentGateway.swift` | Provider-agnostic protocol |
| `Uttr/Domain/AccountService.swift` | Account protocol and state; views and billing never import Supabase |
| `Uttr/Services/SupabaseAccountService.swift` | Supabase Auth adapter (only file importing `Auth`, besides its tests) |
| `Uttr/Services/WebAuthenticator.swift` | The system sign-in sheet |
| `Uttr/Services/BillingClient.swift` | The billing calls the gateway makes, so tests can fake them |
| `Uttr/Domain/PricingConfig.swift` | Config model + bundle loader |
| `Uttr/Resources/PricingConfig.json` | API key, product IDs, entitlement ID, web billing config |
| `Uttr/Services/EntitlementKitPaymentGateway.swift` | EntitlementKit adapter (only file importing RevenueCat) |
| `Uttr/Services/SubscriptionStatusMapper.swift` | `EntitlementStatus` → `SubscriptionStatus` |
| `Uttr/App/AppDelegate.swift` | Routes checkout-return and redemption URLs, shows the result |
| `Uttr/Features/Paywall/PurchaseFeedback.swift` | Alert text for each redemption outcome |
| `Uttr/Features/Paywall/UttrPaywallView.swift` | Plan picker that hands off to the browser |
| `Uttr/Features/Paywall/PaywallModel.swift` | Sign-in before checkout |
| `Uttr/Features/Account/` | Sign-in buttons and the Settings account actions |
| `Uttr/Features/Settings/SubscriptionSettingsView.swift` | Subscription management tab |

### Accounts

- Sign-in is needed only to buy or restore. Dictation must work the same signed
  out or offline.
- The account ID is the lowercased Supabase user UUID. Never use an email or a
  provider ID as the App User ID.
- `supabase-swift` is Auth only, on 2.x. The URL and publishable key in
  `SupabaseProject` are public. A secret or `service_role` key must never be in
  the app or the repository.
- Do not log tokens, codes, emails or callback URLs. The SDK is given no logger.
- `uttr://auth-callback` is received by the sign-in sheet itself. If one reaches
  `AppDelegate`, it is ignored.
- Billing follows the account (`syncAccount()`): signing in logs RevenueCat in
  with the account ID, signing out logs it out.
- "Connect another sign-in" links an identity to the signed-in user. It must
  never change the account ID or merge two accounts.
- Deletion goes through the `delete-account` Edge Function, which takes the user
  from the access token only and refuses while a subscription will renew. See
  `docs/ACCOUNT_DELETION.md`. After changing `supabase/functions/`, redeploy;
  merging does not.

### Purchase flow

1. The paywall asks for sign-in if needed, then `purchase(_:)` opens the
   account's Web Purchase Link, `…/<token>/<accountID>?package_id=…`.
2. `purchase(_:)` returns `.pending`. **Opening checkout is never a grant.**
3. The customer pays. The success page redirects to `uttr://purchase-complete`.
   Uttr refreshes the subscription, retrying for about 20 seconds because
   RevenueCat can show it late. A return with no `redeem_url` is normal.
4. If `redeem_url` is present it is redeemed, and redemption links opened from
   an email still work. `PurchaseReturnLink` only accepts `redeem_url` on our
   `callbackScheme`.
5. macOS routes `uttr://…` and `rc-889e05dd40://…` to
   `AppDelegate.application(_:open:)`, which forwards to `handleCallbackURL(_:)`
   and shows the result with `PurchaseFeedback` (an alert; a menu-bar app is
   otherwise silent). The `rc-` scheme is generated by the RevenueCat dashboard
   and must stay identical in `callbackScheme` (`PricingConfig.json`) and
   `CFBundleURLSchemes` (`Uttr/Resources/Info.plist`) — if the two ever disagree,
   every redemption is dropped with no error.

**Dashboard requirement:** in RevenueCat, set the Web Purchase Link's success
behavior to **Redirect to a custom success page** with the URL
`uttr://purchase-complete`, and keep Redemption Links enabled (that is what
makes RevenueCat append `redeem_url`). Do this for the sandbox link and again
for the production link. Without the redirect, customers fall back to the
emailed link. RevenueCat documents redemption for mobile apps and says links
fail "on a desktop browser"; for a Mac app the browser and app share the
machine and this works in practice, so re-verify it in sandbox whenever the
RevenueCat SDK or dashboard flow changes.

`.onOpenURL` is **not** used: the root scene is a `MenuBarExtra` and the app is
`LSUIElement`, so SwiftUI URL delivery is unreliable. Always route through
`AppDelegate`.

### Feature gating architecture

Premium features are blocked at four independent levels:

1. **Settings UI** — `AIContentSettingsView` and `TranscriptionSettingsView` show a
   locked premium banner instead of the enable toggle.
2. **Hotkey dispatch** — `AppEnvironment.handleHotkeyEvent(.aiHotkeyDown)`
   checks `hasPremiumAccess` before processing.
3. **Provider closures** — `aiProvider` and the
   coordinator's `cloudTranscriberProvider` return `nil` without premium access.
4. **Menu bar** — shows "✦ Upgrade to Uttr Pro…" for free-tier users.

The deepest gate (provider closures) is authoritative.

### Building and testing

The RevenueCat project contains more than one app, each with its own public SDK
key. They are not interchangeable — an entitlement only resolves against the app
its products are attached to.

| Key | RevenueCat app | What it exercises |
| --- | --- | --- |
| `test_…` | Test Store | Fake-purchase simulator. **No Web Billing, no redemption links.** Force-closes the app in Release builds. |
| `strp_sb_…` | Uttr Pro (Stripe) | Stripe **sandbox** — real checkout and redemption flow using test payment methods. |
| `strp_…` without `sb` | Uttr Pro (Stripe) | **Real payments.** Current value, and the only one a published build may have. |

The `uttr_pro` products (`weekly`, `monthly`, `annual`) are attached to **Uttr
Pro (Stripe)**. The live products are in the offering `live`; `default` keeps the
sandbox ones, and the iPhone's. To test with test cards, put the sandbox values
back in `PricingConfig.json` in a local Debug build (they are in its git history
before the switch to live) and never commit them.

`packageIDsByPlanID` holds RevenueCat package **identifiers** (`$rc_weekly`,
`$rc_monthly`, `$rc_annual`), not object IDs (`pkg…`). With the identifier, a Web
Purchase Link opens that plan's checkout. An object ID is ignored and the
customer has to pick a plan again (checked in the sandbox on 2026-12-31). After
changing plans, open each link and check that it skips the plan list.

`Scripts/verify-release-pricing-key.sh` blocks a release DMG when the config
holds a `test_` key, any sandbox key (`_sb_`), a sandbox Web Purchase Link
(`pay.rev.cat/sandbox/`), or an empty `webPurchaseLink` / `customerPortalLink`.

### Known limitations

- **Accounts are never merged.** Apple's Hide My Email gives a different
  address, so it can make a second account. "Connect another sign-in" only works
  before the other sign-in has an account of its own. There is no disconnect.
- **Deletion keeps purchase records.** RevenueCat and Stripe keep theirs, and
  Apple's sign-in grant is not revoked.
- **Prices ship with the build.** Web Billing products do not expose StoreKit
  localized pricing, so `displayPrices` in `PricingConfig.json` is the source.
  A price change requires an app update.
- **Unlimited devices.** EntitlementKit deliberately enforces no device cap.
- **Offline cache trust** — `com.uttr.cachedEntitlementStatus` is plain
  `UserDefaults` and user-editable. It supports offline availability, not
  tamper-proof entitlement storage; RevenueCat is authoritative when reachable.
  The StoreKit-era `com.uttr.cachedSubscriptionStatus` key is abandoned rather
  than reused: it stores a different JSON shape, and decoding it as an
  `EntitlementStatus` would silently downgrade an offline subscriber to `.free`.

## Prepaid minutes (#108)

Minutes are a fourth option beside the subscriptions: dictation through Uttr's
own provider account. The provider key lives only in Supabase, never in an app.

- The server is `supabase/functions/minutes/` and the `minutes_…` tables and
  functions in `supabase/migrations/`. Read `docs/PREPAID_MINUTES.md` first.
- Only the server changes a balance, through the SQL functions, which lock the
  account's row. Apps never read the tables.
- Never log or store audio, text, tokens or emails.
- Keep `purchase_environment` at `PRODUCTION` while `access` is `everyone`: test
  cards are free.
- A change to the deployed migration is a new migration file, and merging
  deploys nothing.

## Prepaid minutes in the apps (#110)

The server contract is `docs/PREPAID_MINUTES.md`.

- `Shared/Services/MinutesClient.swift` and `MinutesTranscriber.swift` are for
  both apps. No Supabase or AppKit there: the access token comes from an
  injected closure, which must throw once its account is no longer signed in.
- A token comes from `AccessTokenProviding.accessToken(for:)`, which names the
  account. Never store or log it. It is separate from `AccountService`, so the
  iPhone app's fakes need not provide it.
- Nothing about minutes is shown unless `GET /minutes` has just said
  `available` (`MinutesModel.isOffered`). The one exception: someone who already
  chose minutes keeps the setting, to be able to change it back.
- `MinutesModel` keeps balances by account ID and drops late answers. Keep both.
- A pack is not a subscription: `purchasePack(_:)` has no "already subscribed"
  shortcut, and success is the paid balance going up, never the return link.
- Minutes need no Uttr Pro; own-key cloud still does (`CloudRoute`). AI Content
  never uses minutes. The app never asks the server to tidy the text; the
  server still can, for older versions.
- Providers are often slow. `PendingPacks` keeps each pack until the balance
  rises or a day passes, and every fresh balance goes through it. Never drop
  one because something else happened.
- Alerts only for what the user must fix (`MinutesModel.AlertCause`), once
  until it is fixed; everything else is a menu line. Any alert about minutes or
  purchases goes through `QuietMoment`, never over a dictation.
- On the Mac the audio is sent while the user speaks (`MinutesLiveUpload`), then
  transcribed once. Anything that fails falls back to an upload with the **same
  request ID**: that is what prevents a double charge. A refusal or a timeout is
  not retried.
- A recording is only sent in pieces when the known balance covers all of it.
- Unit tests get `MinutesModel.offline` or `FakeMinutesServer`. The test host
  never starts the app's services or reads the real settings or sign-in
  (`AppEnvironment.isUnitTesting`). `UttrUITests` launch the real app: do not run
  them on a machine with a real sign-in.

## Shared code

`Shared/` is compiled into the Mac app, the iPhone app and its keyboard. Keep it
free of AppKit, UIKit, WhisperKit and anything a keyboard extension may not use.
Mac-only code belongs in `Uttr/`.

iPhone-only code goes in `UttrMobile/`.

Do not disturb Mac users with updates they do not need. A merge publishes a Mac
beta only when it changes `Uttr/` or `Uttr.xcodeproj/` (`paths` in
`.github/workflows/release.yml`). Changes to `Shared/` wait for the next Mac
change. If Mac users need one now, run the Release workflow by hand on `main`.
Keep iPhone work and Mac work in separate pull requests.

The iPhone app and keyboard have their own project, `UttrMobile/UttrMobile.xcodeproj`,
so their build settings never touch the Mac app. API keys go only in the Keychain
(`KeychainStore`), never in settings, files or logs.

The iPhone app, but not its keyboard, compiles `AccountService.swift`,
`SupabaseAccountService.swift` and `OnceContinuation.swift` straight from
`Uttr/`, so both apps sign in to the same account. Keep those three free of
AppKit. They are not in `Shared/` because the keyboard compiles all of that and
must not link the sign-in library. Each app has its own `WebAuthenticator.swift`.

## Commits and pull requests

Do not add "Generated with" attribution, co-author trailers, or tool branding to commits, pull requests, or code.
