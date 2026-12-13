# Delivery approval replay

Run `node scripts/delivery-proof/replay.mjs` on macOS with Xcode, installed repository dependencies and PostgreSQL 17. Set `PG_BINDIR` for a non-Homebrew install. For an already booted Apple Silicon simulator, set `PROOF_SIMULATOR` to its UDID. Only synthetic requests go to the test process. The replay starts a private local PostgreSQL cluster on a Unix socket and removes that cluster on exit.

## What this exercises

The example uses a technician filing evidence and a different customer accepting a $300 delivery. Each signs a different purpose with a separate temporary key. Both sign the same operation, assignment, vehicle, payee, amount in cents, currency, terms hash, ordered proof digest and work interval. A fresh nonce, key enrollment, account and 90-second test lifetime bind the review. The signing challenge expires independently of the delivery window.

Swift signs a fixed sequence of UTF-8 fields separated by LF, without a trailing LF. It uses lowercase UUIDs, integer UTC seconds, decimal integers, fixed enumerations and lowercase hexadecimal SHA-256 digests and nonces. The verifier reconstructs these bytes from its own challenge. It verifies an X9.62 DER P-256 signature with SHA-256. A conditional PostgreSQL update consumes the nonce once, checks current state and rejects replay. The synthetic review contains no real uploads or financial records. The test only changes a disposable challenge record.

## What remains unproven

The iPhone adapter is outside the app target. It typechecks for the iOS SDK. The simulator and Mac exercise CryptoKit with ephemeral software keys. Neither calls enrollment or opens a real Keychain prompt. No key is created when submitting an approval. A lost enrollment requires recovery. The simulator fixture supplies trusted identities and enrollments, an artificial evidence digest and a simulated independent review. There is no live enrollment, authoritative verifier, payment authority or transfer.

Before any customer use, verify all of the following on an actual iPhone and the authoritative server.

1. Establish the person and their role on this job independently. Require recent account verification for enrollment and recovery. Confirm possession of the registered key under a fresh server challenge. Use separate controls for a new device or payee change. Authenticate the app instance separately if required. A public key alone carries no hardware assurance.
2. Show the exact server-generated operation, recipient, total, deadline, photos and clip before signing. Pin the accepted version, byte digests, capture and upload receipts, permission and verifier decisions. Match the session to a current party. The same account must never approve its own submission. Disputes or revisions invalidate both reviews.
3. Add a clear Face ID usage description in the target. Exercise cancellation, unavailable biometrics, changed enrollment, a lost device and key revocation. Test accessibility and account recovery separately. Never silently substitute the software test signer.
4. Serialize review changes, role and key revocation, dispute state and nonce use with the authoritative delivery transition. Recheck all dependencies at execution. Commit an immutable receipt with the decision. Any later funds instruction needs its own external idempotency and reconciliation controls. No part of this script initiates that step.

The Keychain constraints follow [Apple’s Secure Enclave guidance](https://developer.apple.com/documentation/security/protecting-keys-with-the-secure-enclave), [current biometric enrollment](https://developer.apple.com/documentation/security/secaccesscontrolcreateflags/biometrycurrentset) and [device-only passcode protection](https://developer.apple.com/documentation/security/ksecattraccessiblewhenpasscodesetthisdeviceonly). Server-side checks and challenge scope follow the [OWASP transaction authorization guidance](https://cheatsheetseries.owasp.org/cheatsheets/Transaction_Authorization_Cheat_Sheet.html).
