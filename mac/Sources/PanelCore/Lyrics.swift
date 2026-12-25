import Foundation

public struct LyricLine: Equatable {
    public let at: Int64 // ms
    public let text: String
}

public enum Lyrics {
    private static let stamp = try! NSRegularExpression(pattern: #"\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]"#)
    private static let tag = try! NSRegularExpression(pattern: #"\[[^\]]*\]"#)

    /// `[mm:ss.xx] words`, sorted by time. Untimed text gives nothing.
    public static func parse(_ raw: String) -> [LyricLine] {
        var out: [LyricLine] = []
        for piece in raw.prefix(200_000).split(whereSeparator: \.isNewline) {
            let line = String(piece)
            let whole = NSRange(line.startIndex..., in: line)
            let hits = stamp.matches(in: line, range: whole)
            guard !hits.isEmpty else { continue }
            let words = tag.stringByReplacingMatches(in: line, range: whole, withTemplate: "").trimmingCharacters(in: .whitespaces)
            for hit in hits {
                func group(_ n: Int) -> String { Range(hit.range(at: n), in: line).map { String(line[$0]) } ?? "" }
                let fraction = Double("0." + (group(3).isEmpty ? "0" : group(3))) ?? 0
                let seconds = Double((Int(group(1)) ?? 0) * 60 + (Int(group(2)) ?? 0)) + fraction
                out.append(LyricLine(at: Int64((seconds * 1000).rounded()), text: words))
            }
        }
        return out.sorted { $0.at < $1.at }
    }

    /// The line being sung, or nil before the first one.
    public static func index(in lines: [LyricLine], at position: Int64) -> Int? {
        var lo = 0, hi = lines.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if lines[mid].at <= position { lo = mid + 1 } else { hi = mid }
        }
        return lo == 0 ? nil : lo - 1
    }
}
