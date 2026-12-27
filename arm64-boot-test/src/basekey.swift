// Prints the key of an encrypted part of Apple's restore image. Its header names the public address where Apple gives the key out.
import CryptoKit
import Foundation

func fail(_ why: String) -> Never {
    FileHandle.standardError.write(Data("error: \(why)\n".utf8))
    exit(1)
}

func number(_ d: Data) -> Int { d.prefix(4).enumerated().reduce(0) { $0 | Int($1.element) << (8 * $1.offset) } }

guard CommandLine.arguments.count == 2, let file = FileHandle(forReadingAtPath: CommandLine.arguments[1]),
      let start = try? file.read(upToCount: 12), start.count == 12, start.prefix(4) == Data("AEA1".utf8),
      var rest = try? file.read(upToCount: min(number(Data(start.dropFirst(8))), 1 << 20)) else { fail("this isn't an encrypted archive") }
var fields: [String: Data] = [:]
while rest.count > 4 {
    let size = number(rest)
    guard size > 4, size <= rest.count else { break }
    let field = rest.dropFirst(4).prefix(size - 4)
    if let end = field.firstIndex(of: 0) { fields[String(decoding: field[..<end], as: UTF8.self)] = Data(field[(end + 1)...]) }
    rest = Data(rest.dropFirst(size))
}
struct Response: Decodable {
    let request: Data, wrapped: Data
    enum CodingKeys: String, CodingKey { case request = "enc-request", wrapped = "wrapped-key" }
}
guard let text = fields["com.apple.wkms.fcs-key-url"], let address = URL(string: String(decoding: text, as: UTF8.self)),
      address.scheme == "https", address.host == "wkms-public.apple.com", let sealed = fields["com.apple.wkms.fcs-response"],
      let response = try? JSONDecoder().decode(Response.self, from: sealed) else { fail("Apple gives out no key for this part") }
var pem: String?
for _ in 0..<3 where pem == nil { pem = try? String(contentsOf: address, encoding: .utf8) }
guard let pem else { fail("Apple's key server didn't answer") }
do {
    var opener = try HPKE.Recipient(privateKey: P256.KeyAgreement.PrivateKey(pemRepresentation: pem), ciphersuite: .P256_SHA256_AES_GCM_256,
                                    info: Data(), encapsulatedKey: response.request)
    print(try opener.open(response.wrapped).base64EncodedString())
} catch { fail("the key doesn't fit: \(error)") }
