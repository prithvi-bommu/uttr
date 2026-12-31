import SwiftUI

/// A small chat to dictate into. The only real proof that the key, the
/// microphone and the keyboard all work.
struct TryItStep: View {
    let model: SetupModel

    private static let sentence = "Running five minutes late, save me a seat."

    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var isFocused: Bool
    @State private var text = ""
    /// What arrived, once a dictation did.
    @State private var result: String?

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                StepBar(model: model, step: .tryIt)
                chat
            }
            .background {
                ZStack {
                    Theme.sky
                    if !typeSize.isAccessibilitySize {
                        Hills(rows: [
                            Hill(fromBottom: 128, swell: 22), Hill(fromBottom: 80, swell: 18),
                            Hill(fromBottom: 30, swell: 12),
                        ])
                    }
                }
                .ignoresSafeArea(edges: .top)
            }
            ScrollView {
                StepTitle(title: title, message: message)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 18)
            }
            .scrollBounceBehavior(.basedOnSize)
            Group {
                if result != nil {
                    Button(model.isVisiting ? "Done" : "Finish setup", action: model.next)
                        .buttonStyle(MainButtonStyle())
                } else {
                    Button(model.isVisiting ? "Not now" : "Finish later", action: model.goHome)
                        .buttonStyle(QuietButtonStyle())
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 8)
        }
        .onAppear { isFocused = true }
        .task { await watchForDictation() }
        .sensoryFeedback(.success, trigger: result) { $1 != nil }
    }

    private var chat: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !typeSize.isAccessibilitySize {
                Text("Are you close?").modifier(Bubble(isMine: false)).accessibilityHidden(true)
            }
            Group {
                if let result {
                    ArrivingWords(text: result)
                        .modifier(Bubble(isMine: true))
                        .overlay(alignment: .leading) { Celebration().offset(x: -72) }
                } else {
                    TextField("Your words", text: $text, prompt: prompt, axis: .vertical)
                        .lineLimit(1...3)
                        .focused($isFocused)
                        .tint(Theme.onAction)
                        .modifier(Bubble(isMine: true))
                }
            }
            .frame(maxWidth: 270, alignment: .trailing)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 44)
    }

    private var prompt: Text { Text("Your words").foregroundStyle(Theme.onAction.opacity(0.8)) }

    private var title: String {
        if result != nil { return "It works" }
        return model.keyboardIsUp ? "Now say this" : "Switch to Uttr"
    }

    private var message: String {
        if result != nil { return "Your keyboard, microphone and key are all working." }
        return model.keyboardIsUp
            ? "Tap the round uttr button above the keys and say: \u{201C}\(Self.sentence)\u{201D}"
            : "Hold the globe key, then choose Uttr. Not there? Go back and turn it on."
    }

    /// The keyboard is another process, so look for its notes twice a second.
    private func watchForDictation() async {
        while result == nil, !Task.isCancelled {
            model.checkTrial()
            if model.didDictate, !text.isEmpty {
                isFocused = false
                withAnimation(.snappy) { result = text }
            }
            try? await Task.sleep(for: .milliseconds(500))
        }
    }
}

/// Text landing one word at a time.
private struct ArrivingWords: View {
    let text: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = 0

    private var words: [Substring] { text.split(separator: " ") }

    var body: some View {
        words.enumerated().reduce(Text("")) { text, word in
            let isShown = reduceMotion || word.offset < shown
            let styled = Text(word.element).foregroundStyle(isShown ? Theme.onAction : .clear)
            return Text("\(text)\(word.offset == 0 ? "" : " ")\(styled)")
        }
        .accessibilityLabel(text)
        .task {
            for count in 1...max(1, words.count) {
                withAnimation(.easeOut(duration: 0.2)) { shown = count }
                try? await Task.sleep(for: .milliseconds(80))
            }
        }
    }
}
