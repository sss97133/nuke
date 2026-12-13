// macOS or simulator test driver only. A new ephemeral software key for each invocation.
// No Keychain operations or authentication prompts, including on the test host.
#if os(macOS) || targetEnvironment(simulator)
import CryptoKit
import Foundation

@main enum Replay {
    static func main() throws {
        let reviewData = FileHandle.standardInput.readDataToEndOfFile()
        let request = try JSONDecoder().decode(DeliveryReview.self, from: reviewData)
        let files = CommandLine.arguments.dropFirst().map { URL(fileURLWithPath: $0) }
        guard files.count == 3 else { throw DeliveryError.invalid }
        let reviewed = ReviewedFiles(before: files[0], clip: files[1], after: files[2])
        guard let digest = try? reviewed.manifest(), digest == request.evidenceHash else {
            FileHandle.standardOutput.write(Data(#"{"refused":true}"#.utf8))
            return
        }
        let bytes = try request.bytes(at: request.issued)
        let key = P256.Signing.PrivateKey()
        let sig = try key.signature(for: bytes)
        let reply = ["pub": key.publicKey.derRepresentation.base64EncodedString(),
                     "signature": sig.derRepresentation.base64EncodedString()]
        FileHandle.standardOutput.write(try JSONEncoder().encode(reply))
    }
}
#endif
