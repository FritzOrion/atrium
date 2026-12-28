import Foundation
import Synchronization

/// Measures how long the main thread doesn't answer.
///
/// A thread of its own asks the main thread for the time, waits for the answer, and asks again 5 ms later. If the main thread
/// is busy, the answer is late. All that the main thread does for it is read a clock, up to 200 times a second.
final class MainThreadMeter: Sendable {
    /// How long the answers took, in milliseconds.
    struct Waits: Encodable {
        let longest: Double
        let median: Double
        /// How many answers there were, and how many took over 50 and over 100 ms.
        let count: Int
        let over50: Int
        let over100: Int
    }

    private static let pause = 0.005
    private let waits = Mutex<[Duration]>([])
    private let isStopped = Atomic(false)

    func start() {
        let thread = Thread { [self] in
            while !isStopped.load(ordering: .relaxed) {
                let answered = DispatchSemaphore(value: 0)
                let asked = ContinuousClock.now
                // The answer holds the main thread's own time, so a wait of this thread's doesn't count.
                DispatchQueue.main.async { [self] in
                    let wait = ContinuousClock.now - asked
                    waits.withLock { $0.append(wait) }
                    answered.signal()
                }
                answered.wait()
                Thread.sleep(forTimeInterval: Self.pause)
            }
        }
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    func stop() -> Waits {
        isStopped.store(true, ordering: .relaxed)
        let sorted = waits.withLock { $0 }.map { $0 / .milliseconds(1) }.sorted()
        return Waits(
            longest: sorted.last ?? 0, median: sorted.isEmpty ? 0 : sorted[sorted.count / 2], count: sorted.count,
            over50: sorted.count { $0 > 50 }, over100: sorted.count { $0 > 100 })
    }
}
