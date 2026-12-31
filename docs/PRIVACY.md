# Privacy

By default Uttr turns speech into text on your Mac, and neither the audio nor the text leaves it. Cloud features are off until you turn them on.

## What stays on your Mac

- Audio, when you use an on-device engine (WhisperKit or System Speech). Uttr never writes audio to disk and does not keep it after transcribing.
- Settings and your provider API keys, in `~/Library/Application Support/Uttr/`. A key is sent only to its own provider, or to the custom endpoint you enter it for.
- Operational logs. They contain no audio or transcript text.

## What leaves your Mac if you turn it on

These use your own API key. The provider's own privacy terms decide how long it keeps what it receives.

| Feature | What is sent | To |
| --- | --- | --- |
| Cloud transcription | **The audio of your dictation.** With "Transcribe while you speak" on (OpenAI), it is sent while you are speaking | The provider you choose: OpenAI, Google (Gemini) or Meta |
| AI Cleanup | The transcript text, never audio | The provider you choose: OpenAI, Anthropic or Google (Gemini) |
| AI Content | The text of your spoken request, never audio | The provider, custom endpoint or local command you choose |

Uttr adds no clipboard contents, file paths, names of other apps or device identifiers to these requests. Like any internet request, they show the provider your IP address.

## Other connections

- Uttr checks GitHub for app updates.
- WhisperKit downloads its speech model the first time it is needed.
- Uttr contacts RevenueCat to check for a subscription, and Supabase if you sign in.

## What Uttr does not collect

Uttr has no analytics, usage statistics or crash reporting, and keeps no history of your dictation.

## Accounts and subscriptions

Dictation needs no account. On the Mac, signing in is only for buying or restoring Uttr Pro. On iPhone it is optional, and shares Uttr Pro with your Mac.

| Service | Stores | When |
| --- | --- | --- |
| Supabase | Account ID, email address, sign-in method, and any name or picture Apple or Google sends | When you sign in |
| RevenueCat | Subscription and purchase dates under the account ID, or on iPhone under a random ID if you are not signed in. For Mac purchases, also the email entered at checkout | When the app checks for Uttr Pro, and when you buy or restore |
| Stripe | Payment details | At checkout on the Mac, in your browser |
| Apple | Payment details | When you buy on iPhone |

The sign-in session is kept in the Keychain of your Mac or iPhone. The iPhone keyboard never reads it. Uttr does not log tokens, sign-in codes, email addresses or callback URLs.

### Deleting your account

Settings → Subscription → Delete Account on the Mac, or Settings → Account → Delete account on iPhone, removes the Supabase account: the account ID, email address, sign-in methods, and any name or picture. It cannot be undone. A subscription that will renew has to be cancelled first; deleting during the rest of a cancelled plan ends Uttr Pro at once.

RevenueCat, Stripe and Apple keep their records of your purchases; deleting your account does not remove them.
