import XCTest
@testable import OpenUsage

final class MiniMaxUsageMapperTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_770_000_000)

    /// A "general" model entry carrying the interval + weekly remaining-percent signals and both
    /// windows' reset fields — the shape the live `coding_plan/remains` endpoint returns.
    private func body(intervalRemaining: Int, weeklyRemaining: Int,
                      endTime: Int64 = 1_770_018_000_000, weeklyEndTime: Int64 = 1_770_600_000_000,
                      statusCode: Int = 0) -> Data {
        Data("""
        {"model_remains":[{
          "model_name":"general",
          "start_time":1770000000000,"end_time":\(endTime),"remains_time":18000000,
          "weekly_start_time":1770000000000,"weekly_end_time":\(weeklyEndTime),"weekly_remains_time":600000000,
          "current_interval_total_count":0,"current_interval_usage_count":0,
          "current_weekly_total_count":0,"current_weekly_usage_count":0,
          "current_interval_remaining_percent":\(intervalRemaining),
          "current_weekly_remaining_percent":\(weeklyRemaining)
        }],"base_resp":{"status_code":\(statusCode),"status_msg":"success"}}
        """.utf8)
    }

    private func progress(_ lines: [MetricLine], _ label: String) -> (used: Double, limit: Double, period: Int?, reset: Date?)? {
        guard case .progress(_, let used, let limit, _, let reset, let period, _) =
                lines.first(where: { $0.label == label }) else { return nil }
        return (used, limit, period, reset)
    }

    func testMapsSessionAndWeeklyFromRemainingPercent() throws {
        // 73% remaining → 27% used; 86% remaining → 14% used (matches a real captured response).
        let mapped = try MiniMaxUsageMapper.map(body(intervalRemaining: 73, weeklyRemaining: 86), now: now)

        let session = try XCTUnwrap(progress(mapped.lines, "Session"))
        XCTAssertEqual(session.used, 27, accuracy: 0.001)
        XCTAssertEqual(session.limit, 100, accuracy: 0.001)
        XCTAssertEqual(session.period, 5 * 60 * 60 * 1000)
        XCTAssertEqual(session.reset, Date(timeIntervalSince1970: 1_770_018_000))   // interval end_time

        let weekly = try XCTUnwrap(progress(mapped.lines, "Weekly"))
        XCTAssertEqual(weekly.used, 14, accuracy: 0.001)
        XCTAssertEqual(weekly.period, 7 * 24 * 60 * 60 * 1000)
        // The weekly meter resets on its OWN window, not the interval's.
        XCTAssertEqual(weekly.reset, Date(timeIntervalSince1970: 1_770_600_000))    // weekly_end_time
    }

    func testPicksGeneralModelAmongMultiple() throws {
        let data = Data("""
        {"model_remains":[
          {"model_name":"video","current_interval_remaining_percent":100,"current_weekly_remaining_percent":100,
           "end_time":0,"remains_time":0,"weekly_end_time":0,"weekly_remains_time":0},
          {"model_name":"general","current_interval_remaining_percent":40,"current_weekly_remaining_percent":90,
           "end_time":0,"remains_time":0,"weekly_end_time":0,"weekly_remains_time":0}
        ],"base_resp":{"status_code":0,"status_msg":"ok"}}
        """.utf8)
        let mapped = try MiniMaxUsageMapper.map(data, now: now)
        let session = try XCTUnwrap(progress(mapped.lines, "Session"))
        XCTAssertEqual(session.used, 60, accuracy: 0.001)   // general (40 remaining → 60 used), not video
    }

    /// An active plan with zero `*_count` fields but real remaining-percent values must still map — this
    /// is the exact shape the live endpoint returns for the `general` coding model, and the earlier
    /// count-based mapper wrongly treated it as "no plan".
    func testActivePlanWithZeroCountsStillMaps() throws {
        let mapped = try MiniMaxUsageMapper.map(body(intervalRemaining: 100, weeklyRemaining: 100), now: now)
        let session = try XCTUnwrap(progress(mapped.lines, "Session"))
        XCTAssertEqual(session.used, 0, accuracy: 0.001)    // fully remaining → 0% used, NOT an error
        XCTAssertNotNil(progress(mapped.lines, "Weekly"))
    }

    func testMissingCookieStatusIsNoCodingPlan() {
        let data = Data(#"{"base_resp":{"status_code":1004,"status_msg":"cookie is missing, log in again"}}"#.utf8)
        XCTAssertThrowsError(try MiniMaxUsageMapper.map(data, now: now)) {
            XCTAssertEqual($0 as? MiniMaxUsageError, .noCodingPlan)
        }
    }

    /// A model entry with neither window's remaining-percent field isn't a shape we understand → fail loud.
    func testEntryWithoutRemainingPercentsIsInvalidResponse() {
        let data = Data("""
        {"model_remains":[{"model_name":"general","current_interval_total_count":0}],
         "base_resp":{"status_code":0,"status_msg":"ok"}}
        """.utf8)
        XCTAssertThrowsError(try MiniMaxUsageMapper.map(data, now: now)) {
            XCTAssertEqual($0 as? MiniMaxUsageError, .invalidResponse)
        }
    }

    func testMalformedBodyIsInvalidResponse() {
        XCTAssertThrowsError(try MiniMaxUsageMapper.map(Data("not json".utf8), now: now)) {
            XCTAssertEqual($0 as? MiniMaxUsageError, .invalidResponse)
        }
    }

    /// Regression against a real captured `coding_plan/remains` response (Coder Plan, `general` +
    /// `video` models). No secrets in the body — only counts, percents, and window timestamps.
    func testMapsRealCapturedResponse() throws {
        let live = #"""
        {"model_remains":[{"start_time":1783936800000,"end_time":1783954800000,"remains_time":7519780,"current_interval_total_count":0,"current_interval_usage_count":0,"model_name":"general","current_weekly_total_count":0,"current_weekly_usage_count":0,"weekly_start_time":1783900800000,"weekly_end_time":1784505600000,"weekly_remains_time":558319780,"current_interval_status":1,"current_interval_remaining_percent":73,"current_weekly_status":1,"current_weekly_remaining_percent":86},{"start_time":1783900800000,"end_time":1783987200000,"remains_time":39919780,"current_interval_total_count":3,"current_interval_usage_count":3,"model_name":"video","current_weekly_total_count":21,"current_weekly_usage_count":21,"weekly_start_time":1783900800000,"weekly_end_time":1784505600000,"weekly_remains_time":558319780,"current_interval_status":1,"current_interval_remaining_percent":100,"current_weekly_status":1,"current_weekly_remaining_percent":100}],"base_resp":{"status_code":0,"status_msg":"success"}}
        """#
        let mapped = try MiniMaxUsageMapper.map(Data(live.utf8), now: now)

        let session = try XCTUnwrap(progress(mapped.lines, "Session"))
        XCTAssertEqual(session.used, 27, accuracy: 0.001)   // general: 73% remaining
        XCTAssertEqual(session.reset, Date(timeIntervalSince1970: 1783954800))

        let weekly = try XCTUnwrap(progress(mapped.lines, "Weekly"))
        XCTAssertEqual(weekly.used, 14, accuracy: 0.001)    // general: 86% remaining
        XCTAssertEqual(weekly.reset, Date(timeIntervalSince1970: 1784505600))
    }
}
