import Foundation

/// Hybrid logical clock. The encoding is fixed width, so string order is clock order.
struct HLC: Equatable {
    var wall: Int
    var counter: Int
    var node: String

    var encoded: String {
        let w = String(wall), c = String(counter, radix: 16)
        return String(repeating: "0", count: max(0, 15 - w.count)) + w + ":"
            + String(repeating: "0", count: max(0, 4 - c.count)) + c + ":" + node
    }

    init(wall: Int = 0, counter: Int = 0, node: String) { (self.wall, self.counter, self.node) = (wall, counter, node) }

    init?(_ encoded: String) {
        let parts = encoded.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3, let wall = Int(parts[0]), let counter = Int(parts[1], radix: 16) else { return nil }
        self.init(wall: wall, counter: counter, node: String(parts[2]))
    }

    func ticked(now: Int) -> HLC {
        if now > wall { return HLC(wall: now, counter: 0, node: node) }
        // A full counter rolls into the next millisecond: still later, still the same width.
        return counter >= 0xffff ? HLC(wall: wall + 1, counter: 0, node: node) : HLC(wall: wall, counter: counter + 1, node: node)
    }

    static func wall(of encoded: String?) -> Int { encoded.flatMap(HLC.init)?.wall ?? 0 }
}

/// Hands out stamps for this device and remembers the last one across launches.
final class DeviceClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: HLC
    private let persist: (String) -> Void
    private let now: () -> Int

    init(start: HLC, now: @escaping () -> Int = nowMs, persist: @escaping (String) -> Void = { _ in }) {
        (current, self.now, self.persist) = (start, now, persist)
    }

    convenience init(store: LocalStore) {
        let node = store.deviceId()
        let start = store.meta("clock").flatMap(HLC.init) ?? HLC(node: node)
        self.init(start: start) { store.setMeta("clock", $0) }
    }

    /// Take note of stamps from other devices, so an edit made here after seeing theirs is later
    /// than theirs even when this phone's clock runs behind.
    func witness(_ stamps: some Sequence<String>) {
        guard let latest = stamps.max(), let seen = HLC(latest), seen.wall < now() + 366 * 86_400_000 else { return }
        lock.lock()
        let behind = (seen.wall, seen.counter) > (current.wall, current.counter)
        if behind { current = HLC(wall: seen.wall, counter: seen.counter, node: current.node) }
        let stamp = current.encoded
        lock.unlock()
        if behind { persist(stamp) }
    }

    func next() -> String {
        lock.lock()
        current = current.ticked(now: now())
        let stamp = current.encoded
        lock.unlock()
        persist(stamp)
        return stamp
    }
}
