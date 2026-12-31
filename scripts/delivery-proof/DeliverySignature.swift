// Offline research target. No app entry point, network capability or payment action.
import CryptoKit
import Foundation

enum DeliveryError: Error { case invalid, unavailable, rejected }

// Hash the three staged originals in their prescribed roles. The verifier
// independently checks the received files before it issues a challenge.
// Recheck the reviewed bytes before requesting a key operation.
struct ReviewedFiles {
    let before, clip, after: URL

    private func digest(_ file: URL) throws -> String {
        guard file.isFileURL, try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
        else { throw DeliveryError.invalid }
        let source = try FileHandle(forReadingFrom: file)
        defer { try? source.close() }
        var hash = SHA256()
        var nonempty = false
        while let chunk = try source.read(upToCount: 65536), !chunk.isEmpty {
            hash.update(data: chunk)
            nonempty = true
        }
        guard nonempty else { throw DeliveryError.invalid }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    func manifest() throws -> String {
        let hashes = try [before, clip, after].map(digest)
        guard Set(hashes).count == 3 else { throw DeliveryError.invalid }
        let roles = ["before photo", "during clip", "after photo"]
        let records = zip(roles, hashes).map { $0 + ":" + $1 }.joined(separator: "\n")
        return SHA256.hash(data: Data(records.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

// Freeze the review and the bytes together. An enrollment is a server-bound key
// ID for the current account, never an identity supplied by the proof submitter.
struct DeliveryReview: Codable {
    enum Purpose: String, Codable { case fileEvidence, acceptDelivery }
    let purpose: Purpose
    let signer, enrollment, job, vehicle, operation, assignment, payee: UUID
    let termsHash, evidenceHash, nonce: String
    let amountMinor: Int64
    let currency: String
    let starts, ends, issued, expires: Int64

    func bytes(at now: Int64) throws -> Data {
        guard starts > 0, starts < ends, starts <= issued, issued <= now, now < expires,
              expires - issued <= 90, amountMinor > 0, currency == "USD",
              [termsHash, evidenceHash, nonce].allSatisfy({ value in
                  value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
              }) else { throw DeliveryError.invalid }
        let ids = [signer, enrollment, job, vehicle, operation, assignment, payee]
        let fields = ["nuke.test.delivery.v1", purpose.rawValue] + ids.map { $0.uuidString.lowercased() }
        let facts = [termsHash, evidenceHash, nonce, String(amountMinor), currency,
                     String(starts), String(ends), String(issued), String(expires)]
        return Data((fields + facts).joined(separator: "\n").utf8)
    }
}

#if os(iOS)
import Security
import LocalAuthentication

/// No software-key fallback on iPhone. Creating a key is an explicit enrollment
/// step, separate from a signature. Only the public key may leave the device.
enum DeviceDeliveryKey {
    static func tag(_ account: UUID, _ enrollment: UUID) -> Data {
        Data("ag.nuke.test.delivery.\(account).\(enrollment)".utf8)
    }

    private static func publicBytes(_ key: SecKey) throws -> Data {
        guard let pub = SecKeyCopyPublicKey(key),
              let data = SecKeyCopyExternalRepresentation(pub, nil) as Data?,
              data.count == 65, data.first == 4 else { throw DeliveryError.unavailable }
        return data
    }

    static func enroll(account: UUID, enrollment: UUID) throws -> Data {
        guard SecureEnclave.isAvailable,
              let policy = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly,
                                                            [.privateKeyUsage, .biometryCurrentSet], nil)
        else { throw DeliveryError.unavailable }
        let attributes: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeySizeInBits: 256, kSecAttrTokenID: kSecAttrTokenIDSecureEnclave,
            kSecPrivateKeyAttrs: [
                kSecAttrApplicationTag: tag(account, enrollment),
                kSecAttrIsPermanent: true, kSecAttrAccessControl: policy
            ] as [CFString: Any]
        ]
        guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, nil) else { throw DeliveryError.rejected }
        return try publicBytes(key)
    }

    // Invoke off the main thread only after showing this exact, immutable review,
    // the payee, scope and evidence. The server verifies against its own enrollment.
    static func sign(_ review: DeliveryReview, files: ReviewedFiles, account: UUID, registeredPublicKey: Data) throws -> Data {
        guard SecureEnclave.isAvailable, account == review.signer else { throw DeliveryError.unavailable }
        guard try files.manifest() == review.evidenceHash else { throw DeliveryError.invalid }
        let bytes = try review.bytes(at: Int64(Date().timeIntervalSince1970))
        let context = LAContext()
        defer { context.invalidate() }
        context.touchIDAuthenticationAllowableReuseDuration = 0
        context.localizedFallbackTitle = ""
        let action = review.purpose == .fileEvidence ? "Sign work evidence" : "Accept delivery"
        let dollars = String(format: "%lld.%02lld", review.amountMinor / 100, review.amountMinor % 100)
        context.localizedReason = "\(action) · USD \(dollars) · job \(review.job.uuidString.prefix(8))"
        let query: [CFString: Any] = [
            kSecClass: kSecClassKey, kSecAttrKeyClass: kSecAttrKeyClassPrivate,
            kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom, kSecAttrTokenID: kSecAttrTokenIDSecureEnclave,
            kSecAttrApplicationTag: tag(account, review.enrollment), kSecReturnRef: true,
            kSecUseAuthenticationContext: context
        ]
        var match: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &match) == errSecSuccess,
              let item = match, CFGetTypeID(item) == SecKeyGetTypeID() else { throw DeliveryError.unavailable }
        let key = item as! SecKey
        guard try publicBytes(key) == registeredPublicKey,
              let signature = SecKeyCreateSignature(key, .ecdsaSignatureMessageX962SHA256,
                                                    bytes as CFData, nil) as Data? else { throw DeliveryError.rejected }
        _ = try review.bytes(at: Int64(Date().timeIntervalSince1970))
        return signature
    }
}
#endif
