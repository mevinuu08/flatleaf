#if canImport(CommonCrypto)
import Foundation
import CommonCrypto
#if canImport(Security)
import Security
#endif

/// Locks a PDF with a password: AES with a 256-bit key, as set down in ISO 32000-2 (security handler revision 6).
final class Locked: PdfLock {
    struct Failed: Error {}
    private let key: Data
    let id: Data
    /// The entry that tells a reader how to check the password and find the key. Its own text is never locked.
    let entry: String

    private static func bytes(_ n: Int) throws -> Data {
        var d = Data(count: n)
        guard d.withUnsafeMutableBytes({ SecRandomCopyBytes(kSecRandomDefault, n, $0.baseAddress!) }) == errSecSuccess else { throw Failed() }
        return d
    }

    /// Apple's own reader does not open a file whose password has anything but plain letters, numbers and signs in it, although the standard allows it.
    static func fits(_ password: String) -> Bool { !password.isEmpty && password.unicodeScalars.allSatisfy { (32...126).contains($0.value) } }

    init(_ password: String) throws {
        let pw = Data(password.precomposedStringWithCompatibilityMapping.utf8.prefix(127)), zero = Data(count: 16)
        key = try Self.bytes(32); id = try Self.bytes(16)
        let us = try Self.bytes(16), u = try Self.hash(pw, us.prefix(8), Data()) + us
        let ue = try Self.aes(key, Self.hash(pw, us.suffix(8), Data()), zero)
        // The owner's password is a random one that nobody knows, so the one that was typed is the only way in.
        let own = try Self.bytes(32), os = try Self.bytes(16), o = try Self.hash(own, os.prefix(8), u) + os
        let oe = try Self.aes(key, Self.hash(own, os.suffix(8), u), zero)
        // Everything is allowed once it is open: -4 sets every permission.
        let perms = try Data([0xFC, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x54, 0x61, 0x64, 0x62]) + Self.bytes(4)
        let pe = try Self.aes(perms, key, nil, CCOptions(kCCOptionECBMode))
        entry = "<</Filter/Standard/V 5/R 6/Length 256/P -4/U<\(u.hex)>/UE<\(ue.hex)>/O<\(o.hex)>/OE<\(oe.hex)>/Perms<\(pe.hex)>"
            + "/CF<</StdCF<</Type/CryptFilter/CFM/AESV3/AuthEvent/DocOpen/Length 32>>>>/StmF/StdCF/StrF/StdCF>>"
    }

    /// One stream or piece of text, locked. The first 16 bytes are its own random start value.
    func lock(_ d: Data) throws -> Data { let iv = try Self.bytes(16); return try iv + Self.aes(d, key, iv, CCOptions(kCCOptionPKCS7Padding)) }

    private static func aes(_ d: Data, _ k: Data, _ iv: Data?, _ how: CCOptions = 0) throws -> Data {
        var out = Data(count: d.count + kCCBlockSizeAES128), n = 0
        let room = out.count, key = [UInt8](k), start = iv.map { [UInt8]($0) }
        let ok = out.withUnsafeMutableBytes { o in d.withUnsafeBytes { i in CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), how, key, key.count, start, i.baseAddress, d.count, o.baseAddress, room, &n) } }
        guard ok == kCCSuccess else { throw Failed() }
        return out.prefix(n)
    }

    /// Algorithm 2.B: deliberately slow to work out, which makes guessing passwords slow too.
    private static func hash(_ pw: Data, _ salt: Data, _ u: Data) throws -> Data {
        func sha(_ kind: Int, _ d: Data) -> Data {
            let b = [UInt8](d), n = CC_LONG(b.count); var o = [UInt8](repeating: 0, count: [32, 48, 64][kind])
            switch kind { case 0: CC_SHA256(b, n, &o); case 1: CC_SHA384(b, n, &o); default: CC_SHA512(b, n, &o) }
            return Data(o)
        }
        var k = sha(0, pw + salt + u), i = 0
        while true {
            let part = pw + k + u; var all = Data(capacity: part.count * 64)
            for _ in 0..<64 { all.append(part) }
            let e = [UInt8](try aes(all, k.prefix(16), k.dropFirst(16).prefix(16)))
            k = sha(e.prefix(16).reduce(0) { $0 + Int($1) } % 3, Data(e))
            i += 1
            if i >= 64 && Int(e.last!) <= i - 32 { return k.prefix(32) }
        }
    }
}
#endif
