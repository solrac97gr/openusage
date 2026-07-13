import XCTest
@testable import OpenUsage

final class MiniMaxUsageMapperTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_770_000_000)

    // A "general" model entry with a 5h interval window and a weekly window.
    private func body(intervalTotal: Int, intervalUsage: Int, weeklyTotal: Int, weeklyUsage: Int,
                      endTime: Int64 = 1_770_018_000_000, statusCode: Int = 0) -> Data {
        Data("""
        {"model_remains":[{
          "model_name":"general",
          "start_time":1770000000000,"end_time":\(endTime),"remains_time":18000000,
          "current_interval_total_count":\(intervalTotal),"current_interval_usage_count":\(intervalUsage),
          "current_weekly_total_count":\(weeklyTotal),"current_weekly_usage_count":\(weeklyUsage)
        }],"base_resp":{"status_code":\(statusCode),"status_msg":"success"}}
        """.utf8)
    }

    private func progress(_ lines: [MetricLine], _ label: String) -> (used: Double, limit: Double, period: Int?, reset: Date?)? {
        guard case .progress(_, let used, let limit, _, let reset, let period, _) =
                lines.first(where: { $0.label == label }) else { return nil }
        return (used, limit, period, reset)
    }

    func testMapsSessionAndWeeklyPercents() throws {
        let mapped = try MiniMaxUsageMapper.map(
            body(intervalTotal: 100, intervalUsage: 25, weeklyTotal: 1000, weeklyUsage: 100), now: now)

        let session = try XCTUnwrap(progress(mapped.lines, "Session"))
        XCTAssertEqual(session.used, 25, accuracy: 0.001)   // 25/100
        XCTAssertEqual(session.limit, 100, accuracy: 0.001)
        XCTAssertEqual(session.period, 5 * 60 * 60 * 1000)
        XCTAssertEqual(session.reset, Date(timeIntervalSince1970: 1_770_018_000))

        let weekly = try XCTUnwrap(progress(mapped.lines, "Weekly"))
        XCTAssertEqual(weekly.used, 10, accuracy: 0.001)    // 100/1000
        XCTAssertEqual(weekly.period, 7 * 24 * 60 * 60 * 1000)
    }

    func testPicksGeneralModelAmongMultiple() throws {
        let data = Data("""
        {"model_remains":[
          {"model_name":"abcd","current_interval_total_count":10,"current_interval_usage_count":9,
           "current_weekly_total_count":0,"current_weekly_usage_count":0,"end_time":0,"remains_time":0},
          {"model_name":"general","current_interval_total_count":100,"current_interval_usage_count":40,
           "current_weekly_total_count":0,"current_weekly_usage_count":0,"end_time":0,"remains_time":0}
        ],"base_resp":{"status_code":0,"status_msg":"ok"}}
        """.utf8)
        let mapped = try MiniMaxUsageMapper.map(data, now: now)
        let session = try XCTUnwrap(progress(mapped.lines, "Session"))
        XCTAssertEqual(session.used, 40, accuracy: 0.001)   // general, not abcd
    }

    func testMissingCookieStatusIsNoCodingPlan() {
        let data = Data(#"{"base_resp":{"status_code":1004,"status_msg":"cookie is missing, log in again"}}"#.utf8)
        XCTAssertThrowsError(try MiniMaxUsageMapper.map(data, now: now)) {
            XCTAssertEqual($0 as? MiniMaxUsageError, .noCodingPlan)
        }
    }

    func testAllZeroTotalsIsNoCodingPlan() {
        XCTAssertThrowsError(
            try MiniMaxUsageMapper.map(body(intervalTotal: 0, intervalUsage: 0, weeklyTotal: 0, weeklyUsage: 0), now: now)
        ) { XCTAssertEqual($0 as? MiniMaxUsageError, .noCodingPlan) }
    }

    func testMalformedBodyIsInvalidResponse() {
        XCTAssertThrowsError(try MiniMaxUsageMapper.map(Data("not json".utf8), now: now)) {
            XCTAssertEqual($0 as? MiniMaxUsageError, .invalidResponse)
        }
    }
}
