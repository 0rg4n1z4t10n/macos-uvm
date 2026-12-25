import Darwin
import FoundationEssentials

open class NSObject {
    public init() {}
}

public final class NSNull: NSObject, Hashable, @unchecked Sendable {
    public static func == (a: NSNull, b: NSNull) -> Bool { true }
    public func hash(into hasher: inout Hasher) {}
}

public final class NSNumber: Hashable, CustomStringConvertible, @unchecked Sendable {
    enum Value: Hashable { case int(Int64), uint(UInt64), double(Double), bool(Bool) }
    let value: Value

    init(_ value: Value) { self.value = value }
    public convenience init(value: Int) { self.init(.int(Int64(value))) }
    public convenience init(value: Int32) { self.init(.int(Int64(value))) }
    public convenience init(value: Int64) { self.init(.int(value)) }
    public convenience init(value: UInt64) { self.init(.uint(value)) }
    public convenience init(value: Double) { self.init(.double(value)) }
    public convenience init(value: Bool) { self.init(.bool(value)) }

    private func whole<T: FixedWidthInteger>(_ type: T.Type) -> T {
        switch value {
        case .int(let v): return T(truncatingIfNeeded: v)
        case .uint(let v): return T(truncatingIfNeeded: v)
        case .double(let v): return T(v)
        case .bool(let v): return v ? 1 : 0
        }
    }

    public var intValue: Int { whole(Int.self) }
    public var int32Value: Int32 { whole(Int32.self) }
    public var int64Value: Int64 { whole(Int64.self) }
    public var uint16Value: UInt16 { whole(UInt16.self) }
    public var uint32Value: UInt32 { whole(UInt32.self) }
    public var uint64Value: UInt64 { whole(UInt64.self) }
    public var boolValue: Bool { if case .double(let v) = value { return v != 0 }; return whole(UInt64.self) != 0 }
    public var doubleValue: Double {
        switch value {
        case .int(let v): return Double(v)
        case .uint(let v): return Double(v)
        case .double(let v): return v
        case .bool(let v): return v ? 1 : 0
        }
    }
    public var description: String {
        switch value {
        case .int(let v): return "\(v)"
        case .uint(let v): return "\(v)"
        case .double(let v): return "\(v)"
        case .bool(let v): return v ? "1" : "0"
        }
    }

    public static func == (a: NSNumber, b: NSNumber) -> Bool { a.value == b.value }
    public func hash(into hasher: inout Hasher) { hasher.combine(value) }
}

/// Carries what a JSON text or a property list holds through Codable, as the plain values that JSONSerialization and PropertyListSerialization give.
struct Loose: Codable {
    let value: Any

    init(_ value: Any) { self.value = value }

    struct Key: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    init(from decoder: Decoder) throws {
        if let map = try? decoder.container(keyedBy: Key.self) {
            var found: [String: Any] = [:]
            for key in map.allKeys { found[key.stringValue] = try map.decode(Loose.self, forKey: key).value }
            value = found
        } else if var list = try? decoder.unkeyedContainer() {
            var found: [Any] = []
            while !list.isAtEnd { found.append(try list.decode(Loose.self).value) }
            value = found
        } else {
            let one = try decoder.singleValueContainer()
            if one.decodeNil() { value = NSNull() }
            else if let v = try? one.decode(Bool.self) { value = v }
            else if let v = try? one.decode(Int64.self) { value = NSNumber(value: v) }
            else if let v = try? one.decode(UInt64.self) { value = NSNumber(value: v) }
            else if let v = try? one.decode(Double.self) { value = NSNumber(value: v) }
            else if let v = try? one.decode(String.self) { value = v }
            else if let v = try? one.decode(Date.self) { value = v }
            else { value = try one.decode(Data.self) }
        }
    }

    func encode(to encoder: Encoder) throws {
        switch value {
        case let map as [String: Any]:
            var out = encoder.container(keyedBy: Key.self)
            for (key, value) in map { try out.encode(Loose(value), forKey: Key(stringValue: key)) }
        case let list as [Any]:
            var out = encoder.unkeyedContainer()
            for value in list { try out.encode(Loose(value)) }
        case is NSNull:
            var out = encoder.singleValueContainer()
            try out.encodeNil()
        case let number as NSNumber:
            var out = encoder.singleValueContainer()
            switch number.value {
            case .int(let v): try out.encode(v)
            case .uint(let v): try out.encode(v)
            case .double(let v): try out.encode(v)
            case .bool(let v): try out.encode(v)
            }
        case let plain as any Encodable:
            var out = encoder.singleValueContainer()
            try out.encode(plain)
        default:
            throw EncodingError.invalidValue(value, .init(codingPath: encoder.codingPath, debugDescription: "\(type(of: value)) can't be written"))
        }
    }
}

public enum JSONSerialization {
    public struct WritingOptions: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let prettyPrinted = WritingOptions(rawValue: 1)
        public static let sortedKeys = WritingOptions(rawValue: 2)
        public static let withoutEscapingSlashes = WritingOptions(rawValue: 8)
    }

    public static func jsonObject(with data: Data) throws -> Any { try JSONDecoder().decode(Loose.self, from: data).value }

    public static func data(withJSONObject object: Any, options: WritingOptions = []) throws -> Data {
        let encoder = JSONEncoder()
        if options.contains(.withoutEscapingSlashes) { encoder.outputFormatting = .withoutEscapingSlashes }
        func write(_ value: Any, _ margin: String) throws -> String {
            let pretty = options.contains(.prettyPrinted), inside = margin + "  "
            func list(_ open: String, _ items: [String], _ close: String) -> String {
                pretty ? open + "\n" + items.map { inside + $0 }.joined(separator: ",\n") + "\n" + margin + close : open + items.joined(separator: ",") + close
            }
            func plain(_ value: Any) throws -> String { String(decoding: try encoder.encode(Loose(value)), as: UTF8.self) }
            if let map = value as? [String: Any] {
                let keys = options.contains(.sortedKeys) ? map.keys.sorted(by: before) : Array(map.keys)
                return list("{", try keys.map { try plain($0) + (pretty ? " : " : ":") + write(map[$0]!, inside) }, "}")
            }
            if let items = value as? [Any] { return list("[", try items.map { try write($0, inside) }, "]") }
            return try plain(value)
        }
        return Data(try write(object, "").utf8)
    }

    /// Apple's order for keys: numbers by value, capitals beside small letters.
    static func before(_ a: String, _ b: String) -> Bool {
        let one = Array(a.lowercased().utf8), two = Array(b.lowercased().utf8)
        var i = 0, j = 0
        func number(_ text: [UInt8], _ at: inout Int) -> ArraySlice<UInt8> {
            let start = at
            while at < text.count, (48...57).contains(text[at]) { at += 1 }
            return text[start..<at].drop { $0 == 48 }
        }
        while i < one.count, j < two.count {
            if (48...57).contains(one[i]), (48...57).contains(two[j]) {
                let x = number(one, &i), y = number(two, &j)
                if x.count != y.count { return x.count < y.count }
                if !x.elementsEqual(y) { return x.lexicographicallyPrecedes(y) }
            } else {
                if one[i] != two[j] { return one[i] < two[j] }
                i += 1
                j += 1
            }
        }
        if one.count - i != two.count - j { return one.count - i < two.count - j }
        return a.utf8.count == b.utf8.count ? a > b : a.utf8.count < b.utf8.count
    }
}

public enum PropertyListSerialization {
    public struct ReadOptions: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let mutableContainers = ReadOptions(rawValue: 1)
        public static let mutableContainersAndLeaves = ReadOptions(rawValue: 2)
    }
    public typealias PropertyListFormat = PropertyListDecoder.PropertyListFormat

    public static func propertyList(from data: Data, options: ReadOptions = [], format: UnsafeMutablePointer<PropertyListFormat>?) throws -> Any {
        var found = PropertyListFormat.xml
        let value = try PropertyListDecoder().decode(Loose.self, from: data, format: &found).value
        format?.pointee = found
        return value
    }

    public static func data(fromPropertyList value: Any, format: PropertyListFormat, options: Int) throws -> Data {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = format
        return try encoder.encode(Loose(value))
    }
}

public final class ISO8601DateFormatter: @unchecked Sendable {
    public init() {}
    public func string(from date: Date) -> String { date.formatted(.iso8601) }
    public func date(from text: String) -> Date? { try? Date(text, strategy: .iso8601) }
}

extension Error {
    public var localizedDescription: String {
        if let text = (self as? LocalizedError)?.errorDescription { return text }
        if let error = self as? POSIXError { return String(cString: strerror(error.code.rawValue)) }
        if let error = self as? CocoaError {
            let reason: String
            switch error.code {
            case .fileNoSuchFile, .fileReadNoSuchFile: reason = "there is no such file"
            case .fileReadNoPermission, .fileWriteNoPermission: reason = "permission denied"
            case .fileWriteFileExists: reason = "it exists already"
            case .fileWriteOutOfSpace: reason = "the disk is full"
            default: reason = error.underlying?.localizedDescription ?? "error \(error.code.rawValue)"
            }
            return [error.filePath ?? error.url?.path, reason].compactMap { $0 }.joined(separator: ": ")
        }
        return "The operation couldn’t be completed. (\(String(reflecting: Self.self)))"
    }
}

extension Data {
    public func range(of other: Data, in place: Range<Index>? = nil) -> Range<Index>? {
        let place = place ?? startIndex..<endIndex
        guard !other.isEmpty, place.count >= other.count else { return nil }
        let at = withUnsafeBytes { all in
            other.withUnsafeBytes { memmem(all.baseAddress! + (place.lowerBound - startIndex), place.count, $0.baseAddress!, $0.count).map { UnsafeRawPointer($0) - all.baseAddress! } }
        }
        return at.map { startIndex + $0..<startIndex + $0 + other.count }
    }
}
