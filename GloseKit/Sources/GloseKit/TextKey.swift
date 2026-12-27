import Foundation

extension String {
    /// Accent- and case-insensitive search key. Keep in step with `norm` in tools/build_dictionary.py.
    public var searchKey: String {
        var s = lowercased().replacingOccurrences(of: "œ", with: "oe").replacingOccurrences(of: "æ", with: "ae")
        s = String(s.map { c in
            switch c {
            case "’", "ʼ": "'"
            case "-", "‐", "‑": " "
            default: c
            }
        })
        let bare = s.decomposedStringWithCanonicalMapping.unicodeScalars.filter { $0.properties.canonicalCombiningClass == .notReordered }
        return String(String.UnicodeScalarView(bare)).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
