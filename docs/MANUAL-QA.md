# Manual QA Checklist

## Test matrix

Test on at least two Apple Silicon Macs:

- [ ] Mac running macOS 26+ (System Speech available)
- [ ] Mac running macOS 15–25 (WhisperKit only)

## Pre-test setup

- [ ] Fresh install from DMG (or clean build)
- [ ] All permissions granted (Microphone, Input Monitoring, Accessibility)
- [ ] WhisperKit model downloaded (if applicable)

## Core dictation flow

- [ ] Control-Option-Space hold starts recording (menu bar icon changes)
- [ ] Release stops recording and begins transcription
- [ ] Transcribed text is pasted into the focused application
- [ ] Menu bar returns to Ready state

## Target applications

Test paste in each:

- [ ] TextEdit
- [ ] Safari (text field)
- [ ] Slack (or equivalent messaging app)
- [ ] VS Code (or equivalent editor)
- [ ] Browser form field

## Edge cases

- [ ] Very short recording (<250ms) does not paste
- [ ] 10-minute max recording stops and transcribes
- [ ] Toggle mode: tap to start, tap to stop, Escape cancels after the key is released
- [ ] Escape during recording cancels without paste
- [ ] Rapid press/release does not crash
- [ ] Double key-down does not start duplicate recording

## Clipboard behavior

- [ ] Previous text clipboard content is restored after paste
- [ ] If another app changes clipboard during paste, Uttr does not overwrite
- [ ] Non-text clipboard content is not restored (documented limitation)

## Settings

- [ ] Settings opens from menu bar
- [ ] Uttr is in the Dock; clicking the icon opens Settings, or brings back an open or minimized window
- [ ] "Show Uttr in the Dock" off removes the icon at once, keeps Settings in front, and no icon shows after a relaunch
- [ ] Dictating still pastes into the app in front, with the icon on and off
- [ ] Hotkey can be rebound
- [ ] Fn/Globe key is rejected in shortcut capture
- [ ] Engine selection works
- [ ] API key field is masked by default
- [ ] Plaintext storage disclosure is visible

## Permissions

- [ ] Missing permission shows guidance
- [ ] Open System Settings link works
- [ ] App does not crash with missing permissions

## Polish (if enabled)

- [ ] Polish with valid key works
- [ ] Polish with invalid key falls back to raw transcript
- [ ] Polish timeout falls back to raw transcript
- [ ] Test key button works

## First run

- [ ] Onboarding appears on first launch
- [ ] Skip confirmation works
- [ ] Permissions can be granted during onboarding

## Prepaid minutes (#110)

Needs the deployed server, sandbox packages `minutes_500` and `minutes_1000` in
the offering behind the Web Purchase Link, and a tester account.

- [ ] With an account the server says no to, the paywall, Settings and the menu look as before
- [ ] Offline or before deployment, the same
- [ ] The menu says "Try Cloud Dictation Free…", "Get Cloud Dictation…" or the minutes left, also right after a relaunch; with only a plan, nothing
- [ ] That line opens Settings → Subscription, and "Check permissions…" the Permissions tab, whichever tab was open last
- [ ] Without a plan, Subscription shows minutes, then the three plans; without minutes on offer, only the plans
- [ ] A tester sees both packs and "Try 15 minutes free"
- [ ] Signed out, choosing a pack asks for sign-in, then opens checkout
- [ ] The trial turns minutes on; dictation works without Uttr Pro
- [ ] Buying a pack returns to Uttr with a minutes message, and the balance goes up
- [ ] With the payment webhook delayed: "Waiting for your payment to be confirmed", then "Minutes added" once, by itself
- [ ] The same after quitting and reopening Uttr before the minutes arrive
- [ ] "Minutes added" during a recording waits until it is over
- [ ] Buying the same pack again works, also with Uttr Pro
- [ ] Coming back from checkout without paying shows "Waiting for your payment to be confirmed", once however often it is tried; Dismiss hides it
- [ ] With Pro and an own key, buying asks before switching
- [ ] With minutes, Settings → Transcription has no "Tidy up the text"
- [ ] A recording over 5 minutes arrives complete and in order
- [ ] Out of minutes: on-device text, one message offering packs, no repeat on the next dictation
- [ ] Wi-Fi off: on-device text and a message saying why
- [ ] AI Content still works and uses no minutes
- [ ] Balance updates in Settings after a dictation
- [ ] Sign out and into another account: no balance carries over
- [ ] Delete Account warns about minutes left
