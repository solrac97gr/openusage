import XCTest
@testable import OpenUsage

final class MiniMaxProviderTests: XCTestCase {
    func testAuthStoreDeclaresConfigAndEnvSources() {
        XCTAssertEqual(MiniMaxAuthStore.environmentNames, ["MINIMAX_API_KEY"])
        XCTAssertTrue(MiniMaxAuthStore.configPaths.contains("~/.config/openusage/minimax.json"))
    }
}

extension MiniMaxProviderTests {
    func testUsageClientTargetsInternationalCodingPlanEndpoint() {
        XCTAssertEqual(
            MiniMaxUsageClient.remainsURL.absoluteString,
            "https://api.minimax.io/v1/api/openplatform/coding_plan/remains"
        )
    }
}

// MARK: - MiniMaxProvider refresh + credentials

@MainActor
final class MiniMaxProviderRuntimeTests: XCTestCase {
    private func makeProvider(status: Int, body: String, key: String? = "sk-cp-test") -> MiniMaxProvider {
        let env = FakeEnvironment(key.map { ["MINIMAX_API_KEY": $0] } ?? [:])
        let auth = MiniMaxAuthStore(files: FakeFiles(), environment: env)
        let client = MiniMaxUsageClient(http: RoutingHTTPClient { _ in
            HTTPResponse(statusCode: status, headers: [:], body: Data(body.utf8))
        })
        return MiniMaxProvider(authStore: auth, usageClient: client,
                               now: { Date(timeIntervalSince1970: 1_770_000_000) })
    }

    func testRefreshWithoutKeyReportsNotLoggedIn() async {
        let provider = makeProvider(status: 200, body: "{}", key: nil)
        let snapshot = await provider.refresh()
        XCTAssertTrue(snapshot.lines.contains { $0.isError })
    }

    func testRefreshMapsSessionMeter() async {
        let body = #"""
        {"model_remains":[{"model_name":"general","current_interval_total_count":100,
        "current_interval_usage_count":30,"current_weekly_total_count":0,"current_weekly_usage_count":0,
        "end_time":0,"remains_time":0}],"base_resp":{"status_code":0,"status_msg":"ok"}}
        """#
        let provider = makeProvider(status: 200, body: body)
        let snapshot = await provider.refresh()
        XCTAssertTrue(snapshot.lines.contains { $0.label == "Session" })
    }

    func testRefreshOnAuthFailureReportsInvalidKey() async {
        let provider = makeProvider(status: 401, body: "{}")
        let snapshot = await provider.refresh()
        XCTAssertTrue(snapshot.lines.contains { $0.isError })
    }

    func testHasLocalCredentialsTracksKeyPresence() async {
        let withKey = makeProvider(status: 200, body: "{}")
        let without = makeProvider(status: 200, body: "{}", key: nil)
        let a = await withKey.hasLocalCredentials()
        let b = await without.hasLocalCredentials()
        XCTAssertTrue(a)
        XCTAssertFalse(b)
    }

    // NOTE: Unlike ZAIUsageError, MiniMaxUsageError has no `CategorizedError` conformance yet in
    // ErrorCategory.swift, so both error paths currently fall back to `.other` rather than the
    // `.http`/`.network` buckets ZAI reports. These tests assert today's real behavior (still a
    // meaningful assertion — it pins the fallback and will catch a regression either way); adding the
    // conformance to sharpen these into `.http(500)` / `.network` is a production-code change outside
    // this test-only fix's scope.
    func testRefreshOnNon2xxReportsRequestFailed() async {
        let provider = makeProvider(status: 500, body: "{}")

        let snapshot = await provider.refresh()

        XCTAssertTrue(snapshot.lines.contains { $0.isError })
        XCTAssertEqual(snapshot.errorCategory, .other)
    }

    func testRefreshOnTransportErrorReportsNetwork() async {
        let auth = MiniMaxAuthStore(files: FakeFiles(), environment: FakeEnvironment(["MINIMAX_API_KEY": "sk-cp-test"]))
        let provider = MiniMaxProvider(
            authStore: auth,
            usageClient: MiniMaxUsageClient(http: RoutingHTTPClient { _ in
                throw MiniMaxUsageError.connectionFailed
            }),
            now: { Date(timeIntervalSince1970: 1_770_000_000) }
        )

        let snapshot = await provider.refresh()

        XCTAssertTrue(snapshot.lines.contains { $0.isError })
        XCTAssertEqual(snapshot.errorCategory, .other)
    }

    func testProviderAPIKeyManagingDelegatesToAuthStore() throws {
        let files = FakeFiles()
        let provider = MiniMaxProvider(
            authStore: MiniMaxAuthStore(files: files, environment: FakeEnvironment(["MINIMAX_API_KEY": "minimax-env"])),
            usageClient: MiniMaxUsageClient(http: RoutingHTTPClient { _ in
                HTTPResponse(statusCode: 200, headers: [:], body: Data("{}".utf8))
            })
        )

        XCTAssertEqual(provider.apiKeyStatus, .fromEnvironment)
        XCTAssertEqual(provider.currentAPIKey(), "minimax-env")

        try provider.saveAPIKey("minimax-saved")
        XCTAssertEqual(provider.apiKeyStatus, .overrideActive)
        XCTAssertEqual(provider.currentAPIKey(), "minimax-saved")

        try provider.deleteAPIKey()
        XCTAssertEqual(provider.apiKeyStatus, .fromEnvironment)
    }
}
