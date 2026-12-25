import Darwin
import FoundationEssentials

public struct CharacterSet: Sendable {
    let holds: @Sendable (Unicode.Scalar) -> Bool
    var members: Set<Unicode.Scalar>?

    init(_ holds: @escaping @Sendable (Unicode.Scalar) -> Bool) { self.holds = holds }
    public init(charactersIn text: String) {
        let set = Set(text.unicodeScalars)
        self.init { set.contains($0) }
        members = set
    }

    public func contains(_ scalar: Unicode.Scalar) -> Bool { holds(scalar) }
    public func union(_ other: CharacterSet) -> CharacterSet { CharacterSet { holds($0) || other.holds($0) } }
    public func subtracting(_ other: CharacterSet) -> CharacterSet { CharacterSet { holds($0) && !other.holds($0) } }
    public func isSuperset(of other: CharacterSet) -> Bool {
        other.members?.allSatisfy(holds) ?? (0...0x10FFFF).lazy.compactMap(Unicode.Scalar.init).allSatisfy { !other.holds($0) || holds($0) }
    }
    public var inverted: CharacterSet { CharacterSet { !holds($0) } }
    public mutating func insert(charactersIn text: String) { self = union(CharacterSet(charactersIn: text)) }

    public static let newlines = CharacterSet { (0x0A...0x0D).contains($0.value) || [0x85, 0x2028, 0x2029].contains($0.value) }
    public static let whitespaces = CharacterSet { $0 == "\t" || $0.properties.generalCategory == .spaceSeparator }
    public static let whitespacesAndNewlines = newlines.union(whitespaces)
    public static let lowercaseLetters = CharacterSet { $0.properties.generalCategory == .lowercaseLetter }
    public static let uppercaseLetters = CharacterSet { [.uppercaseLetter, .titlecaseLetter].contains($0.properties.generalCategory) }
    public static let decimalDigits = CharacterSet { $0.properties.generalCategory == .decimalNumber }
}

extension String {
    public init(format: String, _ values: CVarArg...) { self.init(format: format, arguments: values) }
    public init(format: String, arguments: [CVarArg]) {
        let size = withVaList(arguments) { vsnprintf(nil, 0, format, $0) }
        var text = [CChar](repeating: 0, count: Int(Swift.max(size, 0)) + 1)
        _ = withVaList(arguments) { vsnprintf(&text, text.count, format, $0) }
        self = String(cString: text)
    }
}

extension StringProtocol where Index == String.Index {
    public func trimmingCharacters(in set: CharacterSet) -> String {
        let scalars = unicodeScalars
        guard let first = scalars.firstIndex(where: { !set.contains($0) }), let last = scalars.lastIndex(where: { !set.contains($0) }) else { return "" }
        return String(self[first..<scalars.index(after: last)])
    }

    public func range<T: StringProtocol>(of text: T, options: String.CompareOptions = [], range: Range<Index>? = nil) -> Range<Index>? {
        let place = range ?? startIndex..<endIndex
        if options.contains(.regularExpression) {
            let whole = String(self[place])
            guard let found = try? Regex(String(text)).firstMatch(in: whole)?.range else { return nil }
            let from = whole.utf8.distance(from: whole.startIndex, to: found.lowerBound), size = whole.utf8.distance(from: found.lowerBound, to: found.upperBound)
            let start = utf8.index(place.lowerBound, offsetBy: from)
            return start..<utf8.index(start, offsetBy: size)
        }
        let wanted = Array(text.utf8), there = utf8
        guard !wanted.isEmpty else { return nil }
        if options.contains(.backwards) {
            var last: Range<Index>?, from = place.lowerBound
            while from < place.upperBound, let found = self.range(of: text, range: from..<place.upperBound) { (last, from) = (found, there.index(after: found.lowerBound)) }
            return last
        }
        var at = place.lowerBound
        while let start = there[at..<place.upperBound].firstIndex(of: wanted[0]) {
            if there[start..<place.upperBound].starts(with: wanted) { return start..<there.index(start, offsetBy: wanted.count) }
            at = there.index(after: start)
        }
        return nil
    }

    public func replacingOccurrences<T: StringProtocol, R: StringProtocol>(of text: T, with other: R, options: String.CompareOptions = []) -> String {
        var out = "", at = startIndex
        while let found = range(of: text, options: options, range: at..<endIndex) {
            out += self[at..<found.lowerBound]
            out += other
            if found.isEmpty { break }
            at = found.upperBound
        }
        return out + self[at...]
    }

    public func components<T: StringProtocol>(separatedBy text: T) -> [String] {
        var out: [String] = [], at = startIndex
        while let found = range(of: text, range: at..<endIndex) {
            out.append(String(self[at..<found.lowerBound]))
            at = found.upperBound
        }
        return out + [String(self[at...])]
    }

    public func components(separatedBy set: CharacterSet) -> [String] {
        unicodeScalars.split(omittingEmptySubsequences: false, whereSeparator: set.contains).map { String(String.UnicodeScalarView($0)) }
    }

    /// The line that holds the start of `range`: where it starts, where the next one does, and where its text ends.
    public func getLineStart(_ start: inout Index, end: inout Index, contentsEnd: inout Index, for range: Range<Index>) {
        let scalars = unicodeScalars, isEnd = CharacterSet.newlines
        start = range.lowerBound
        while start > startIndex, !isEnd.contains(scalars[scalars.index(before: start)]) { start = scalars.index(before: start) }
        contentsEnd = range.upperBound
        while contentsEnd < endIndex, !isEnd.contains(scalars[contentsEnd]) { contentsEnd = scalars.index(after: contentsEnd) }
        end = contentsEnd
        guard end < endIndex else { return }
        let mark = scalars[end]
        end = scalars.index(after: end)
        if mark == "\r", end < endIndex, scalars[end] == "\n" { end = scalars.index(after: end) }
    }
}

public let NSNotFound = Int.max

public struct NSRange: Hashable, Sendable {
    public var location, length: Int
    public init(location: Int, length: Int) { (self.location, self.length) = (location, length) }
}

public final class NSTextCheckingResult {
    let ranges: [NSRange]
    init(_ ranges: [NSRange]) { self.ranges = ranges }
    public var range: NSRange { ranges[0] }
    public var numberOfRanges: Int { ranges.count }
    public func range(at n: Int) -> NSRange { ranges[n] }
}

public final class NSRegularExpression: @unchecked Sendable {
    public struct Options: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
    }
    public typealias MatchingOptions = Options

    public let pattern: String
    let regex: Regex<AnyRegexOutput>
    public init(pattern: String, options: Options = []) throws { (self.pattern, regex) = (pattern, try Regex(pattern).matchingSemantics(.unicodeScalar)) }

    public func firstMatch(in text: String, options: MatchingOptions = [], range: NSRange) -> NSTextCheckingResult? {
        guard let match = try? regex.firstMatch(in: text) else { return nil }
        return NSTextCheckingResult(match.output.map { part in
            guard let found = part.range else { return NSRange(location: NSNotFound, length: 0) }
            return NSRange(location: text.utf16.distance(from: text.startIndex, to: found.lowerBound), length: text.utf16.distance(from: found.lowerBound, to: found.upperBound))
        })
    }
}

extension String {
    public var lastPathPart: String { split(separator: "/").last.map(String.init) ?? (hasPrefix("/") ? "/" : "") }
    public var withHomeForTilde: String {
        guard hasPrefix("~") else { return self }
        let end = firstIndex(of: "/") ?? endIndex, name = self[index(after: startIndex)..<end]
        if name.isEmpty { return NSHomeDirectory() + self[end...] }
        guard let entry = getpwnam(String(name)) else { return self }
        return String(cString: entry.pointee.pw_dir) + self[end...]
    }
}

public func NSHomeDirectory() -> String { FileManager.default.homeDirectoryForCurrentUser.path }

extension String {
    public func padding(toLength length: Int, withPad pad: String, startingAt start: Int) -> String {
        guard count < length, !pad.isEmpty else { return String(prefix(length)) }
        let pad = Array(pad)
        return self + String((0..<length - count).map { pad[(start + $0) % pad.count] })
    }
}
