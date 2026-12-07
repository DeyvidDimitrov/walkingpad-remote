import CommonCrypto
import CryptoKit
import Foundation

/// The 16-byte miIO device token. It is the only secret in the Wi-Fi path: whoever has it can
/// command the treadmill from the home LAN. It is never printed (see `description`).
public struct MiIOToken: Sendable, Equatable, CustomStringConvertible {
    let bytes: [UInt8]

    /// Accepts exactly 32 hex characters (surrounding whitespace ignored).
    public init?(hex: String) {
        let text = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count == 32 else { return nil }
        var out: [UInt8] = []
        out.reserveCapacity(16)
        var index = text.startIndex
        while index < text.endIndex {
            let next = text.index(index, offsetBy: 2)
            guard let byte = UInt8(text[index..<next], radix: 16) else { return nil }
            out.append(byte)
            index = next
        }
        bytes = out
    }

    public var description: String { "MiIOToken(<redacted>)" }
}

public struct MiIOHeader: Sendable, Equatable {
    public let length: UInt16
    public let deviceID: UInt32
    public let stamp: UInt32
}

public enum MiIOCodecError: Error, Sendable, Equatable {
    case tooShort
    case badMagic
    case lengthMismatch
    case checksumMismatch
    case decryptFailed
    case notJSON
}

/// miIO packet format, as implemented by python-miio `protocol.py` and verified on the owner's
/// `ksmb.walkingpad.v1` (HARDWARE_COMPATIBILITY.md §7):
///
///     0x2131 | length u16 | unknown u32 (0) | device id u32 | stamp u32 | checksum 16 | payload
///
/// key = MD5(token), iv = MD5(key ‖ token), payload = AES-128-CBC/PKCS#7(JSON ‖ NUL),
/// checksum = MD5(header[0..<16] ‖ token ‖ payload). A hello is 32 bytes with no payload.
enum MiIOCodec {

    static let magic: UInt16 = 0x2131
    static let headerLength = 32
    static let helloPacket: [UInt8] = [0x21, 0x31, 0x00, 0x20] + [UInt8](repeating: 0xFF, count: 28)

    static func md5(_ bytes: [UInt8]) -> [UInt8] {
        Array(Insecure.MD5.hash(data: bytes))
    }

    static func keyIV(_ token: MiIOToken) -> (key: [UInt8], iv: [UInt8]) {
        let key = md5(token.bytes)
        return (key, md5(key + token.bytes))
    }

    static func header(_ packet: [UInt8]) throws(MiIOCodecError) -> MiIOHeader {
        guard packet.count >= headerLength else { throw .tooShort }
        guard UInt16(packet[0]) << 8 | UInt16(packet[1]) == magic else { throw .badMagic }
        let length = UInt16(packet[2]) << 8 | UInt16(packet[3])
        guard Int(length) == packet.count else { throw .lengthMismatch }
        return MiIOHeader(length: length, deviceID: be32(packet, 8), stamp: be32(packet, 12))
    }

    static func buildRequest(payload: [UInt8], deviceID: UInt32, stamp: UInt32, token: MiIOToken) -> [UInt8] {
        let (key, iv) = keyIV(token)
        // Encryption of a valid key/iv cannot fail; an empty result would make the device ignore us.
        let encrypted = (try? aes(CCOperation(kCCEncrypt), payload, key: key, iv: iv)) ?? []
        var header: [UInt8] = []
        header.reserveCapacity(16)
        put16(&header, magic)
        put16(&header, UInt16(headerLength + encrypted.count))
        put32(&header, 0)
        put32(&header, deviceID)
        put32(&header, stamp)
        return header + md5(header + token.bytes + encrypted) + encrypted
    }

    /// Verifies the checksum with `token`, decrypts, and strips the trailing NULs.
    static func openReply(_ packet: [UInt8], token: MiIOToken) throws(MiIOCodecError) -> (MiIOHeader, [UInt8]) {
        let header = try header(packet)
        let encrypted = Array(packet[headerLength...])
        guard md5(Array(packet[0..<16]) + token.bytes + encrypted) == Array(packet[16..<32]) else {
            throw .checksumMismatch
        }
        let (key, iv) = keyIV(token)
        guard let plain = try? aes(CCOperation(kCCDecrypt), encrypted, key: key, iv: iv) else {
            throw .decryptFailed
        }
        var end = plain.count
        while end > 0 && plain[end - 1] == 0 { end -= 1 }
        return (header, Array(plain[0..<end]))
    }

    private static func aes(_ operation: CCOperation, _ input: [UInt8], key: [UInt8], iv: [UInt8]) throws -> [UInt8] {
        var output = [UInt8](repeating: 0, count: input.count + kCCBlockSizeAES128)
        var moved = 0
        let status = CCCrypt(operation, CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
                             key, key.count, iv, input, input.count, &output, output.count, &moved)
        guard status == kCCSuccess else { throw MiIOCodecError.decryptFailed }
        return Array(output[0..<moved])
    }

    private static func be32(_ b: [UInt8], _ i: Int) -> UInt32 {
        UInt32(b[i]) << 24 | UInt32(b[i + 1]) << 16 | UInt32(b[i + 2]) << 8 | UInt32(b[i + 3])
    }

    private static func put16(_ out: inout [UInt8], _ v: UInt16) {
        out += [UInt8(v >> 8), UInt8(v & 0xFF)]
    }

    private static func put32(_ out: inout [UInt8], _ v: UInt32) {
        out += [UInt8(v >> 24), UInt8(v >> 16 & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)]
    }
}

/// A minimal JSON value, so replies stay `Sendable` without `Any`.
public enum JSONValue: Sendable, Equatable, Decodable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null; return }
        if let v = try? c.decode(Bool.self) { self = .bool(v); return }
        if let v = try? c.decode(Double.self) { self = .number(v); return }
        if let v = try? c.decode(String.self) { self = .string(v); return }
        if let v = try? c.decode([JSONValue].self) { self = .array(v); return }
        self = .object(try c.decode([String: JSONValue].self))
    }

    var firstElement: JSONValue? {
        if case .array(let items) = self { return items.first }
        return nil
    }
}

/// One decoded miIO reply: `{"id": n, "result": …}` or `{"id": n, "error": {"code": c, "message": m}}`.
public struct MiIOReply: Sendable, Equatable, Decodable {
    public struct ErrorBody: Sendable, Equatable, Decodable {
        public let code: Int
        public let message: String
    }

    public let id: Int
    public let result: JSONValue?
    public let error: ErrorBody?

    /// `["ok"]`, `"ok"`, or an echo of a set value (`set_mode [1]` answers `[1]`, W-15).
    public var isAcknowledged: Bool {
        guard error == nil, let result else { return false }
        switch result {
        case .string(let s): return s == "ok"
        case .array(let items): return !items.isEmpty && !items.contains(.string("error"))
        default: return false
        }
    }

    static func decode(_ plaintext: [UInt8]) throws(MiIOCodecError) -> MiIOReply {
        do { return try JSONDecoder().decode(MiIOReply.self, from: Data(plaintext)) } catch { throw .notJSON }
    }
}
