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
        var format: JSONEncoder.OutputFormatting = []
        if options.contains(.prettyPrinted) { format.insert(.prettyPrinted) }
        if options.contains(.sortedKeys) { format.insert(.sortedKeys) }
        if options.contains(.withoutEscapingSlashes) { format.insert(.withoutEscapingSlashes) }
        encoder.outputFormatting = format
        return try encoder.encode(Loose(object))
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
        if let error = self as? CocoaError { return "\(error)" }
        return "The operation couldn’t be completed. (\(String(reflecting: Self.self)))"
    }
}

extension Data {
    public struct SearchOptions: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
    }
    public func range(of other: Data, options: SearchOptions = [], in place: Range<Index>? = nil) -> Range<Index>? {
        let place = place ?? startIndex..<endIndex
        guard !other.isEmpty, place.count >= other.count else { return nil }
        let at = withUnsafeBytes { all in
            other.withUnsafeBytes { memmem(all.baseAddress! + (place.lowerBound - startIndex), place.count, $0.baseAddress!, $0.count).map { UnsafeRawPointer($0) - all.baseAddress! } }
        }
        return at.map { startIndex + $0..<startIndex + $0 + other.count }
    }
}
