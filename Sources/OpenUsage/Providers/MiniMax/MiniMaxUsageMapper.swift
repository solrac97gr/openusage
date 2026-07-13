import Foundation

/// Builds Session (5h) and Weekly percentage meters from MiniMax's `coding_plan/remains` payload.
/// The response is `{"model_remains":[{…per-model window…}], "base_resp":{…}}`; each model entry carries
/// a rolling-interval window and a weekly window. Verified against a live Coder Plan response: the
/// usable signal is the window's `current_*_remaining_percent` (the `*_count` fields read 0 for the
/// `general` coding model even on an active plan), so each meter shows `100 - remaining%` used. The
/// interval window resets on `end_time`/`remains_time`; the weekly window has its own
/// `weekly_end_time`/`weekly_remains_time`. The mapper is pure (no I/O) so it tests cleanly against
/// sample payloads.
enum MiniMaxUsageMapper {
    static let sessionPeriodMs = 5 * 60 * 60 * 1000
    static let weeklyPeriodMs = 7 * 24 * 60 * 60 * 1000

    static func map(_ body: Data, now: Date) throws -> (plan: String?, lines: [MetricLine]) {
        guard let root = ProviderParse.jsonObject(body) else {
            throw MiniMaxUsageError.invalidResponse
        }

        // status_code 1004 = "cookie is missing, log in again" — the endpoint rejects the key when the
        // account has no Coder Plan entitlement. Surface it as a clear "no plan" notice, not a blank meter.
        if let base = root["base_resp"] as? [String: Any],
           let status = ProviderParse.number(base["status_code"]), status == 1004 {
            throw MiniMaxUsageError.noCodingPlan
        }

        guard let models = root["model_remains"] as? [[String: Any]] else {
            throw MiniMaxUsageError.invalidResponse
        }
        guard !models.isEmpty else { return (nil, [.noUsageData]) }

        // The Coder Plan quota is the `general` model; fall back to the first entry if the name changes.
        let primary = models.first { ($0["model_name"] as? String) == "general" } ?? models[0]

        var lines: [MetricLine] = []
        if let session = meter(primary, label: "Session",
                               remainingKey: "current_interval_remaining_percent",
                               endTimeKey: "end_time", remainsTimeKey: "remains_time",
                               periodMs: sessionPeriodMs, now: now) {
            lines.append(session)
        }
        if let weekly = meter(primary, label: "Weekly",
                              remainingKey: "current_weekly_remaining_percent",
                              endTimeKey: "weekly_end_time", remainsTimeKey: "weekly_remains_time",
                              periodMs: weeklyPeriodMs, now: now) {
            lines.append(weekly)
        }

        // Neither window carried a usable remaining-percent: the entry isn't the shape we understand.
        // Fail loud rather than showing empty meters that don't explain why.
        guard !lines.isEmpty else { throw MiniMaxUsageError.invalidResponse }
        return (nil, lines)
    }

    /// A percentage meter for one window, built from its `current_*_remaining_percent`. Returns `nil`
    /// when the window has no remaining-percent field, so a plan that only meters one window still shows
    /// that window instead of a spurious 0%. `used% = 100 - remaining%`.
    private static func meter(_ entry: [String: Any], label: String, remainingKey: String,
                              endTimeKey: String, remainsTimeKey: String,
                              periodMs: Int, now: Date) -> MetricLine? {
        guard let remaining = ProviderParse.number(entry[remainingKey]) else { return nil }
        let used = ProviderParse.clampPercent(100 - ProviderParse.clampPercent(remaining))

        var resetsAt: Date?
        if let endMs = ProviderParse.number(entry[endTimeKey]), endMs > 0 {
            resetsAt = Date(timeIntervalSince1970: endMs / 1000)
        } else if let remainsMs = ProviderParse.number(entry[remainsTimeKey]), remainsMs > 0 {
            resetsAt = now.addingTimeInterval(remainsMs / 1000)
        }

        return .progress(label: label, used: used, limit: 100, format: .percent,
                         resetsAt: resetsAt, periodDurationMs: periodMs)
    }
}
