# Changelog

All notable changes to Uttr will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Removed

- AI Cleanup on the Mac, and with it the Cleanup tab. On-device cleanup stays and is now in Settings → Transcription. An API key entered only for AI Cleanup moves to API Keys.

### Fixed

- Choosing a plan opens that plan's checkout. Before, the browser asked you to choose the plan again.

### Changed

- With Uttr minutes, the audio is sent while you speak, so the text appears sooner after you let go. It uses the same number of minutes

### Added

- The API Keys tab says when a saved key isn't used for dictation: either Uttr Pro is needed, or Transcription is set to something else
- Uttr shows in the Dock. Clicking the icon opens Settings, and Settings → General can hide it
- Settings → Subscription shows which sign-ins are connected and can connect the other one (Apple or Google) to the same account
- Delete Account: removes your Uttr account after you cancel any renewing subscription. RevenueCat and Stripe keep their purchase records
- Manage Subscription opens the billing provider's page when there is one, and otherwise says how to cancel

### Changed

- New app icon: the word "uttr" with its two t's drawn as microphones. It replaces a symbol Apple does not allow in app icons.
- Uttr Pro now belongs to an account, so it works on your other Macs: buying or restoring asks you to sign in with Apple or Google in the browser. Dictation needs no account. Signing out returns that Mac to Free. Test purchases made before accounts are not carried over.
- Plans no longer offer a 3-day free trial.
- "Open Subscription Portal" is replaced by Restore Purchase in Settings → Subscription, and the Privacy screen says what is stored and where.

- The app no longer turns off macOS library validation: it loads only libraries signed by Apple or by the same developer.
- First-run setup explains itself: it shows "Step X of Y", has a screen to choose the shortcut and hold or tap-to-toggle, and a "Try it now" text box where you dictate and see the words arrive. The last screen says "You're All Set" only when all three permissions are granted; otherwise it lists what is missing with a Fix button for each. It resumes where it left off after macOS restarts Uttr. When a new Input Monitoring grant needs a restart, setup says so and offers Quit & Reopen Uttr.
- If a finished setup loses a permission (for example after an update), Uttr asks you to re-allow only what is missing instead of showing Welcome again.
- Setup and permission text no longer say audio stays on your Mac when cloud transcription is on; it names the provider the audio is sent to.

### Added

- Live (streaming) transcription for OpenAI: audio streams over OpenAI's Realtime API (`gpt-live-transcribe`) while you hold the key, so the transcript is ready sooner after release. On by default with a "Transcribe while you speak" toggle in Transcription → Cloud; if streaming fails or is blocked, Uttr uploads the recording instead, then falls back to on-device WhisperKit

### Changed

- Published builds are now signed with Developer ID and notarized by Apple: no more Gatekeeper workaround on a new Mac, and permissions stay granted when switching between published and local release builds. Updating from build 43 or earlier asks for the permissions one last time.
- Settings reorganized so each tab has one job: **Transcription** (engine, cloud provider and model, offline model), **Cleanup** (on-device rules plus AI Cleanup, replacing "Local Cleanup"), **AI Content**, and a new **API Keys** tab where each provider's key is entered once and shared by every feature. Existing keys move there automatically. Timeouts and the cleanup wait sit in collapsed Advanced sections.
- AI Content has a dedicated OpenAI option using the shared key; an existing "HTTP endpoint" pointed at api.openai.com migrates to it. Custom endpoints keep their own key.

### Added

- "Skip for cloud transcripts" (AI Cleanup, on by default): cloud transcription already returns punctuated text, so AI Cleanup now runs only on on-device transcripts (including cloud fallbacks), saving about a second per cloud dictation

- The transcribing and pasting indicator is now three layered colour waves that show which engine is working: cool blue/violet/teal for cloud transcription, warm orange/pink/amber for on-device (WhisperKit and System Speech), and white until the engine reports. It replaces the spinner and label; Reduce Motion shows a still frame. While you speak, a small red face with an opening mouth shows a red wave coming out of it that swells with your voice; releasing the key splits it into the three colour waves (about 0.6 s). The waves are wavier and the pill is more transparent. Settings → General has a Preview button that plays the whole thing

- Checkout returns straight to Uttr: the RevenueCat success page redirects to `uttr://purchase-complete` with the redemption link attached, so Uttr Pro activates without opening the email (requires the dashboard redirect setting; the emailed link still works)
- Uttr now confirms the result of a purchase or redemption link with an alert instead of staying silent

- Cloud transcription engine (Uttr Pro): OpenAI (`gpt-transcribe`), Gemini (`generateContent` with inline audio) and Meta Muse Voice Transcribe, each with its own API key, model and Test Key; falls back to on-device WhisperKit when a request fails or Pro/key is missing
- Gemini as a third AI Cleanup (cloud text polish) provider
- Model dropdowns for cloud transcription and AI Cleanup: known-good suggestions plus the provider's live model list (fetched with your key), with "Custom…" for any other model ID; timeouts are now steppers instead of plain-looking number fields
- Toggle recording mode (Settings → General → Recording): tap the shortcut to start, tap again to stop; Escape cancels
- Maximum recording length raised from 2 to 10 minutes; cloud requests over 5 minutes are split at pauses and transcribed in parallel, and WhisperKit splits audio over 30 s at pauses (VAD) instead of fixed windows
- AI Cleanup settings moved into the Transcription tab next to the engine choice; the old Text Polish tab is now Local Cleanup

- macOS 26 System Speech engine backed by `SpeechAnalyzer`/`SpeechTranscriber`, including on-device asset preparation and automatic WhisperKit fallback on older systems
- Working OpenAI and Anthropic cloud transcript polishers, wired after optional local cleanup with fail-open behavior
- Unit coverage for cloud provider requests/parsing, pipeline ordering, and the System Speech adapter
- Sparkle auto-update framework (v2.9.5) for over-the-air updates via EdDSA-signed appcast published to GitHub Pages (ADR-011)
- "Check for Updates…" menu bar item with `NSApplication.activate` to ensure the update dialog is visible on `LSUIElement` apps
- Settings → General → Updates section: toggle for automatic checks, Check Now button, last-checked date, and permission-loss warning for ad-hoc-signed builds
- `UpdaterServicing` protocol with `SparkleUpdaterService` (production, `#if canImport(Sparkle)` guarded) and `MockUpdaterService` (test double)
- Release workflow: monotonic build number via `github.run_number`, inside-out Sparkle framework signing, DMG EdDSA signing, appcast generation, and GitHub Pages deployment
- 6 new unit tests for `UpdaterService` (248 total, 0 failures)

### Fixed

- First-run setup no longer drops behind other windows after the microphone prompt: while setup is open Uttr acts as a normal app (Dock icon, ⌘-Tab) and re-focuses the window after each prompt; it also comes back once a permission is granted in System Settings
- The hotkey now starts working as soon as Input Monitoring is granted, without restarting Uttr: the key listener retries every 2 s while the permission is missing (on macOS 27.3, granting Override System Protections includes Input Monitoring)
- macOS 27.3+: the paste permission step explains System & App Protection Override (add Uttr with +, choose Override System Protections), since the old Accessibility prompt no longer appears

- Switching the transcription engine (e.g. WhisperKit ↔ Cloud) no longer reloads the already-loaded speech model; the reload took up to 34 s and stalled the next dictation
- AI Cleanup is now actually applied: the wait for it defaults to 1500 ms (was 250 ms, shorter than any cloud response) and can go up to 5 s; configs on the old default move to the new one

- WhisperKit models are stored in `~/Library/Application Support/Uttr/Models` instead of WhisperKit's default `~/Documents/huggingface`. Reading `~/Documents` needs a macOS privacy grant that each new build had to get again; while it was denied the model failed to load and every dictation ended in "Transcription engine is not ready". Existing models are downloaded once more into the new folder

- Shortcut rebinding: `EventTapHotkeyService` parked its serial queue's thread inside `CFRunLoopRun()`, so `beginCapture`/`updateHotkey`/`cancelCapture` (dispatched with `queue.async`) never executed — Change Shortcut could never capture or apply a new combination. Decision logic is now a pure, lock-protected `HotkeyEventProcessor` mutated synchronously (ADR-008)
- Shortcut capture: rejected attempts (modifier-less key, reserved shortcut) now exit capture mode — previously `isCapturing` stayed set, leaving the tap swallowing all keyboard input
- Shortcut capture: the combination is sampled at key-down instead of key-up, so releasing the modifiers before the main key no longer falsely rejects the capture
- Reserved-shortcut table: Cmd-Shift-Space used Cmd-Option modifier bits (0x180000) instead of Cmd-Shift (0x120000)

### Added

- Bare 🌐/Fn (Globe) key supported as a hold-to-talk hotkey (ADR-008, owner-directed spec §0 amendment): detected via `flagsChanged`/`.maskSecondaryFn`, capturable in Change Shortcut, valid in settings with no modifiers. Requires System Settings → Keyboard → "Press 🌐 key to" set to "Do Nothing"; Fn+key combinations remain unsupported. Settings/README updated
- 19 `HotkeyEventProcessor` unit tests: hold-to-talk matching, repeat suppression, Escape, rebinding effect, capture happy/reject/reserved/stale paths, release-order tolerance, bare-Fn capture and hold-to-talk, and ADR-008 validation rules

### Added

- M4: Real cross-application paste — `PasteService` implements the exact spec sequence: snapshot plain-text clipboard → write transcript to `NSPasteboard.general` → 50 ms propagation wait → synthetic Command-V via CoreGraphics (`CGEvent`, key code 9, Command flag) → 400 ms wait → race-safe restore
- M4: `ClipboardRestoreService` — plain-text-only clipboard snapshot/restore; restores the prior clipboard if and only if the pasteboard change count still equals the value from Uttr's own write; never restores non-text content and never overwrites another app's newer clipboard
- M4: `Pasteboarding` and `KeyboardPosting` seams with `MockPasteboard`/`MockKeyboardPoster` test doubles — unit tests never touch the real clipboard or post real keyboard events
- M4: Paste failure UX — if Command-V posting fails, the transcript stays on the clipboard and the menu bar shows `Text copied — paste with Command-V.`
- M4: Programmatic permission requests — `Request Access` buttons in Onboarding and Permissions settings now trigger the system prompts for Microphone (`AVCaptureDevice.requestAccess`), Input Monitoring (`CGRequestListenEventAccess`), and Accessibility (`AXIsProcessTrustedWithOptions` with prompt), replacing manual-only System Settings navigation
- M4: Permission statuses re-check automatically when Uttr regains focus (returning from System Settings)
- M4: Clipboard behavior disclosure (non-text restoration limitation) added to Privacy settings
- M4: 12 new unit tests: clipboard snapshot/restore, change-count race, non-text clipboard limitation, paste-post failure, write-before-post ordering, and exact wait durations

- DictationState state machine with validated transitions and event-driven AppState
- ConfigurationStore with atomic JSON persistence, 0600/0700 file permissions, validation, and malformed-file recovery
- Settings window with five tabs: General, Transcription, Text Polish, Permissions, Privacy
- Plaintext API key disclosure in the Text Polish settings tab
- Onboarding flow shell with 5-step first-run experience and skip confirmation
- PermissionChecking protocol with injectable test doubles
- FileSystemProtocol for testable file operations
- RealPermissionService: microphone (AVCaptureDevice), input monitoring (CGEvent test), accessibility (AXIsProcessTrusted)
- EventTapHotkeyService: CGEventTap on dedicated serial queue, hold-to-talk with key-repeat suppression
- AppEnvironment wiring layer connecting hotkey events to AppState transitions
- Shortcut capture mode with Fn/Globe rejection, bare-key rejection, and reserved-shortcut guard
- Shortcut display and Change Shortcut UI in General settings
- PermissionAlertView info struct for permission-blocked state
- MockHotkeyService test double implementing HotkeyServiceProtocol
- 99 automated tests covering state transitions, config, permissions, hotkey flows, and shortcut capture
- Pre-M3 technical spike (`Spike/`): five isolated probes for microphone in-memory capture, active Quartz event tap, synthetic Command-V with race-safe clipboard restore, SpeechAnalyzer availability, and WhisperKit in-memory transcription
- `docs/SPIKE_REPORT.md`: consolidated spike findings, per-probe verification matrix, and outstanding owner validation steps
- `docs/DECISIONS.md`: ADR-001 through ADR-006 covering toolchain, SpeechAnalyzer availability, WhisperKit pinning, and event-tap permission behavior
- M3: `AudioRecording` protocol + `AVAudioEngineRecorder` — AVAudioEngine input-tap capture converted to mono 16 kHz Float32 entirely in memory; no audio ever written to disk
- M3: `AudioPolicy` — rejects dictations under 250 ms or with no meaningful signal; 120 s maximum duration
- M3: `WhisperKitEngine` + injectable `WhisperTranscribing` client seam; WhisperKit v1.0.0 behind `#if canImport` until the SPM dependency is wired (ADR-007)
- M3: `TranscriptionCoordinator` — engine selection (`automatic`/`systemSpeech`/`whisperKit`) with WhisperKit fallback, background model preparation, observable download/readiness state for Settings
- M3: `DictationController` — drives hotkey → record → validate → transcribe → paste-seam pipeline with max-duration timer and escape cancel; every failure path returns to idle
- M3: `PasteServicing` protocol + placeholder (real synthetic-paste implementation is M4 scope)
- M3: Transcription settings show live model preparation status and reconfigure the engine on selection change
- M3: 27 new unit tests (audio policy, engine mapping/trim/errors, coordinator selection/preparation/fallback, full pipeline happy path and every rejection path) with five new test doubles

### Changed

- CI and release builds now use macOS 26 with Xcode 26.6 so the System Speech implementation is compiled and tested
- SwiftLint is a required CI gate with a portable checked-in baseline for existing debt; new violations fail the build
- `Scripts/test.sh` now preserves the real `xcodebuild` exit status and works with or without `xcbeautify`
- WhisperKit pinned to v1.0.0 (commit `25c62997041c134b03ca82731ce2f6fd2cae1eb9`, MIT); `CapturedAudio` will carry `[Float]` 16 kHz mono to match the engine's `transcribe(audioArrays:)` entry point

### Notes

- SpeechAnalyzer/SpeechTranscriber compile against Xcode 26.6 and remain runtime-gated to macOS 26+. Physical end-to-end validation on a macOS 26 Mac is still required (ADR-012).

## [0.0.1] - 2026-08-05

### Added

- Repository foundation: project skeleton, targets, and build configuration
- Menu-bar app shell with no Dock icon (LSUIElement)
- SwiftLint configuration
- CI workflow for pull requests and pushes to main
- Bootstrap, lint, and test scripts
- MIT license
- Project documentation stubs
