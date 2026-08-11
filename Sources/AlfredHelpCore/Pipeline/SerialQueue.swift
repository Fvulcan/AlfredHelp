import Foundation

/// Runs async work strictly in order. Translations go through one of these so
/// German lines never appear out of sequence, and so the local model is never
/// asked to do three things at once.
public actor SerialQueue {

    private var tail: Task<Void, Never>?
    /// Every job that has not finished yet. Needed because `cancelAll` has to
    /// reach the job that is *currently running*, not just the last one queued.
    private var live: [UUID: Task<Void, Never>] = [:]

    public init() {}

    public func enqueue(_ work: @escaping @Sendable () async -> Void) {
        let previous = tail
        let id = UUID()
        let task = Task { [weak self] in
            await previous?.value
            if !Task.isCancelled {
                await work()
            }
            // Aufräumen ohne `defer` und ohne verschachtelte Aufgabe: beides
            // stößt in Sprachmodus 6 an die Regionsprüfung, weil `work` als
            // `sending` hereinkommt.
            await self?.forget(id)
        }
        tail = task
        live[id] = task
    }

    /// Stops everything: the running job and every job still waiting behind it.
    ///
    /// Cancelling only `tail` looked equivalent and is not – measured in
    /// `SerialQueueTests`: of three queued jobs, the running one ran to
    /// completion and the middle one started afterwards, because each job is
    /// its own `Task` that merely awaits its predecessor. After a conversation
    /// reset that left translations of the *old* conversation competing with
    /// the new ones for the same GPU.
    public func cancelAll() {
        for task in live.values { task.cancel() }
        live.removeAll()
        tail?.cancel()
        tail = nil
    }

    public func drain() async {
        await tail?.value
    }

    private func forget(_ id: UUID) {
        live.removeValue(forKey: id)
    }
}
