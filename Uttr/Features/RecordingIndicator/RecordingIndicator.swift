import AppKit
import SwiftUI

// MARK: - View model

/// Drives the indicator UI. Updated by `RecordingIndicatorController`.
@MainActor
@Observable
final class RecordingIndicatorModel {
    enum Phase: Equatable {
        case recording
        /// Styled by `source`: cloud and on-device look different.
        case transcribing
        case working(label: String) // polishing / asking AI
        case pasting
    }

    private(set) var phase: Phase = .recording
    /// Which engine is transcribing; nil until the engine starts.
    private(set) var source: TranscriptionSource?
    /// Last engine that reported, kept after transcription ends so the
    /// pasting waves keep that engine's colours.
    private(set) var lastSource: TranscriptionSource?
    /// When the listening → transcribing split began; nil means fully split.
    private(set) var morphStart: Date?
    /// Previous engine and start of the colour fade to the current one.
    private(set) var sourceFadeFrom: TranscriptionSource?
    private(set) var sourceFadeStart: Date?

    /// Engine whose colours the waves show.
    var displaySource: TranscriptionSource? { source ?? lastSource }

    func enter(_ new: Phase, now: Date = Date()) {
        if new == .recording {
            morphStart = nil
        } else if new == .transcribing, phase != .transcribing {
            // Only a split from listening animates; anything else starts split.
            morphStart = phase == .recording ? now : nil
        }
        phase = new
    }

    /// Records an engine change, starting a colour fade when it changes the
    /// colours on screen.
    func applySource(_ new: TranscriptionSource?, now: Date = Date()) {
        let before = displaySource
        source = new
        if let new { lastSource = new }
        if displaySource != before {
            sourceFadeFrom = before
            sourceFadeStart = now
        }
    }

    func resetSource() {
        source = nil
        lastSource = nil
        sourceFadeFrom = nil
        sourceFadeStart = nil
    }

    /// Smoothed input level 0...1 for the waveform.
    var level: Float = 0
}

// MARK: - Indicator view

/// Compact floating capsule shown while a dictation is in flight:
/// pulsing dot + voice-responsive waveform while recording, then a spinner
/// with a status label while transcribing/pasting. Design follows the common
/// macOS dictation-pill pattern; purely decorative, never accepts clicks.
struct RecordingIndicatorView: View {
    /// Fixed window/content size. The panel is deliberately NOT sized from
    /// SwiftUI content: content-driven window sizing (`preferredContentSize`)
    /// plus safe-area invalidation formed a constraint-update cycle that the
    /// macOS 26 SDK's new loop detector aborts on
    /// ("more Update Constraints in Window passes than there are views").
    /// Everything the pill displays fits comfortably in this envelope.
    static let windowSize = NSSize(width: 230, height: 44)

    let model: RecordingIndicatorModel

    var body: some View {
        HStack(spacing: 8) {
            switch model.phase {
            case .recording, .transcribing, .pasting:
                DictationWaveView(model: model)
            case .working(let label):
                ProgressView()
                    .controlSize(.small)
                    .tint(.white)
                Text(label)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white.opacity(0.9))
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 38)
        .background(Capsule().fill(Color.black.opacity(0.78)))
        .overlay(Capsule().stroke(Color.white.opacity(0.16), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
        // Pin the hosting view's ideal size so it can never disagree with
        // the fixed window frame (see windowSize above).
        .frame(
            width: Self.windowSize.width,
            height: Self.windowSize.height
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Uttr recording indicator")
        .accessibilityValue(accessibilityValue)
        .allowsHitTesting(false)
    }
}

extension RecordingIndicatorView {
    var accessibilityValue: String {
        switch model.phase {
        case .recording: "Listening"
        case .transcribing: TranscribingContent.label(for: model.source)
        case .working(let label): label
        case .pasting: "Pasting…"
        }
    }
}

/// Spoken/accessibility text for the transcribing phase. The pill itself
/// shows `DictationWaveView`, coloured by engine.
enum TranscribingContent {
    static func label(for source: TranscriptionSource?) -> String {
        switch source {
        case .cloud(let provider): "Transcribing · \(provider)"
        case .onDevice: "Transcribing on device"
        case nil: "Transcribing…"
        }
    }
}

// MARK: - Panel

/// Borderless, non-activating panel hosting the indicator. Joins all Spaces,
/// floats above normal windows, ignores mouse events, and never steals focus
/// from the app the user is dictating into.
final class RecordingIndicatorPanel: NSPanel {
    init(model: RecordingIndicatorModel) {
        super.init(
            contentRect: NSRect(origin: .zero, size: RecordingIndicatorView.windowSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false // the SwiftUI capsule draws its own shadow
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false

        let hosting = NSHostingView(rootView: RecordingIndicatorView(model: model))
        // Fixed-size window, fixed-size content — the hosting view must never
        // drive window sizing or safe-area updates. Content-driven sizing
        // (`sizingOptions = [.preferredContentSize]`) combined with safe-area
        // invalidation on this borderless panel created a constraint-update
        // cycle that macOS 26's stricter AppKit aborts with an uncaught
        // NSGenericException (verified on macOS 26.5.2 / Xcode 26.6 build).
        hosting.sizingOptions = []
        hosting.safeAreaRegions = []
        hosting.frame = NSRect(origin: .zero, size: RecordingIndicatorView.windowSize)
        hosting.autoresizingMask = [.width, .height]
        contentView = hosting
    }

    /// Centers the panel near the bottom of the screen the cursor is on —
    /// where the user's attention is when they trigger dictation. Pure frame
    /// math on the fixed size; deliberately no layout passes here.
    func positionOnActiveScreen() {
        let screen = screenUnderMouse()
        let size = RecordingIndicatorView.windowSize
        let visible = screen.visibleFrame
        let x = visible.midX - size.width / 2
        let y = visible.minY + 84 // above the Dock, out of the caret's way
        setFrameOrigin(NSPoint(x: x, y: y))
    }

    private func screenUnderMouse() -> NSScreen {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
            ?? NSScreen.main
            ?? NSScreen.screens.first
            ?? NSScreen()
    }
}

// MARK: - Controller

/// Owns the indicator panel and keeps it in sync with `AppState`:
/// shows on `.recording`, switches phases through transcribe/polish/paste,
/// hides on `.idle`/other states. While recording, polls the recorder's
/// input level ~20 Hz to drive the waveform.
@MainActor
final class RecordingIndicatorController {
    private let model = RecordingIndicatorModel()
    private var panel: RecordingIndicatorPanel?
    private var levelTask: Task<Void, Never>?
    private var previewTask: Task<Void, Never>?
    private let recorder: AudioRecording

    init(recorder: AudioRecording) {
        self.recorder = recorder
    }

    /// Call whenever the dictation state changes.
    func stateChanged(_ state: DictationState) {
        previewTask?.cancel()
        previewTask = nil
        switch state {
        case .recording:
            model.resetSource()
            model.enter(.recording)
            show()
            startLevelPolling()
        case .transcribing:
            stopLevelPolling()
            model.enter(.transcribing)
            show()
        case .polishing:
            model.enter(.working(label: "Polishing…"))
            show()
        case .prompting:
            stopLevelPolling()
            model.enter(.working(label: "Asking AI…"))
            show()
        case .pasting:
            model.enter(.pasting)
            show()
        case .idle, .awaitingHotkey, .blocked:
            stopLevelPolling()
            model.resetSource()
            hide()
        }
    }

    /// Call when the engine doing the transcription changes (or finishes).
    func sourceChanged(_ source: TranscriptionSource?) {
        model.applySource(source)
    }

    /// Current indicator state, for tests.
    var currentPhase: RecordingIndicatorModel.Phase { model.phase }
    var currentSource: TranscriptionSource? { model.source }

    /// Plays a scripted run (listening → cloud → on-device fallback →
    /// polishing → pasting) in the current style. Cancelled by any real
    /// state change.
    func preview() {
        previewTask?.cancel()
        previewTask = Task { [weak self] in
            await self?.runPreview()
        }
    }

    private func runPreview() async {
        model.resetSource()
        model.enter(.recording)
        show()
        let start = ContinuousClock.now
        while ContinuousClock.now - start < .milliseconds(1500) {
            // Simulated speech: a moving level between 0.1 and 0.9.
            let parts = (ContinuousClock.now - start).components
            let elapsed = Double(parts.seconds) + Double(parts.attoseconds) / 1e18
            model.level = Float(0.5 + 0.4 * sin(elapsed * 8) * sin(elapsed * 2.3))
            do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
        }
        model.enter(.transcribing) // the listening → waves split
        model.applySource(.cloud(provider: "OpenAI"))
        do { try await Task.sleep(for: .seconds(2.5)) } catch { return }
        model.applySource(.onDevice) // the cloud → on-device fallback
        do { try await Task.sleep(for: .seconds(2.0)) } catch { return }
        model.resetSource()
        hide()
    }

    // MARK: - Private

    private func show() {
        if panel == nil {
            panel = RecordingIndicatorPanel(model: model)
        }
        guard let panel, !panel.isVisible else { return }
        panel.positionOnActiveScreen()
        panel.orderFrontRegardless()
    }

    private func hide() {
        panel?.orderOut(nil)
        model.level = 0
    }

    private func startLevelPolling() {
        stopLevelPolling()
        levelTask = Task { [weak self, recorder] in
            while !Task.isCancelled {
                let raw = await recorder.currentAudioLevel()
                guard let self, !Task.isCancelled else { return }
                // Perceptual mapping: mic RMS for speech is roughly 0.01–0.2,
                // so scale into 0...1 and smooth (fast attack, slow release)
                // so the bars feel live without flickering.
                let scaled = min(1, raw * 8)
                let previous = self.model.level
                self.model.level = scaled > previous
                    ? scaled
                    : previous * 0.75 + scaled * 0.25
                try? await Task.sleep(nanoseconds: 50_000_000) // ~20 Hz
            }
        }
    }

    private func stopLevelPolling() {
        levelTask?.cancel()
        levelTask = nil
    }
}
