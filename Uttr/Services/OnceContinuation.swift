import os

/// Resumes a continuation with whichever result arrives first and drops the
/// rest, from any thread. Resuming a continuation twice crashes.
final class OnceContinuation<Value: Sendable>: Sendable {
    private let pending: OSAllocatedUnfairLock<CheckedContinuation<Value, any Error>?>

    init(_ continuation: CheckedContinuation<Value, any Error>) {
        pending = OSAllocatedUnfairLock(initialState: continuation)
    }

    func resume(with result: Result<Value, any Error>) {
        let continuation = pending.withLock { stored in
            defer { stored = nil }
            return stored
        }
        continuation?.resume(with: result)
    }
}
