/// Holds alerts back while a dictation is under way, so none takes the focus in
/// the middle of one.
@MainActor
final class QuietMoment {
    private let isBusy: () -> Bool
    private let pause: @MainActor () async -> Void
    private var waiting: [() -> Void] = []
    private var isDelivering = false

    init(
        isBusy: @escaping () -> Bool,
        pause: @escaping @MainActor () async -> Void
    ) {
        self.isBusy = isBusy
        self.pause = pause
    }

    /// The pause lets a paste land before a window takes the focus.
    convenience init(isBusy: @escaping () -> Bool) {
        self.init(isBusy: isBusy, pause: { try? await Task.sleep(for: .seconds(1)) })
    }

    /// Runs `alert` at the next moment nothing is being dictated.
    func run(_ alert: @escaping () -> Void) {
        waiting.append(alert)
        deliver()
    }

    /// Call when the dictation state changes.
    func stateChanged() {
        deliver()
    }

    private func deliver() {
        guard !isDelivering, !waiting.isEmpty, !isBusy() else { return }
        isDelivering = true
        Task {
            await pause()
            // Looked at again: a recording may have started in the meantime.
            while !waiting.isEmpty, !isBusy() {
                waiting.removeFirst()()
            }
            isDelivering = false
        }
    }
}
