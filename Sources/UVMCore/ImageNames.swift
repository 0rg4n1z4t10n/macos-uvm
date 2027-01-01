import Foundation

/// Images for Apple silicon go beside the Intel ones under their own tag, TAG-arm64, until one name holds both as an OCI index.
public enum ImageNames {
    public static let arm64Suffix = "-arm64"

    /// The tag with -arm64 at its end; a reference by digest stays as it is.
    public static func arm64(_ ref: ImageReference) -> ImageReference {
        guard ref.digest == nil else { return ref }
        let tag = ref.tag ?? "latest"
        if tag.hasSuffix(arm64Suffix) { return ref }
        var named = ref
        named.tag = tag + arm64Suffix
        return named
    }
}
