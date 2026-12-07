import Foundation

/// Bridges one CoreBluetooth delegate callback to one `async` call, with a timeout.
///
/// Why: CoreBluetooth never times out on its own. `connect()` waits forever, and a read can
/// hang if the peripheral goes silent. Every awaited GATT operation therefore goes through
/// this type, which guarantees:
/// - exactly one resume (late or duplicate callbacks are ignored, never a double-resume crash);
/// - resume on timeout, on caller cancellation, or on `resolve`, whichever comes first;
/// - one operation at a time per instance (`busy` instead of silently orphaning a continuation).
///
/// Everything is `@MainActor`: the central manager delivers callbacks on the main queue, so
/// there is no lock and no data race to reason about.
///
/// ```swift
/// let value = try await readOp.run(timeout: .seconds(3)) { peripheral.readValue(for: c) }
/// // …later, in peripheral(_:didUpdateValueFor:error:)
/// readOp.resolve(.success(bytes))
/// ```
@MainActor
final class PendingOperation<Value: Sendable> {

    let name: String
    private var continuation: CheckedContinuation<Value, any Error>?
    private var timeoutTask: Task<Void, Never>?

    init(name: String) {
        self.name = name
    }

    var isPending: Bool { continuation != nil }

    func run(timeout: Duration, start: () throws -> Void) async throws -> Value {
        try Task.checkCancellation()
        guard continuation == nil else { throw WalkingPadBLEError.busy(name) }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Value, any Error>) in
                self.continuation = continuation
                let operationName = self.name
                self.timeoutTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: timeout)
                    guard !Task.isCancelled else { return }
                    self?.resolve(.failure(WalkingPadBLEError.timeout(operationName)))
                }
                do {
                    try start()
                } catch {
                    self.resolve(.failure(error))
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.resolve(.failure(CancellationError()))
            }
        }
    }

    /// Safe to call any number of times; only the first call while pending has an effect.
    func resolve(_ result: Result<Value, any Error>) {
        guard let continuation else { return }
        self.continuation = nil
        timeoutTask?.cancel()
        timeoutTask = nil
        continuation.resume(with: result)
    }
}
