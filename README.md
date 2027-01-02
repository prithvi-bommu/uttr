# Uttr

A menu-bar-only, hold-to-talk, local-first dictation app for macOS.

## Install from DMG

1. Build the DMG: `./Scripts/release-dmg.sh` → `build/Uttr-<version>.dmg` (SHA-256 checksum written alongside).
2. Open the DMG and drag **Uttr** to **Applications**.
3. Official releases are signed with Developer ID and notarized by Apple, so they open normally. On first launch macOS may ask you to confirm opening an app downloaded from the internet.
4. On first launch, Uttr's setup walks you through the three required permissions (Microphone, Accessibility, Input Monitoring), lets you choose your shortcut and try a dictation. Input Monitoring and Accessibility may take effect only after you quit and reopen Uttr — setup says so and resumes where you left off. If a permission is later lost, setup opens again and asks only for that one.

## Updates

Uttr checks for updates automatically and can also be checked manually from the menu bar or Settings → General → Updates. Every release is signed with the same Developer ID, so updates keep your macOS permissions. Updating from build 43 or earlier, which used a different certificate, asks for the permissions once more.

## Requirements

- Apple Silicon Mac (arm64)
- macOS 15.0 or later

## Features

- **Hold-to-talk or toggle dictation** — hold Control+Option+Space to record and release to transcribe and paste, or switch to tap-to-start/tap-to-stop for long dictation (up to 10 minutes)
- **Local-first audio** — by default, microphone audio never leaves your Mac
- **Automatic engine selection** — uses Apple SpeechAnalyzer on macOS 26+ with WhisperKit fallback on macOS 15–25
- **Optional cloud transcription (Uttr Pro)** — opt-in speech-to-text via OpenAI, Gemini or Meta Muse; this sends your recorded audio to the selected provider, with on-device WhisperKit as the fallback
- **Optional AI cleanup (Uttr Pro)** — opt-in transcript cleanup via OpenAI, Anthropic or Gemini (sends only final transcript text, never audio)
- **Stays out of the way** — works from your menu bar, and you can hide its Dock icon in Settings → General

## Install

Download the latest signed and notarized DMG from [Releases](https://github.com/prithvi-bommu/uttr/releases). Drag `Uttr.app` to your Applications folder.

### First launch (development builds)

If macOS shows a Gatekeeper warning for unsigned development builds, right-click the app and select Open, then confirm. This is not required for notarized release builds.

## Permissions

Uttr requires three macOS permissions:

1. **Microphone** — to capture your voice while you hold the dictation shortcut
2. **Input Monitoring** — to detect your global keyboard shortcut
3. **Accessibility** — to paste transcribed text into other applications

The first-run setup guides you through granting each permission.

## Default shortcut

**Control + Option + Space** — hold to record, release to transcribe and paste.

Prefer not to hold a key? Settings → General → Recording → **Tap to start, tap again to stop**. Escape cancels a recording in either mode, and recordings stop by themselves after 10 minutes.

You can change this in Settings. The 🌐/Fn key is supported **on its own** as a hold-to-talk key: set System Settings → Keyboard → “Press 🌐 key to” to “Do Nothing” first, then capture it via Settings → Change Shortcut. Fn cannot be combined with other keys, and bare modifier-only shortcuts (e.g. just Control+Shift) remain unsupported.

## Offline behavior

Uttr works fully offline after required local model assets are downloaded. The optional cloud text polish feature requires an internet connection but is disabled by default.

## Optional cloud transcription

When **Cloud** is selected in Settings → Transcription (Uttr Pro), Uttr sends the recorded dictation audio to OpenAI, Gemini or Meta Muse for speech-to-text, using your own API key. If the provider is unreachable, Uttr transcribes on device with WhisperKit instead. It is off by default.

## Optional text polish

When enabled in Settings → Transcription → AI Cleanup, Uttr can send your final transcript text (never audio) to OpenAI, Anthropic or Gemini for cleanup. This is opt-in and disabled by default. Only the transcript string is sent — no audio, device identifiers, clipboard contents, or metadata.

## API key storage

> **Important:** API keys for optional text polish are stored as plaintext in `~/Library/Application Support/Uttr/config.json`. This file is created with restricted permissions (0600). Use a provider spending limit and do not use a high-privilege key. See [SECURITY.md](docs/SECURITY.md) for details.

## Clipboard behavior

After pasting, Uttr restores your previous plain-text clipboard content if no other app has changed the clipboard. If the clipboard previously contained non-text data (images, files), restoration is not attempted. If paste fails, the transcribed text remains on your clipboard for manual pasting.

## Build from source

Prerequisites: Apple Silicon Mac, macOS 15+, and full Xcode **26.0 or newer**
(required for the macOS 26 System Speech implementation). Activate Xcode once:

```bash
sudo xcode-select --switch /Applications/Xcode.app/Contents/Developer
sudo xcodebuild -license accept
```

Clone and build:

```bash
git clone https://github.com/prithvi-bommu/uttr.git
cd uttr
./Scripts/bootstrap.sh
xcodebuild -project Uttr.xcodeproj -scheme Uttr -configuration Debug build
```

Run the tests:

```bash
./Scripts/test.sh
```

## Create a distributable DMG

```bash
./Scripts/release-dmg.sh
```

One command: builds Release (arm64), signs with your available local identity, packages
`build/Uttr-<version>.dmg` with a SHA-256 checksum, and opens the DMG window
for the drag-to-Applications install. The first build downloads Swift package
dependencies, so it needs internet access.

Only the GitHub release workflow produces the official stable-signed update
channel. A locally built DMG is for development and must not be published as a
Sparkle update.

## License

[MIT](LICENSE)
