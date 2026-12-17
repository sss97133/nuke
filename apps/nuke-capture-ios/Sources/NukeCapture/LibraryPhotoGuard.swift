// LibraryPhotoGuard.swift: the last door for a guest's library. Every Supabase request passes through this session.
//
// Each path that reads the library asks `PhotoSharing.allowsLibrary()` itself; this refuses what one of them forgets. A
// request that names a library photo (a PHAsset id, "<uuid>/L0/001") leaves the phone only for an account that shares its
// library. It sees the address and the body of ordinary requests: not the background photo uploads, which have their own
// session and gate, and not library data that carries no photo id, such as an album's name.

import Foundation
import os

final class LibraryPhotoGuard: URLProtocol, @unchecked Sendable {
    /// The account that shares its library, written by `PhotoSharing.shared`. Nil refuses.
    static let sharingAccount = OSAllocatedUnfairLock<String?>(initialState: nil)

    static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.protocolClasses = [LibraryPhotoGuard.self] + (config.protocolClasses ?? [])
        return URLSession(configuration: config)
    }()

    static func namesAPhoto(_ url: URL?, _ body: Data?) -> Bool {
        func found(_ text: String) -> Bool {
            text.range(of: #"[0-9A-Fa-f-]{36}\\?/L0\\?/\d{3}"#, options: .regularExpression) != nil
        }
        if let address = url?.absoluteString.removingPercentEncoding, found(address) { return true }
        // JSON may write "/" as "\/". Look for the marker in the bytes first: nearly every body ends here.
        guard let body, body.range(of: Data("/L0/".utf8)) != nil || body.range(of: Data(#"\/L0\/"#.utf8)) != nil else { return false }
        return found(String(decoding: body, as: UTF8.self))
    }

    static func refuses(_ request: URLRequest, account: String?) -> Bool {
        guard namesAPhoto(request.url, request.httpBody) else { return false }
        return account == nil || sharingAccount.withLock { $0 } != account
    }

    /// True only for a request to refuse; every other request loads exactly as it would without this class.
    override class func canInit(with request: URLRequest) -> Bool { refuses(request, account: SupabaseService.currentUserId) }

    override class func canInit(with task: URLSessionTask) -> Bool {
        // The original request still holds its body as data; by now the current one may hold a stream, which reads once.
        (task.originalRequest ?? task.currentRequest).map(canInit(with:)) ?? false
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        NSLog("NukeCapture: refused %@: it names a library photo and this account keeps its library on the phone", request.url?.path ?? "a request")
        client?.urlProtocol(self, didFailWithError: URLError(.dataNotAllowed))
    }

    override func stopLoading() {}
}
