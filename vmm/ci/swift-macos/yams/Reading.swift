/// uvm only reads YAML: this stands in for the files that write it, which need a DateFormatter and a NumberFormatter.
public protocol NodeRepresentable {
    func represented() throws -> Node
}

extension Node: NodeRepresentable {
    public func represented() throws -> Node { self }
}
