// Net.swift — reads that survive a weak signal.

import Foundation

enum Net {
    /// The answer to a read. A dropped or silent connection and a busy server are asked again, waiting a little
    /// longer each time. With no connection at all the caller hears at once. Never for a write.
    static func read(_ request: URLRequest, patience: [TimeInterval] = [10, 20, 20]) async throws -> (Data, URLResponse) {
        var request = request
        for (turn, seconds) in patience.enumerated() {
            if turn > 0 { try await Task.sleep(for: .seconds(turn * 2 - 1)) }
            request.timeoutInterval = seconds
            let last = turn == patience.count - 1
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                let code = (response as? HTTPURLResponse)?.statusCode ?? 200
                if last || (code != 429 && code < 500) { return (data, response) }
            } catch let error as URLError where !last && passing.contains(error.code) {}
        }
        throw URLError(.timedOut)
    }

    static func read(_ url: URL, patience: [TimeInterval] = [10, 20, 20]) async throws -> (Data, URLResponse) {
        try await read(URLRequest(url: url), patience: patience)
    }

    private static let passing: Set<URLError.Code> = [
        .timedOut, .networkConnectionLost, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .secureConnectionFailed]
}
