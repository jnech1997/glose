import Foundation

/// Collects timed speech results. A newer result replaces older ones that it overlaps.
public struct TranscriptBuffer: Sendable {
    public struct Segment: Sendable, Equatable {
        public var start, end: Double
        public var text: String
        public var alternatives: [String]
        public init(start: Double, end: Double, text: String, alternatives: [String] = []) {
            (self.start, self.end, self.text, self.alternatives) = (start, end, text, alternatives)
        }
    }

    public private(set) var segments: [Segment] = []
    /// Audio before this time was already used. Late results for it are ignored.
    private var consumedUntil = -Double.infinity

    public init() {}

    public mutating func add(_ s: Segment) {
        guard s.end > consumedUntil + 0.01 else { return }
        segments.removeAll { $0.start < s.end - 0.01 && $0.end > s.start + 0.01 }
        guard !s.text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        segments.append(s)
        segments.sort { $0.start < $1.start }
    }

    public var text: String { Self.join(segments.map(\.text)) }

    /// The best transcript first, then those with one alternative, then those with two.
    public func variants(limit: Int = 120) -> [String] {
        let best = segments.map(\.text)
        let swaps = segments.enumerated().flatMap { i, s in s.alternatives.prefix(4).filter { $0 != s.text }.map { (i, $0) } }
        var out = [best]
        for (i, a) in swaps { var v = best; v[i] = a; out.append(v) }
        for (n, (i, a)) in swaps.enumerated() where out.count < limit * 2 {
            for (j, b) in swaps[(n + 1)...] where j != i { var v = best; v[i] = a; v[j] = b; out.append(v) }
        }
        var seen = Set<String>()
        return Array(out.map(Self.join).filter { !$0.isEmpty && seen.insert($0).inserted }.prefix(limit))
    }

    public mutating func consume() {
        consumedUntil = max(consumedUntil, segments.last?.end ?? consumedUntil)
        segments = []
    }

    private static func join(_ parts: [String]) -> String {
        parts.joined(separator: " ").split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
