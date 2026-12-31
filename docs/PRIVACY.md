# Privacy

## What stays on your Mac

- All microphone audio: captured, processed, and discarded locally
- Transcription processing: runs entirely on-device using Apple Speech or WhisperKit
- Configuration and settings: stored locally in `~/Library/Application Support/Uttr/`
- Operational logs: local only, contain no transcript content or audio

## What can leave your Mac (opt-in only)

When text polish is enabled by the user:

- **Final transcript text only** is sent to the selected provider (OpenAI or Anthropic)
- The request contains the transcript string and the configured model identifier
- No audio, device identifiers, clipboard contents, focused-app names, file paths, or metadata are included

## What is never collected

- Analytics or telemetry
- Device identifiers
- Usage statistics
- Crash reports
- Transcript history
- Audio recordings

## Accounts and subscriptions

Dictation needs no account. Signing in is only for buying or restoring Uttr Pro.

| Service | Stores | When |
| --- | --- | --- |
| Supabase | Account ID, email address, sign-in method, and any name or picture Apple or Google sends | When you sign in |
| RevenueCat | Subscription and purchase dates under the account ID, and the email entered at checkout | When you buy or restore |
| Stripe | Payment details | At checkout, in your browser |

The sign-in session is kept in your Mac's Keychain. Uttr does not log tokens, sign-in codes, email addresses or callback URLs.

### Deleting your account

Settings → Subscription → Delete Account removes the Supabase account: the account ID, email address, sign-in methods, and any name or picture. It cannot be undone. A subscription that will renew has to be cancelled first; deleting during the rest of a cancelled plan ends Uttr Pro at once.

RevenueCat and Stripe keep their records of your purchases; deleting your account does not remove them.
