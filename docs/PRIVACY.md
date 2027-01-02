# Privacy

By default Uttr turns speech into text on your Mac, and neither the audio nor the text leaves it. Cloud features are off until you turn them on. Starting a free trial of Uttr minutes, or buying minutes, turns on cloud transcription through Uttr's server.

## What stays on your Mac

- Audio, when you use an on-device engine (WhisperKit or System Speech). Uttr never writes audio to disk and does not keep it after transcribing.
- Settings and your provider API keys, in `~/Library/Application Support/Uttr/`. A key is sent only to its own provider, or to the custom endpoint you enter it for.
- Operational logs. They contain no audio or transcript text.

## What leaves your Mac if you turn it on

These use your own API key. The provider's own privacy terms decide how long it keeps what it receives.

| Feature | What is sent | To |
| --- | --- | --- |
| Cloud transcription | **The audio of your dictation.** With "Transcribe while you speak" on (OpenAI), it is sent while you are speaking | The provider you choose: OpenAI, Google (Gemini) or Meta |
| AI Cleanup, only in older versions of Uttr that have it | The transcript text, never audio | The provider you choose: OpenAI, Anthropic or Google (Gemini) |
| AI Content | The text of your spoken request, never audio | The provider, custom endpoint or local command you choose |

Uttr adds no clipboard contents, file paths, names of other apps or device identifiers to these requests. Like any internet request, they show the provider your IP address.

## Uttr minutes

With Uttr minutes, a free trial or a pack you buy, you dictate without your own API key. **Each recording goes to Uttr's server, which sends it to OpenAI** under Uttr's own account.

Uttr for Mac sends the audio to Uttr's server while you speak, so the text is ready sooner. It goes on to OpenAI only when you finish. If you cancel, the server throws away what it received.

| What is sent | To | Why |
| --- | --- | --- |
| The audio of your dictation, with your sign-in token | Uttr's server, hosted by Supabase | To check your balance and pass the recording on |
| The audio | OpenAI | To turn it into text |
| The transcript text, only in older versions of Uttr with "Tidy up the text" on | OpenAI | To tidy punctuation and filler words |

Uttr's server does not store or log your audio or text. It does not send OpenAI your name, email address or account ID. It keeps this under your account ID:

- your balance, purchases, refunds and free trial
- for each recording: its time and length, the provider and model used, and what it cost us

OpenAI says it does not use data sent this way to train its models, and that it may keep text sent for cleanup for up to 30 days to check for abuse, or longer if the law requires it. See [OpenAI's data controls](https://developers.openai.com/api/docs/guides/your-data).

To stop using minutes, choose another engine in Settings → Transcription.

### Free trial

To give each person one free trial, we keep a code made from your Apple or Google sign-in, and the date. We keep it even if you delete your account, so that deleting and signing up again does not give another trial. The code does not contain your name or email address, and we do not use it for anything else.

## Other connections

- Uttr checks GitHub for app updates.
- WhisperKit downloads its speech model the first time it is needed.
- Uttr contacts RevenueCat to check for a subscription, and Supabase if you sign in, including to check your minutes.

## What Uttr does not collect

Uttr has no analytics or crash reporting, and keeps no history of what you dictate. The only usage it records is the list under [Uttr minutes](#uttr-minutes), and only if you use them.

## Accounts and subscriptions

Dictation needs no account. On the Mac, signing in is only for Uttr Pro and Uttr minutes. On iPhone it is optional and unlocks nothing yet.

| Service | Stores | When |
| --- | --- | --- |
| Supabase | Account ID, email address, sign-in method, and any name or picture Apple or Google sends | When you sign in |
| Supabase | Your minutes, as listed under [Uttr minutes](#uttr-minutes) | When you start a trial, buy or use minutes |
| RevenueCat | Subscription and minute purchases with their dates, under the account ID, and the email entered at checkout | When you buy or restore |
| Stripe | Payment details | At checkout, in your browser |

The sign-in session is kept in the Keychain of your Mac or iPhone. The iPhone keyboard never reads it. Uttr does not log tokens, sign-in codes, email addresses or callback URLs.

### Deleting your account

Settings → Subscription → Delete Account on the Mac, or Settings → Account → Delete account on iPhone, removes the Supabase account: the account ID, email address, sign-in methods, and any name or picture. It cannot be undone. A subscription that will renew has to be cancelled first; deleting during the rest of a cancelled plan ends Uttr Pro at once.

It also removes your minutes, including any you have not used, and the record of your purchases and recordings on Uttr's server. Only the [free trial](#free-trial) code and its date stay.

RevenueCat and Stripe keep their records of your purchases; deleting your account does not remove them.
