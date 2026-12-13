import Foundation
import Supabase

/// A successful function response can also mean a conflict on (document_id, page_index).
/// Only the private evidence row for this page can retire the local work.
struct PaperworkReceipt: Decodable {
    let id: UUID
    let uploaded_by: UUID?
    let client_page_id: UUID
    let document_id: UUID
    let page_index: Int
    let page_count: Int
    let scanned_at: Date
    let storage_path: String

    func matches(_ page: PaperworkPage) -> Bool {
        guard let owner = page.accountID, uploaded_by == owner,
              client_page_id == UUID(uuidString: page.id), document_id == UUID(uuidString: page.documentId),
              page_index == page.pageIndex, page_count == page.pageCount,
              PaperworkPagePayload.isoFormatter.string(from: scanned_at)
                == PaperworkPagePayload.isoFormatter.string(from: page.scannedAt) else { return false }
        // The middle three components are the server's UTC receipt date, never the scan date.
        let parts = storage_path.split(separator: "/", omittingEmptySubsequences: false)
        let number = String(format: "%03d", page.pageIndex + 1)
        return parts.count == 5 && parts.first == "documents"
            && parts[1...3].map(\.count) == [4, 2, 2]
            && parts[1...3].allSatisfy { $0.allSatisfy { $0.isASCII && $0.isNumber } }
            && parts.last == "paperwork_\(page.documentId)_p\(number)_\(page.id).jpg"
    }
}

@MainActor
enum PaperworkIntake {
    enum Failure: Error { case changedAccount, unconfirmed }

    static func send(_ page: PaperworkPage, data: Data) async throws -> PaperworkReceipt {
        #if DEBUG
        guard !FixtureBackend.isActive else { throw Failure.unconfirmed }
        #endif
        let session = try await SupabaseService.client.auth.session
        guard session.user.id == page.accountID else { throw Failure.changedAccount }
        // A shared client's auth adapter could replace a request's bearer during a login change.
        // Pin only this attempt to the initiating user's session. Never persist the token.
        let client = boundClient(url: Config.supabaseURL, key: Config.supabaseAnonKey,
                                 token: session.accessToken, transport: transport)
        return try await confirm(page, data: data, client: client) {
            SupabaseService.currentUserId.flatMap(UUID.init(uuidString:))
        }
    }

    private static let transport: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        return URLSession(configuration: config)
    }()

    static func boundClient(url: URL, key: String, token: String, transport: URLSession) -> SupabaseClient {
        SupabaseClient(supabaseURL: url, supabaseKey: key, options: .init(
            auth: .init(autoRefreshToken: false, accessToken: { token }),
            global: .init(session: transport)))
    }

    static func confirm(_ page: PaperworkPage, data: Data, client: SupabaseClient,
                        currentAccount: () -> UUID?) async throws -> PaperworkReceipt {
        guard let account = page.accountID else { throw Failure.changedAccount }
        func checkAccount() throws {
            try Task.checkCancellation()
            guard currentAccount() == account else { throw Failure.changedAccount }
        }
        func receipt() async throws -> PaperworkReceipt? {
            try checkAccount()
            let query = client.from("paperwork_page_evidence")
                .select("id,uploaded_by,client_page_id,document_id,page_index,page_count,scanned_at,storage_path")
                .eq("uploaded_by", value: account.uuidString)
                .eq("client_page_id", value: page.id)
                .limit(2)
            let response: PostgrestResponse<[PaperworkReceipt]> = try await query.execute()
            let rows = response.value
            try checkAccount()
            guard let row = rows.first else { return nil }
            guard rows.count == 1, row.matches(page) else { throw Failure.unconfirmed }
            return row
        }

        // Includes a relaunch after a lost response or a failed local checkpoint.
        if let existing = try await receipt() { return existing }
        try checkAccount()
        struct Reply: Decodable { let ok: Bool }
        let reply: Reply = try await client.functions.invoke("paperwork-intake",
            options: FunctionInvokeOptions(body: PaperworkPagePayload.make(page: page, imageData: data)))
        guard reply.ok, let confirmed = try await receipt() else { throw Failure.unconfirmed }
        return confirmed
    }
}
