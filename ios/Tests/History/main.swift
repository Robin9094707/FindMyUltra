import Foundation

struct Report {
    let id: Int
    let ts: Double
}

for n in [0, 1, 2, 47, 48, 49, 110, 111, 1600, 1601, 50000, 200000] {
    let points = (0..<n).map { Report(id: $0, ts: Double($0 / 2)) }
    for cap in [55, 110, 440, 1600] {
        let sample = points.displayIndices(limit: cap)
        precondition(sample.count == min(cap, n))
        precondition(Set(sample).count == sample.count)
        precondition(sample.first == points.indices.first && sample.last == points.indices.last)
    }
    let ids = (0..<(n + 47) / 48).flatMap { points.page($0).map { $0.element.id } }
    precondition(ids == Array(points.indices.reversed()))
    precondition(points.indexAtOrAfter(-1) == points.indices.first)
    precondition(points.indexAtOrAfter(Double(n)) == points.indices.last)
    if n > 2 { precondition(points.indexAtOrAfter(1) == 2) }
    precondition(points.mergingReports(Array(points.prefix(5))).count == n)
}
print("History sampling, seeking and pagination passed for up to 200000 points")
