import Foundation

/// The permissions setup asks for, in the order it asks. Input Monitoring is
/// deliberately LAST: its system prompt offers "Quit & Reopen", which restarts
/// the app, so everything else is already granted when that happens.
enum SetupPermission: CaseIterable, Equatable, Sendable {
    case microphone
    case accessibility
    case inputMonitoring

    var step: OnboardingStep {
        switch self {
        case .microphone: .microphone
        case .accessibility: .accessibility
        case .inputMonitoring: .inputMonitoring
        }
    }
}

/// What macOS currently allows.
struct PermissionSnapshot: Equatable, Sendable {
    var microphone: PermissionStatus = .unknown
    var accessibility: PermissionStatus = .unknown
    var inputMonitoring: PermissionStatus = .unknown

    func status(of permission: SetupPermission) -> PermissionStatus {
        switch permission {
        case .microphone: microphone
        case .accessibility: accessibility
        case .inputMonitoring: inputMonitoring
        }
    }

    /// Everything not granted, in setup order. `.unknown` (never asked) counts
    /// as missing: dictation cannot work yet.
    var missing: [SetupPermission] {
        SetupPermission.allCases.filter { status(of: $0) != .granted }
    }
}

extension PermissionSnapshot {
    init(_ service: PermissionChecking) {
        self.init(
            microphone: service.microphoneStatus(),
            accessibility: service.accessibilityStatus(),
            inputMonitoring: service.inputMonitoringStatus())
    }
}

/// One screen of the setup window. The raw value is what gets saved so setup
/// can resume after a relaunch.
enum OnboardingStep: String, Codable, CaseIterable, Sendable {
    case welcome
    /// Opening screen when a finished setup has lost a permission.
    case reauthorize
    case microphone
    case accessibility
    case inputMonitoring
    case shortcut
    case tryIt
    case done

    var permission: SetupPermission? {
        SetupPermission.allCases.first { $0.step == self }
    }
}

/// Which screens setup shows, in order, and where it starts.
struct SetupFlow: Equatable, Sendable {
    enum Mode: Equatable, Sendable {
        case firstRun
        /// Setup was finished before, but macOS no longer allows something.
        case returning
    }

    let mode: Mode
    private(set) var steps: [OnboardingStep]

    init(hasCompletedOnboarding: Bool, permissions: PermissionSnapshot) {
        if hasCompletedOnboarding {
            mode = .returning
            steps = [.reauthorize] + permissions.missing.map(\.step) + [.done]
        } else {
            mode = .firstRun
            steps = [.welcome] + SetupPermission.allCases.map(\.step) + [.shortcut, .tryIt, .done]
        }
    }

    var count: Int { steps.count }

    /// 1-based position, for "Step X of Y".
    func number(of step: OnboardingStep) -> Int {
        (steps.firstIndex(of: step) ?? 0) + 1
    }

    func step(after step: OnboardingStep) -> OnboardingStep {
        let index = number(of: step)
        return index < steps.count ? steps[index] : step
    }

    func step(before step: OnboardingStep) -> OnboardingStep {
        let index = number(of: step) - 2
        return index >= 0 ? steps[index] : step
    }

    /// Adds a permission screen that was not needed when the flow was built
    /// (a permission revoked while setup was open), keeping setup order.
    mutating func include(_ step: OnboardingStep) {
        guard !steps.contains(step), step.permission != nil else { return }
        let order = OnboardingStep.allCases
        let rank = { (item: OnboardingStep) in order.firstIndex(of: item) ?? 0 }
        steps.insert(step, at: steps.firstIndex { rank($0) > rank(step) } ?? steps.count)
    }

    /// Where to open. A first run resumes at the first unfinished step, given
    /// the step that was on screen when Uttr quit.
    func startStep(saved: OnboardingStep?, permissions: PermissionSnapshot) -> OnboardingStep {
        let opening = steps[0]
        guard mode == .firstRun, let saved, saved != .welcome,
              let savedIndex = steps.firstIndex(of: saved) else { return opening }
        let firstMissing = permissions.missing.first?.step
        // Something needed earlier was never granted: go back to it.
        if let firstMissing, number(of: firstMissing) - 1 <= savedIndex {
            return firstMissing
        }
        // The saved permission is now granted: move on to what is left.
        if saved.permission != nil {
            return firstMissing ?? .shortcut
        }
        return saved
    }
}

/// Where recorded audio goes, so every privacy sentence matches the setting.
enum AudioPrivacy: Equatable, Sendable {
    case onDevice
    case cloud(provider: String)

    init(settings: UttrSettings) {
        if settings.transcriptionEngine == .cloud {
            let cloud = settings.cloudTranscription
            self = .cloud(provider: cloud.source == .minutes
                ? "Uttr\u{2019}s server and OpenAI" : cloud.provider.displayName)
        } else {
            self = .onDevice
        }
    }

    var sentence: String {
        switch self {
        case .onDevice:
            "Your audio is turned into text on this Mac and never leaves it."
        case .cloud(let provider):
            "Cloud transcription is on: your recordings are sent to \(provider) to be turned into text."
        }
    }
}
