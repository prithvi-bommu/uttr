import SwiftUI

struct PrivacySettingsView: View {
    var body: some View {
        Form {
            Section("Audio Privacy") {
                Text(
                    "Microphone audio is captured only while you are dictating and is "
                    + "never written to disk or retained. With an on-device engine "
                    + "(WhisperKit or System Speech) it never leaves your Mac. Only if you "
                    + "select Cloud transcription is the recording sent to the provider "
                    + "you chose, to be transcribed."
                )
            }

            Section("AI Content Privacy") {
                Text(
                    "When you use AI Content, the text of your spoken request is sent "
                    + "to the provider, endpoint or command you chose. No audio, device "
                    + "identifiers, clipboard contents, file paths, or metadata are "
                    + "included in the request."
                )
            }

            Section("Clipboard") {
                Text(
                    "After pasting, Uttr restores your previous plain-text clipboard "
                    + "content only if no other app has changed the clipboard in the "
                    + "meantime. If the clipboard held non-text data (images, files), "
                    + "Uttr does not attempt restoration. If pasting fails, the "
                    + "transcribed text stays on your clipboard so you can paste it "
                    + "manually with Command-V."
                )
            }

            Section("No Tracking") {
                Text(
                    "Uttr does not collect analytics, telemetry, usage statistics, "
                    + "or crash reports, and has no cloud sync."
                )
            }

            Section("Account and Subscription") {
                Text(
                    "Dictation needs no account. If you sign in with Apple or Google "
                    + "to buy or restore Uttr Pro, Supabase stores your account ID, email "
                    + "address and sign-in method, plus any name or picture they send with "
                    + "them. RevenueCat stores your subscription under the account ID, and "
                    + "Stripe takes your payment details at checkout. No audio, transcripts "
                    + "or clipboard contents go to any of them. Your subscription status is "
                    + "saved on this Mac so Uttr Pro works offline."
                )
                Text(
                    "You can delete your account in Settings, under Subscription. "
                    + "RevenueCat and Stripe keep their records of your purchases."
                )
            }
        }
        .formStyle(.grouped)
        .padding()
    }
}
