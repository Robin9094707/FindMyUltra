import Foundation

extension Array where Element == Report {
    func displayIndices(limit: Int) -> [Int] {
        guard count > limit, limit > 1 else { return Array<Int>(indices) }
        return (0..<limit).map { $0 * (count - 1) / (limit - 1) }
    }

    func sampled(limit: Int) -> [Report] {
        count <= limit ? self : displayIndices(limit: limit).map { self[$0] }
    }

    func indexAtOrAfter(_ timestamp: Double) -> Int? {
        guard !isEmpty else { return nil }
        var lo = 0, hi = count
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            if self[mid].ts < timestamp { lo = mid + 1 } else { hi = mid }
        }
        return Swift.min(lo, count - 1)
    }

    func mergingReports(_ updates: [Report]) -> [Report] {
        guard !updates.isEmpty else { return self }
        var known = Set(map(\.id))
        let new = updates.filter { known.insert($0.id).inserted }
        guard !new.isEmpty else { return self }
        return (self + new).sorted { $0.ts == $1.ts ? $0.id < $1.id : $0.ts < $1.ts }
    }

    func page(_ number: Int, size: Int = 48) -> [(offset: Int, element: Report)] {
        let end = Swift.max(0, count - number * size)
        return (Swift.max(0, end - size)..<end).reversed().map { ($0, self[$0]) }
    }
}
