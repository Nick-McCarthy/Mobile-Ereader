#if DEBUG
    import Foundation
    import SwiftUI

    /// Debug builds only: how many reader models, navigators, and publications are alive, so a UI test can check that
    /// closing the reader frees them all (P5.8's leak check; there's no Instruments without a Mac). With
    /// `-UITestLeakCheck` the app shows the counts (`ReaderLifetimesLabel`).
    enum ReaderLifetimes {
        enum Kind: Int, CaseIterable, Sendable {
            case model, navigator, publication
        }

        private static let counter = Counter()

        /// Counts an object until it's freed, with a tracker that the object holds (and frees with itself).
        static func track(_ object: AnyObject, as kind: Kind) {
            let tracker = Tracker(kind)
            let key = UnsafeRawPointer(Unmanaged.passUnretained(tracker).toOpaque())
            objc_setAssociatedObject(object, key, tracker, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        }

        /// "Alive: 0 models, 0 navigators, 0 publications. Made: 3, 3, 3." The second part shows the counting ran.
        static var summary: String {
            let (alive, made) = counter.counts
            return "Alive: \(alive[0]) models, \(alive[1]) navigators, \(alive[2]) publications. "
                + "Made: \(made[0]), \(made[1]), \(made[2])."
        }

        private final class Counter: @unchecked Sendable {
            private let lock = NSLock()
            private var alive = [Int](repeating: 0, count: Kind.allCases.count)
            private var made = [Int](repeating: 0, count: Kind.allCases.count)

            var counts: (alive: [Int], made: [Int]) {
                lock.withLock { (alive, made) }
            }

            func began(_ kind: Kind) {
                lock.withLock {
                    alive[kind.rawValue] += 1
                    made[kind.rawValue] += 1
                }
            }

            func ended(_ kind: Kind) {
                lock.withLock { alive[kind.rawValue] -= 1 }
            }
        }

        private final class Tracker: Sendable {
            let kind: Kind

            init(_ kind: Kind) {
                self.kind = kind
                ReaderLifetimes.counter.began(kind)
            }

            deinit {
                ReaderLifetimes.counter.ended(kind)
            }
        }
    }

    /// The counts, refreshed twice a second, for the leak-check UI test.
    struct ReaderLifetimesLabel: View {
        var body: some View {
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                Text(verbatim: ReaderLifetimes.summary)
                    .font(.caption)
                    .padding(4)
                    .background(.background)
                    .accessibilityIdentifier("reader-lifetimes")
            }
        }
    }
#endif
