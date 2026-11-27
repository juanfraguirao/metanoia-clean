import Foundation

/// Tolerant semantic version: "1.2", "v1.2.0", "1.10.0", "2.0.0-beta.1+5".
/// Missing components count as 0; a prerelease sorts below the same release.
struct SemanticVersion: Comparable, Equatable, CustomStringConvertible {
    let components: [Int]
    let isPrerelease: Bool

    init?(_ string: String) {
        var s = string.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("v") || s.hasPrefix("V") { s.removeFirst() }
        if let plus = s.firstIndex(of: "+") { s = String(s[..<plus]) }
        var pre = false
        if let dash = s.firstIndex(of: "-") {
            pre = true
            s = String(s[..<dash])
        }
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard !parts.isEmpty, parts.count <= 6 else { return nil }
        var nums: [Int] = []
        for part in parts {
            guard !part.isEmpty, part.allSatisfy({ $0.isASCII && $0.isNumber }), let n = Int(part) else { return nil }
            nums.append(n)
        }
        components = nums
        isPrerelease = pre
    }

    var description: String { components.map(String.init).joined(separator: ".") + (isPrerelease ? "-pre" : "") }

    private func padded(_ count: Int) -> [Int] { components + Array(repeating: 0, count: max(0, count - components.count)) }

    static func == (a: SemanticVersion, b: SemanticVersion) -> Bool {
        let n = max(a.components.count, b.components.count)
        return a.padded(n) == b.padded(n) && a.isPrerelease == b.isPrerelease
    }

    static func < (a: SemanticVersion, b: SemanticVersion) -> Bool {
        let n = max(a.components.count, b.components.count)
        let x = a.padded(n), y = b.padded(n)
        if x != y { return x.lexicographicallyPrecedes(y) }
        return a.isPrerelease && !b.isPrerelease
    }
}
