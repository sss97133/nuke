// SupabaseService.swift — auth + storage + vehicle_images writes.
//
// PORTED from apps/nuke-capture-mac/Sources/NukeCapture/SupabaseService.swift.
// The iOS relay records the uploader and capture evidence. The camera make
// establishes neither ownership nor who took the photo. Provenance tags:
// source = 'capture_relay_ios',
// exif_data.synced_by = 'capture-relay-ios'.
//
// Session persistence: supabase-swift's default AuthLocalStorage on Apple
// platforms is KeychainLocalStorage — sign in once, the session lives in the
// device Keychain and auto-refreshes.

import AuthenticationServices
import CryptoKit
import Foundation
import Supabase

/// The same allowlist is used for new inserts and for decoding staged rows from older builds.
/// In particular, never forward legacy owner_verified or documented_by_user_id claims.
struct VehicleImageRow: Codable {
    var id: UUID?                       // absent only on pre-receipt queue items
    let image_url: String               // public URL for pixel rows; "" sentinel for metadata-only (column is NOT NULL)
    let storage_path: String?           // nil for metadata-only rows (no object uploaded)
    let source: String                  // 'capture_relay_ios'
    let mime_type: String
    let file_name: String
    let file_size: Int                  // real original byte count (alibi substrate) even when pixels are skipped
    let is_external: Bool               // false — we hold the bytes
    let is_sensitive: Bool?             // withhold metadata-only rows from public gallery reads
    let ai_processing_status: String    // 'pending' (pixel) → INSERT trigger + drain cron; 'skipped' (metadata-only) → bypasses it
    let user_id: String                 // uploader only, even if the server defaults documented_by_user_id
    let latitude: Double?
    let longitude: Double?
    let taken_at: String?               // embedded EXIF DateTimeOriginal (raw truth), ISO-8601; falls back to creationDate only if EXIF date absent
    let file_hash: String?              // SHA-256 hex of the uploaded bytes (nil for metadata-only)
    let apple_ml_labels: [String]?      // on-device Apple Vision labels → feeds the server L2 gate (both row kinds)
    let exif_data: ExifData

    struct ExifData: Codable, Equatable {
        let uuid: String                // PHAsset.localIdentifier
        let original_filename: String
        let synced_by: String           // 'capture-relay-ios'
        let camera_make: String?        // TIFF Make (nil = stripped/foreign)
        let camera_model: String?       // TIFF Model
        let source_type: String         // PHAsset.sourceType description
    }

    /// There is no unique (uploader, source, asset, hash) index for unfiled photos. Use the
    /// existing primary key to serialize racing retries, including a lost INSERT response.
    /// Metadata-only keys use just the submitted metadata. No pixel digest leaves the phone.
    func identified() throws -> Self {
        var row = self
        row.id = nil
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let key = try file_hash.map { try encoder.encode([user_id, source, exif_data.uuid, $0]) }
            ?? encoder.encode(row)
        var bytes = SHA256.hash(data: Data("nuke.ios.capture.v1/".utf8) + key)
            .withUnsafeBytes { $0.loadUnaligned(as: uuid_t.self) }
        bytes.6 = (bytes.6 & 0x0f) | 0x80  // UUIDv8, SHA-256
        bytes.8 = (bytes.8 & 0x3f) | 0x80
        row.id = UUID(uuid: bytes)
        guard id == nil || id == row.id else { throw ImageLandingError.invalidSource }
        return row
    }
}

enum ImageLandingError: LocalizedError {
    case accountChanged, invalidSource, unconfirmed
    var errorDescription: String? {
        switch self {
        case .accountChanged: return "Upload waiting for the original account."
        case .invalidSource: return "The staged photo does not match its upload."
        case .unconfirmed: return "The server did not confirm this capture. It remains pending."
        }
    }
}

/// Metadata carried from PhotoKit to the upload.
struct PhotoMeta {
    let assetIdentifier: String
    let filename: String
    let creationDate: Date?
    let exifCaptureDate: Date?          // embedded EXIF DateTimeOriginal — the raw truth; preferred over creationDate
    let latitude: Double?
    let longitude: Double?
    let cameraMake: String?             // from TIFF EXIF
    let cameraModel: String?
    let sourceType: String              // PHAsset.sourceType description
}

enum SupabaseService {
    /// Anon-key client: all writes ride the signed-in user's JWT, RLS scopes
    /// storage objects and rows to that user. Never the service-role key.
    static let client: SupabaseClient = {
        #if DEBUG
        // UI tests: an in-process fixture backend on a fake host; nothing reaches production.
        if FixtureBackend.isActive {
            return SupabaseClient(supabaseURL: FixtureBackend.baseURL, supabaseKey: "fixture-anon-key", options: FixtureBackend.clientOptions)
        }
        #endif
        return SupabaseClient(
            supabaseURL: Config.supabaseURL,
            supabaseKey: Config.supabaseAnonKey,
            // Opt into the SDK's corrected initial-session behavior (supabase-swift
            // PR #822): always emit the locally stored session on startup, even if
            // expired (the SDK refreshes on first authenticated call). Silences the
            // runtime reportIssue warning. SessionStore already tolerates an expired
            // session, so no isExpired gating is needed here.
            options: SupabaseClientOptions(
                auth: SupabaseClientOptions.AuthOptions(emitLocalSessionAsInitialSession: true),
                global: .init(session: LibraryPhotoGuard.session)
            )
        )
    }()

    // ─── Auth ────────────────────────────────────────────────────────────────

    /// Signed-in user id, if a Keychain session exists (possibly expired —
    /// the SDK refreshes on first authenticated call).
    static var currentUserId: String? {
        #if DEBUG
        if FixtureBackend.isActive { return FixtureBackend.userId }
        #endif
        return client.auth.currentUser?.id.uuidString.lowercased()
    }

    static var currentUserEmail: String? {
        client.auth.currentUser?.email
    }

    static func signIn(email: String, password: String) async throws {
        try await client.auth.signIn(email: email, password: password)
    }

    /// Create a new account with email/password. Sign-in IS sign-up on the
    /// server (a handle_new_user() trigger auto-creates the profile on first
    /// auth), so the client only needs to call signUp — no separate
    /// profile-creation step. Depending on the Supabase project's email-
    /// confirmation setting, the user may be signed in immediately (confirm
    /// disabled) or must confirm via email first; SessionStore observes the
    /// auth change either way.
    static func signUp(email: String, password: String) async throws {
        try await client.auth.signUp(email: email, password: password)
    }

    /// "Forgot password?": asks for an email with a link to choose a new password on nuke.ag. Not the SDK's
    /// `resetPasswordForEmail`: that adds a code challenge only this phone could answer, and the link opens in a browser.
    nonisolated static func passwordResetRequest(email: String) -> URLRequest {
        var url = URLComponents(url: Config.supabaseURL.appendingPathComponent("auth/v1/recover"), resolvingAgainstBaseURL: false)!
        // Already encoded: `queryItems` would leave the inner "?" as it is.
        url.percentEncodedQueryItems = [URLQueryItem(name: "redirect_to", value: "https%3A%2F%2Fnuke.ag%2Freset-password%3Ffrom%3Dapp")]
        var request = URLRequest(url: url.url!)
        request.httpMethod = "POST"
        request.setValue(Config.supabaseAnonKey, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONEncoder().encode(["email": email])
        return request
    }

    /// Sends it and returns what to tell the person.
    static func sendPasswordReset(email: String) async -> String {
        #if DEBUG
        if FixtureBackend.isActive { return passwordResetNote(status: nil) }   // UI tests never reach production
        #endif
        let reply = try? await URLSession.shared.data(for: passwordResetRequest(email: email))
        return passwordResetNote(status: (reply?.1 as? HTTPURLResponse)?.statusCode)
    }

    nonisolated static func passwordResetNote(status: Int?) -> String {
        switch status {
        case 200?: return "If that address has an account, a reset link is on its way."
        case 429?: return "Too many links were asked for. Try again in an hour."
        default: return "The link couldn't be sent. Try again, or write to support@nuke.ag."
        }
    }

    // ─── Third-party OAuth (Google, GitHub) ──────────────────────────────────
    //
    // supabase-swift's signInWithOAuth(provider:redirectTo:configure:) drives
    // an ASWebAuthenticationSession to the provider's consent page and back
    // through the redirect URL, then exchanges the result for a session (PKCE
    // flow). Both providers are gated behind Config flags (default OFF) until
    // the corresponding Supabase auth provider is enabled and
    // Config.oauthRedirectURL is in the project's redirect allow-list — see
    // the Config flag docs for the full runtime dependency.

    /// Sign in with Google via the hosted OAuth consent flow.
    static func signInWithGoogle() async throws {
        try await client.auth.signInWithOAuth(
            provider: .google,
            redirectTo: Config.oauthRedirectURL
        )
    }

    /// Sign in with GitHub via the hosted OAuth consent flow.
    static func signInWithGitHub() async throws {
        try await client.auth.signInWithOAuth(
            provider: .github,
            redirectTo: Config.oauthRedirectURL
        )
    }

    /// Sign in with Apple — exchanges the ASAuthorizationAppleIDCredential's
    /// identity token for a Supabase session (supabase-swift 2.x
    /// `signInWithIdToken`, verified against the 2.47.0 checkout).
    ///
    /// `nonce` is the RAW nonce whose SHA-256 hash was set on the
    /// ASAuthorizationAppleIDRequest — Apple embeds the hash in the ID
    /// token's `nonce` claim and GoTrue re-hashes this raw value to compare
    /// (replay protection). Server-side this only needs the app's bundle id
    /// (ag.nuke.capture) listed in the Apple provider's Client IDs — no
    /// Services ID / secret needed for the native flow. See
    /// apps/SIGN_IN_WITH_APPLE_SETUP.md.
    static func signInWithApple(idToken: String, nonce: String) async throws {
        try await client.auth.signInWithIdToken(
            credentials: OpenIDConnectCredentials(
                provider: .apple,
                idToken: idToken,
                nonce: nonce
            )
        )
    }

    /// Signs out this phone only; the SDK's default would also end the person's sessions on nuke.ag and other phones.
    static func signOut() async throws {
        try await client.auth.signOut(scope: .local)
    }

    // ─── Account deletion (App Store rule 5.1.1(v)) ──────────────────────────
    //
    // Apple requires apps with account creation/sign-in to offer in-app
    // account DELETION (not just deactivation). The client cannot delete an
    // auth.users row with the anon key — deletion is server authority. This
    // calls a `request_account_deletion` RPC, which the server must implement
    // (SECURITY DEFINER function or edge function that deletes/queues the
    // signed-in user's account and data).
    //
    // ⚠ If that RPC does not exist in production yet, this throws a PostgREST
    // "function not found" error, which the UI surfaces verbatim. Creating it
    // is a PRE-SUBMISSION TODO — see apps/APP_STORE_LAUNCH.md §2. We do NOT
    // invent server behavior here; the app only makes the documented call.
    static func requestAccountDeletion() async throws {
        try await client.rpc("request_account_deletion").execute()
        // Server accepted the deletion request — drop the local session too.
        try await client.auth.signOut()
    }

    // ─── Confirmed sites → prod user_sites (owner-ALL RLS) ───────────────────
    //
    // Ignition's confirmed sites sync to public.user_sites so the user's
    // grants are visible server-side. The device-local SiteStore stays the
    // cache and the actual upload gate; this write failing never blocks the
    // flow (logged, retried implicitly next ignition — the table tolerates
    // re-inserts, rows are owner-scoped).

    private struct UserSiteRow: Encodable {
        let user_id: String
        let name: String
        let lat: Double
        let lon: Double
        let radius_m: Int
        let source: String
        let confirmed_at: String
    }

    /// Fetch the signed-in user's confirmed sites from the server.
    /// RLS scopes the SELECT to the current user — no explicit user_id filter needed.
    /// Returns nil on error: the caller keeps its local store and may ask again.
    static func fetchUserSites() async -> [Site]? {
        do {
            struct ServerSiteRow: Decodable {
                let name: String
                let lat: Double
                let lon: Double
                let radius_m: Int
            }
            let rows: [ServerSiteRow] = try await client
                .from("user_sites")
                .select("name, lat, lon, radius_m")
                .execute()
                .value
            return rows.map { Site(name: $0.name, latitude: $0.lat, longitude: $0.lon, radiusMeters: Double($0.radius_m)) }
        } catch {
            NSLog("NukeCapture: fetchUserSites failed: %@", String(describing: error))
            return nil
        }
    }

    static func pushUserSite(_ site: Site) async {
        guard let userId = currentUserId else { return }   // explore/debug: no JWT, no row
        let row = UserSiteRow(
            user_id: userId,
            name: site.name,
            lat: site.latitude,
            lon: site.longitude,
            radius_m: Int(site.radiusMeters.rounded()),
            source: "ignition",
            confirmed_at: isoFormatter.string(from: Date())
        )
        do {
            try await client.from("user_sites").insert(row).execute()
        } catch {
            NSLog("NukeCapture: user_sites insert failed: %@", String(describing: error))
        }
    }

    // ─── Organization membership (the contributor path) ─────────────────────
    //
    // organization_contributors is the LIVE user↔org membership table (role +
    // status='active'). vehicle_images RLS already lets any authed user attach
    // an image to any vehicle, so an org contributor needs NO server change to
    // upload — this read only tells the app whether this device is contributing
    // to an org pool, i.e. whether to run the CONTRIBUTOR safety gate
    // (VisionEngine.contributorVerdict) before uploads leave the phone.

    struct OrgMembership: Decodable, Sendable {
        let organization_id: String
        let role: String
        let status: String
    }

    /// Active org memberships for the signed-in user. Explicitly filtered by
    /// user_id (never relies on RLS alone). [] when not signed in or on error —
    /// the caller treats empty as "not a contributor; owner-mode rules apply".
    static func fetchActiveOrgMemberships() async -> [OrgMembership] {
        guard let userId = currentUserId else { return [] }
        do {
            return try await client
                .from("organization_contributors")
                .select("organization_id, role, status")
                .eq("user_id", value: userId)
                .eq("status", value: "active")
                .execute()
                .value
        } catch {
            NSLog("NukeCapture: fetchActiveOrgMemberships failed: %@", String(describing: error))
            return []
        }
    }

    // Repair photo dates only. A metadata receipt has no original to compare.
    // Keep its deliberately reduced precision and any withheld location intact.
    struct ReconcileTarget: Decodable, Sendable {
        let id: UUID
        let user_id, file_hash, image_url, storage_path, file_name: String
        let file_size: Int
        let asset: String
        let taken_at: String?

        func matches(user: String, data: Data) -> Bool {
            !user.isEmpty && user_id == user && !asset.isEmpty && file_size > 0 && data.count == file_size
                && !file_name.isEmpty && !image_url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && storage_path == Config.storagePath(userId: user, sha256: file_hash, filename: file_name)
                && file_hash == SupabaseService.sha256Hex(data)
        }
    }

    private static func currentOriginal(_ query: PostgrestFilterBuilder, user: String) -> PostgrestFilterBuilder {
        query.eq("user_id", value: user)
            .eq("source", value: Config.sourceTag)
            .eq("exif_data->>synced_by", value: Config.syncedByTag)
            .eq("is_sensitive", value: false)
            .eq("is_external", value: false)
            .eq("is_superseded", value: false)
            .is("superseded_by", value: nil)
            .is("superseded_at", value: nil)
            .neq("image_url", value: "")
            .not("file_hash", operator: .is, value: "null")
            .not("storage_path", operator: .is, value: "null")
            .not("file_name", operator: .is, value: "null")
            .not("exif_data->>uuid", operator: .is, value: "null")
            .gt("file_size", value: 0)
    }

    static func fetchReconcileTargets(user: String, limit: Int = 5000,
                                      using client: SupabaseClient = client,
                                      currentUser: () -> String? = { currentUserId }) async throws -> [ReconcileTarget] {
        guard currentUser() == user else { throw ImageLandingError.accountChanged }
        let query = client.from("vehicle_images")
            .select("id,user_id,file_hash,image_url,storage_path,file_name,file_size,asset:exif_data->>uuid,taken_at")
        let rows: [ReconcileTarget] = try await currentOriginal(query, user: user)
            .order("created_at", ascending: true).limit(limit).execute().value
        guard currentUser() == user else { throw ImageLandingError.accountChanged }
        return rows.filter { $0.user_id == user && !$0.asset.isEmpty && !$0.image_url.isEmpty }
    }

    /// Check the exact file and guard against a change between lookup and repair.
    /// No returned row means the correction was never confirmed.
    static func reconcilePhoto(_ target: ReconcileTarget, original: Data, takenAt: Date,
                               using client: SupabaseClient = client,
                               currentUser: () -> String? = { currentUserId }) async throws -> Bool {
        guard currentUser() == target.user_id else { throw ImageLandingError.accountChanged }
        guard target.matches(user: target.user_id, data: original) else { throw ImageLandingError.invalidSource }
        if let prior = target.taken_at,
           (isoFormatter.date(from: prior) ?? ISO8601DateFormatter().date(from: prior)) == takenAt { return false }
        let stamp = isoFormatter.string(from: takenAt)
        let query = try client.from("vehicle_images").update(["taken_at": stamp])
        let repair = currentOriginal(query, user: target.user_id)
            .eq("id", value: target.id.uuidString)
            .eq("exif_data->>uuid", value: target.asset)
            .eq("file_hash", value: target.file_hash)
            .eq("storage_path", value: target.storage_path)
            .eq("image_url", value: target.image_url)
            .eq("file_size", value: target.file_size)
        if let prior = target.taken_at { _ = repair.eq("taken_at", value: prior) }
        else { _ = repair.is("taken_at", value: nil) }
        struct Result: Decodable { let id: UUID; let taken_at: String }
        try Task.checkCancellation()
        guard currentUser() == target.user_id else { throw ImageLandingError.accountChanged }
        let result: [Result] = try await repair.select("id,taken_at").execute().value
        guard currentUser() == target.user_id else { throw ImageLandingError.accountChanged }
        guard result.count == 1, result[0].id == target.id,
              let verified = isoFormatter.date(from: result[0].taken_at) ?? ISO8601DateFormatter().date(from: result[0].taken_at),
              verified == isoFormatter.date(from: stamp) else { throw ImageLandingError.unconfirmed }
        return true
    }

    // ─── Cloud BYOK verdict → escalated DOWN to the local store ──────────────
    // The rich prod analysis (narrative/intent/scene/phase) joined to a device photo
    // by the EXACT uuid bridge: exif_data.uuid == PHAsset.localIdentifier. Read-only,
    // owner-gated RPC (get_owner_image_verdicts) that PROJECTS the verdict — no
    // jsonb-blob egress, no storage re-download (HARD_RULES §6). The caller caches the
    // result in LocalStore so the back-of-the-photo renders it OFFLINE. The analysis
    // already ran in prod; this just brings it down. Nothing re-computes.

    struct CloudVerdict: Decodable, Sendable {
        let local_uuid: String
        let vehicle_id: String?
        let narrative: String?
        let intent: String?
        let scene_type: String?
        let confidence: Double?
        let build_phase: String?
        let agent_model: String?
        let analyzed_at: String?   // ISO8601 (fractional sec); parse via verdictDate()
    }

    /// Parse a verdict's `analyzed_at` (e.g. "2026-06-25T19:49:52.139Z"). Independent of
    /// the SDK's Postgres-date strategy — the field decodes as a plain String.
    static func verdictDate(_ s: String?) -> Date? {
        guard let s else { return nil }
        return isoFormatter.date(from: s)
    }

    /// BYOK verdicts for a batch of device photos (keyed by localIdentifier). Returns
    /// only those that HAVE a verdict in prod. NIL means we could not check (no session
    /// / offline / error) — distinct from [] ("checked, none analyzed"); the backfill
    /// marks a photo "checked" only on a non-nil result, so offline never burns a check.
    static func fetchCloudVerdicts(forLocalIdentifiers ids: [String]) async -> [CloudVerdict]? {
        guard !ids.isEmpty else { return [] }
        guard currentUserId != nil, await PhotoSharing.shared.allowsLibrary() else { return nil }
        do {
            return try await client
                .rpc("get_owner_image_verdicts", params: ["p_uuids": ids])
                .execute()
                .value
        } catch {
            NSLog("NukeCapture: fetchCloudVerdicts failed: %@", String(describing: error))
            return nil
        }
    }

    // ─── Owner correction — recategorize a misattributed image (the operating verb) ──
    // The owner's "this isn't that truck" is the highest-trust signal there is, and the
    // scarce one (rare, but gold as training data). It FORKS, never hides: relink_testimony
    // supersedes the binding to the target vehicle, keeps lineage, and logs an audit row.
    // Owner-gated (the owner taps it, p_actor_user_id = currentUserId). Target must already
    // exist — the new-profile fork is a separate path (create_vehicle, pending).

    /// A garage vehicle as a relink target (the chooser unit). Mirrors get_user_garage.
    struct RelinkTarget: Decodable, Identifiable, Sendable {
        let vehicle_id: String
        let year: Int?
        let make: String?
        let model: String?
        let image_url: String?
        let relationship: String?
        var id: String { vehicle_id }
    }

    /// The owner's garage (built + owned + past), for the "move it to…" chooser.
    static func fetchGarage() async -> [RelinkTarget] {
        guard let uid = currentUserId else { return [] }
        do {
            return try await client
                .rpc("get_user_garage", params: ["p_user_id": uid])
                .execute()
                .value
        } catch {
            NSLog("NukeCapture: fetchGarage failed: %@", String(describing: error))
            return []
        }
    }

    private struct RelinkParams: Encodable {
        let p_observation_type: String
        let p_observation_id: String
        let p_target_vehicle_id: String
        let p_reason: String
        let p_actor_user_id: String
    }

    /// Move one image to the correct vehicle (owner correction). Throws on failure so
    /// the UI can show "didn't move" rather than a false success.
    static func relinkImage(imageId: String, toVehicleId: String, reason: String) async throws {
        guard let uid = currentUserId else {
            throw NSError(domain: "NukeCapture", code: 401,
                          userInfo: [NSLocalizedDescriptionKey: "not signed in"])
        }
        _ = try await client
            .rpc("relink_testimony", params: RelinkParams(
                p_observation_type: "image",
                p_observation_id: imageId.lowercased(),
                p_target_vehicle_id: toVehicleId.lowercased(),
                p_reason: reason,
                p_actor_user_id: uid))
            .execute()
    }

    // ─── Owner creates a new vehicle profile (the white-truck fork) ───────────────
    // The same shape api-v1-vehicles' POST writes: owner_id = the authed user, set
    // server-side by RLS. An owner-initiated create (the owner taps "it's a vehicle I
    // don't have yet") — the explicit signal an ownership op requires. Direct client
    // insert under RLS, the proven write pattern this app already uses.

    private struct NewVehicle: Encodable {
        let year: Int?
        let make: String?
        let model: String?
        let owner_id: String
        let is_public: Bool
    }
    private struct CreatedVehicle: Decodable { let id: String }

    /// Create a vehicle owned by the current user; returns its id. Requires at least
    /// one of year/make/model (mirrors the api-v1-vehicles contract).
    static func createVehicle(year: Int?, make: String?, model: String?) async throws -> String {
        guard let uid = currentUserId else {
            throw NSError(domain: "NukeCapture", code: 401,
                          userInfo: [NSLocalizedDescriptionKey: "not signed in"])
        }
        let row: CreatedVehicle = try await client
            .from("vehicles")
            .insert(NewVehicle(year: year, make: make, model: model, owner_id: uid, is_public: false))
            .select("id")
            .single()
            .execute()
            .value
        return row.id
    }

    // ─── Upload + insert (one photo) ─────────────────────────────────────────

    private static let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    static func mimeType(forFilename name: String) -> String {
        switch (name as NSString).pathExtension.lowercased() {
        case "png": return "image/png"
        case "heic": return "image/heic"
        case "webp": return "image/webp"
        default: return "image/jpeg"     // jpg/jpeg and the fallback
        }
    }

    /// Upload original bytes to storage, then insert the vehicle_images row.
    /// Mirrors the Mac relay: a storage "already exists" is tolerated (re-runs
    /// after a partial failure must be able to re-insert the row; and the Mac
    /// relay may have already uploaded the same iCloud photo to the same path).
    /// `uploadPixels == false` ⇒ METADATA-ONLY: the storage upload is skipped
    /// entirely (no bytes leave the phone, no public object created) and the row
    /// carries only the EXIF alibi signal. The on-device triage (owner mode) and
    /// the contributor firewall both decide this before calling.
    /// `appleMLLabels` is sent on BOTH paths so the server L2 vision gate stops
    /// being starved of the cheap on-device classification it needs.
    /// True when the server refused who we are, not this photo: a rejected or expired session, or
    /// a key the gateway no longer accepts ("Legacy API keys are disabled", 2026-10-14). A pass
    /// that hits one stops, instead of reading and failing every remaining original.
    nonisolated static func isAuthFailure(_ error: Error) -> Bool {
        if error is AuthError { return true }
        if let e = error as? HTTPError { return e.response.statusCode == 401 }
        if let e = error as? PostgrestError {
            if e.code == "PGRST301" || e.code == "PGRST302" { return true }
            return e.message.lowercased().contains("jwt")
        }
        if let e = error as? StorageError {
            if e.statusCode == "401" { return true }
            let m = e.message.lowercased()
            return m.contains("jwt") || m.contains("api key")
        }
        return false
    }

    static func uploadPhoto(data: Data, meta: PhotoMeta, userId: String,
                            uploadPixels: Bool, appleMLLabels: [String], using client: SupabaseClient = client,
                            currentUser: () -> String? = { currentUserId }) async throws -> String? {
        guard currentUser() == userId else { throw ImageLandingError.accountChanged }
        let mime = mimeType(forFilename: meta.filename)

        // Metadata-only defaults: no object, empty-string URL sentinel (the
        // image_url column is NOT NULL in prod; "" passes the url_scheme check),
        // and ai_processing_status='skipped' so the INSERT trigger / orchestrator
        // queue (which require 'pending' AND a non-null image_url) skip it.
        var fileHash: String? = nil

        if uploadPixels {
            // SHA-256 of the bytes, lowercase hex: it names the object, so it comes first.
            let hash = sha256Hex(data)
            let path = Config.storagePath(userId: userId, sha256: hash, filename: meta.filename)
            do {
                try await client.storage
                    .from(Config.storageBucket)
                    .upload(path, data: data, options: FileOptions(contentType: mime, upsert: false))
            } catch let error as StorageError {
                // Only an existing object at this content-addressed path permits the row attempt.
                guard UploadResponseClass.existingObject(status: Int(error.statusCode ?? ""),
                                                         code: error.error, message: error.message) else { throw error }
            }
            fileHash = hash
        }

        let row = try buildImageRow(meta: meta, userId: userId, byteCount: data.count,
                                    sha256: fileHash, appleMLLabels: appleMLLabels, using: client)
        try await insertImageRow(row, using: client, currentUser: currentUser)
        // Operational byte acknowledgement only. The subject reader still resolves an exact,
        // current own image row and its privacy gate before requesting any visual analysis.
        return fileHash
    }

    nonisolated static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// The vehicle_images row for one photo. With `sha256` the row names the object the bytes will
    /// (or did) land on and enters the analysis pipeline ('pending'); without it the row is the
    /// metadata-only alibi ('skipped', empty URL sentinel). One builder for the inline path and the
    /// background queue, so both insert the same shape.
    static func buildImageRow(meta: PhotoMeta, userId: String, byteCount: Int, sha256: String?,
                              appleMLLabels: [String], using client: SupabaseClient = client) throws -> VehicleImageRow {
        let mime = mimeType(forFilename: meta.filename)
        var imageURL = ""
        var storagePath: String? = nil
        if let sha256 {
            let path = Config.storagePath(userId: userId, sha256: sha256, filename: meta.filename)
            imageURL = try client.storage.from(Config.storageBucket).getPublicURL(path: path).absoluteString
            storagePath = path
        }
        return try VehicleImageRow(
            image_url: imageURL,
            storage_path: storagePath,
            source: Config.sourceTag,
            mime_type: mime,
            file_name: meta.filename,
            file_size: byteCount,
            is_external: false,
            is_sensitive: sha256 == nil ? true : nil,
            ai_processing_status: sha256 == nil ? "skipped" : "pending",
            user_id: userId,
            latitude: meta.latitude,
            longitude: meta.longitude,
            taken_at: (meta.exifCaptureDate ?? meta.creationDate).map { isoFormatter.string(from: $0) },
            file_hash: sha256,
            apple_ml_labels: appleMLLabels.isEmpty ? nil : appleMLLabels,
            exif_data: .init(
                uuid: meta.assetIdentifier,
                original_filename: meta.filename,
                synced_by: Config.syncedByTag,
                camera_make: meta.cameraMake,
                camera_model: meta.cameraModel,
                source_type: meta.sourceType
            )
        ).identified()
    }

    private static func receipts(_ query: PostgrestBuilder) async throws -> [ImageReceipt] {
        do { return try await query.execute().value }
        catch is DecodingError { throw ImageLandingError.unconfirmed }
    }

    /// Proof of this appearance only. Filing, authorship and analysis have their own gates.
    /// Require explicit JSON nulls for missing pixels and successor fields, never a partial reply.
    private struct ImageReceipt: Decodable {
        static let fields = "id,user_id,source,exif_data,file_hash,image_url,storage_path,is_superseded,superseded_at,superseded_by,is_sensitive,is_external,vehicle_id"
        static let metadata = ",ai_processing_status,file_name,file_size,mime_type,taken_at,latitude,longitude,apple_ml_labels"
        let id: UUID
        let user_id, source, image_url: String
        let exif_data: VehicleImageRow.ExifData
        let file_hash, storage_path, superseded_at, superseded_by: AnyJSON
        let is_superseded, is_sensitive, is_external: Bool
        let vehicle_id: AnyJSON
        let ai_processing_status, file_name, mime_type, taken_at: String?
        let file_size: Int?
        let latitude, longitude: Double?
        let apple_ml_labels: [String]?

        func matches(_ row: VehicleImageRow, legacy: Bool) -> Bool {
            guard (legacy || id == row.id), !is_superseded, superseded_at == .null, superseded_by == .null,
                  !is_external, user_id == row.user_id, source == row.source,
                  exif_data.uuid == row.exif_data.uuid, image_url == row.image_url else { return false }
            if let hash = row.file_hash {
                return !is_sensitive && file_hash == .string(hash) && storage_path.stringValue == row.storage_path
            }
            // Older unfiled metadata predated the sensitive flag. It can prevent a replay,
            // but a new insert or retry must retain the explicit privacy flag.
            return (is_sensitive || (legacy && id != row.id)) && vehicle_id == .null && file_hash == .null && storage_path == .null
                && image_url.isEmpty && ai_processing_status == "skipped" && exif_data == row.exif_data
                && file_name == row.file_name && file_size == row.file_size && mime_type == row.mime_type
                && apple_ml_labels == row.apple_ml_labels && Self.sameTime(taken_at, row.taken_at)
                && Self.sameCoordinate(latitude, row.latitude) && Self.sameCoordinate(longitude, row.longitude)
        }

        // Postgres returns timestamptz in its own zone/precision and stores coordinates at scale 8.
        private static func sameTime(_ a: String?, _ b: String?) -> Bool {
            guard let a, let b else { return a == b }
            guard let date = isoFormatter.date(from: a) ?? ISO8601DateFormatter().date(from: a) else { return false }
            return date == isoFormatter.date(from: b)
        }

        private static func sameCoordinate(_ a: Double?, _ b: Double?) -> Bool {
            a == b.map { ($0 * 1e8).rounded() / 1e8 }
        }
    }

    /// Old queue items and filename/size cache hits predate stable IDs. Check the actual asset
    /// before sending anything. An existing but changed or withdrawn row cannot authorize a replay.
    static func previouslyLanded(_ row: VehicleImageRow, using client: SupabaseClient = client,
                                 currentUser: () -> String? = { currentUserId }) async throws -> Bool {
        guard currentUser() == row.user_id else { throw ImageLandingError.accountChanged }
        let fields = ImageReceipt.fields + (row.file_hash == nil ? ImageReceipt.metadata : "")
        let rows = try await receipts(client.from("vehicle_images").select(fields)
            .eq("user_id", value: row.user_id).eq("source", value: row.source)
            .eq("exif_data->>uuid", value: row.exif_data.uuid).limit(2))
        guard currentUser() == row.user_id else { throw ImageLandingError.accountChanged }
        if rows.isEmpty { return false }
        guard rows.count == 1, rows[0].matches(row, legacy: true) else { throw ImageLandingError.unconfirmed }
        return true
    }

    private static func validatedImageRow(_ staged: VehicleImageRow, using client: SupabaseClient) throws -> VehicleImageRow {
        let row = try staged.identified()
        guard row.source == Config.sourceTag, !row.exif_data.uuid.isEmpty, !row.is_external,
              row.exif_data.synced_by == Config.syncedByTag else { throw ImageLandingError.invalidSource }
        if let hash = row.file_hash {
            let path = Config.storagePath(userId: row.user_id, sha256: hash, filename: row.file_name)
            let url = try client.storage.from(Config.storageBucket).getPublicURL(path: path)
            guard row.storage_path == path, row.image_url == url.absoluteString,
                  row.ai_processing_status == "pending", row.is_sensitive != true,
                  hash.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil
            else { throw ImageLandingError.invalidSource }
        } else {
            guard row.image_url.isEmpty, row.storage_path == nil, row.ai_processing_status == "skipped",
                  row.is_sensitive == true else { throw ImageLandingError.invalidSource }
        }
        return row
    }

    /// Storage succeeded, but suspension can lose several INSERT responses at once. A single
    /// RLS read can recover their exact receipts. Pre-ID items still need the legacy check.
    static func confirmedStoredUploads(_ items: [UploadItem], userID: String, using client: SupabaseClient = client,
                                       currentUser: () -> String? = { currentUserId }) async throws -> [UploadItem] {
        guard currentUser() == userID else { throw ImageLandingError.accountChanged }
        let staged = items.compactMap { item -> (UploadItem, VehicleImageRow, UUID)? in
            guard item.state == .uploaded, item.userID == userID,
                  let payload = try? item.stagedRow(), let id = payload.id,
                  let row = try? validatedImageRow(payload, using: client) else { return nil }
            return (item, row, id)
        }
        guard !staged.isEmpty else { return [] }
        let rows = try await receipts(client.from("vehicle_images").select(ImageReceipt.fields)
            .eq("user_id", value: userID).eq("source", value: Config.sourceTag)
            .in("id", values: staged.map { $0.2.uuidString }))
        guard currentUser() == userID else { throw ImageLandingError.accountChanged }
        let byID = Dictionary(grouping: rows, by: \.id)
        return staged.compactMap { item, row, id in
            guard let matches = byID[id], matches.count == 1, matches[0].matches(row, legacy: false) else { return nil }
            return item
        }
    }

    /// Both paths need one matching receipt from the signed-in uploader's RLS-visible rows.
    static func insertImageRow(_ staged: VehicleImageRow, using client: SupabaseClient = client,
                               currentUser: () -> String? = { currentUserId }) async throws {
        let row = try validatedImageRow(staged, using: client)
        func checkAccount() throws {
            guard currentUser() == row.user_id else { throw ImageLandingError.accountChanged }
        }
        let fields = ImageReceipt.fields + (row.file_hash == nil ? ImageReceipt.metadata : "")
        func verify(_ rows: [ImageReceipt]) throws {
            try checkAccount()
            guard rows.count == 1, rows[0].matches(row, legacy: false) else { throw ImageLandingError.unconfirmed }
        }

        // Old queue entries may have committed under a server-generated UUID before the app died.
        if staged.id == nil, row.file_hash != nil,
           try await previouslyLanded(row, using: client, currentUser: currentUser) { return }
        try checkAccount()
        do {
            let rows = try await receipts(client.from("vehicle_images").insert(row).select(fields))
            try verify(rows)
        } catch let error as PostgrestError where error.code == "23505" {
            // A different constraint (or a trigger) can raise the same code. Never infer a landing.
            try checkAccount()
            guard let id = row.id else { throw ImageLandingError.invalidSource }
            let rows = try await receipts(client.from("vehicle_images").select(fields)
                .eq("id", value: id).eq("user_id", value: row.user_id).eq("source", value: row.source)
                .limit(2))
            try verify(rows)
        }
    }

    /// The signed-in session's access token, refreshed by the SDK when expired; nil when signed out.
    static func accessToken() async -> String? {
        #if DEBUG
        if FixtureBackend.isActive { return "fixture-token" }
        #endif
        return try? await client.auth.session.accessToken
    }

    /// The storage REST request a background URLSession can carry: the same object write the SDK
    /// makes (`POST /storage/v1/object/<bucket>/<path>`, no upsert), under the user's JWT. Public by
    /// design: bucket paths are per-user and RLS-scoped; the publishable key ships in every client.
    nonisolated static func storageUploadRequest(path: String, mimeType: String, accessToken: String) -> URLRequest {
        var url = Config.supabaseURL
        url.append(path: "storage/v1/object/\(Config.storageBucket)/\(path)")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue(Config.supabaseAnonKey, forHTTPHeaderField: "apikey")
        request.setValue(mimeType, forHTTPHeaderField: "Content-Type")
        request.setValue("false", forHTTPHeaderField: "x-upsert")
        request.setValue("3600", forHTTPHeaderField: "cache-control")
        return request
    }
}

/// What to say when signing in or an account change fails: plain words and the next step, never the server's own text.
enum AccountFailure {
    nonisolated static func text(_ error: Error) -> String {
        if let code = (error as? AuthError)?.errorCode {
            switch code {
            case .invalidCredentials: return "That email and password don't match. Check both and try again."
            case .userAlreadyExists, .emailExists: return "That email already has an account. Choose Sign In above."
            case .weakPassword: return "Choose a stronger password, at least 6 characters."
            case .validationFailed: return "That doesn't look like an email address. Check it and try again."
            case .overRequestRateLimit: return "Too many tries. Wait a few minutes, then try again."
            case .userBanned: return "This account is closed. If that's a mistake, write to support@nuke.ag."
            default: break
            }
        }
        if AppleSignIn.friendlyMessage(for: error) == AppleSignIn.offlineFailure { return AppleSignIn.offlineFailure }
        return "That didn't work. Try again in a moment, or write to support@nuke.ag."
    }
}

/// Why a read failed, in plain words, from the error itself. Every failed read used to say "Check
/// your connection", including the board's server timeouts (2026-10-15: HTTP 500 after 17 s on a
/// working network), which sent the reader to the wrong cause.
enum ReadFailure {
    nonisolated static func text(_ error: Error, fallback: String? = nil) -> String {
        if let u = error as? URLError {
            switch u.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff:
                return "No network connection."
            case .timedOut:
                return "The server did not answer in time."
            default:
                return fallback ?? "The request failed (\(u.code.rawValue))."
            }
        }
        if SupabaseService.isAuthFailure(error) { return "The server refused this sign-in. Sign in again." }
        if let e = error as? HTTPError {
            return e.response.statusCode >= 500
                ? "The server failed to answer (HTTP \(e.response.statusCode)). Retry usually works."
                : "The server refused the read (HTTP \(e.response.statusCode))."
        }
        if let e = error as? PostgrestError, e.code == "57014" {
            return "The database ran out of time on this read."
        }
        if error is DecodingError { return "This needs a newer version of the app." }
        return fallback ?? "The read failed: \(error.localizedDescription)"
    }
}

