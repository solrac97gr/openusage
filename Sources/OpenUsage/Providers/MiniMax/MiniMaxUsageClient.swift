import Foundation

/// Calls MiniMax's undocumented Coder/Token Plan quota endpoint. It answers a session (5-hour rolling
/// window) and weekly quota per model. Authenticated with the Subscription Key as a bearer token — the
/// same key used for `chat/completions`. The international host is `api.minimax.io`.
struct MiniMaxUsageClient: Sendable {
    static let remainsURL = URL(string: "https://api.minimax.io/v1/api/openplatform/coding_plan/remains")!

    var http: any HTTPClient

    init(http: any HTTPClient = URLSessionHTTPClient()) {
        self.http = http
    }

    func fetchRemains(apiKey: String) async throws -> HTTPResponse {
        try await http.send(HTTPRequest(
            method: "GET",
            url: Self.remainsURL,
            headers: [
                "Authorization": "Bearer \(apiKey)",
                "Content-Type": "application/json",
                "Accept": "application/json"
            ],
            timeout: 15
        ))
    }
}

enum MiniMaxUsageError: Error, LocalizedError, Equatable {
    case connectionFailed
    case invalidResponse
    case requestFailed(Int)
    /// The key is valid but the account has no active Coder/Token Plan: the endpoint answers
    /// `base_resp.status_code == 1004` ("cookie is missing, log in again") or every quota total is 0.
    /// Distinct from a malformed/failed request — there is simply nothing to meter.
    case noCodingPlan

    var errorDescription: String? {
        switch self {
        case .connectionFailed:
            return ProviderUsageErrorText.connectionFailed
        case .invalidResponse:
            return ProviderUsageErrorText.invalidResponse
        case .requestFailed(let status):
            return ProviderUsageErrorText.requestFailed(statusCode: status)
        case .noCodingPlan:
            return "No active MiniMax Coder Plan. Subscribe at platform.minimax.io to see usage."
        }
    }
}
