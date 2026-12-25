/// uvm only reads YAML: this stands in for the files that write it, which need a DateFormatter and a NumberFormatter.
public protocol NodeRepresentable {
    func represented() throws -> Node
}

extension Node: NodeRepresentable {
    public func represented() throws -> Node { self }
}

struct _YAMLCodingKey: CodingKey {
    var stringValue: String, intValue: Int?
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { (stringValue, self.intValue) = ("\(intValue)", intValue) }
    init(index: Int) { (stringValue, intValue) = ("Index \(index)", index) }
    static let `super` = _YAMLCodingKey(stringValue: "super")!
}
