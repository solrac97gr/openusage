import Foundation

/// Builds Session (5h) and Weekly percentage meters from MiniMax's `coding_plan/remains` payload.
/// The response is `{"model_remains":[{…per-model quota…}], "base_resp":{…}}`; each model entry carries
/// a rolling-interval window (`current_interval_*`) and a weekly window (`current_weekly_*`). The mapper
/// is pure (no I/O) so it tests cleanly against sample payloads.
enum MiniMaxUsageMapper {
    static let sessionPeriodMs = 5 * 60 * 60 * 1000
    static let weeklyPeriodMs = 7 * 24 * 60 * 60 * 1000

    static func map(_ body: Data, now: Date) throws -> (plan: String?, lines: [MetricLine]) {
        guard let root = ProviderParse.jsonObject(body) else {
            throw MiniMaxUsageError.invalidResponse
        }

        // status_code 1004 = "cookie is missing" — the endpoint rejects the key when the account has no
        // Coder Plan entitlement. Surface it as a clear "no plan" notice, not a blank meter.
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

        let intervalTotal = ProviderParse.number(primary["current_interval_total_count"]) ?? 0
        let weeklyTotal = ProviderParse.number(primary["current_weekly_total_count"]) ?? 0
        // A provisioned plan always publishes a non-zero budget in at least one window; all-zero means
        // the plan pool was never provisioned (see MiniMax-M2.7 issue #48) — same shape as "no plan".
        if intervalTotal <= 0 && weeklyTotal <= 0 {
            throw MiniMaxUsageError.noCodingPlan
        }

        var lines: [MetricLine] = []
        if let session = try meter(primary, label: "Session",
                                   totalKey: "current_interval_total_count",
                                   usageKey: "current_interval_usage_count",
                                   periodMs: sessionPeriodMs, now: now) {
            lines.append(session)
        }
        if let weekly = try meter(primary, label: "Weekly",
                                  totalKey: "current_weekly_total_count",
                                  usageKey: "current_weekly_usage_count",
                                  periodMs: weeklyPeriodMs, now: now) {
            lines.append(weekly)
        }
        guard !lines.isEmpty else { return (nil, [.noUsageData]) }
        return (nil, lines)
    }

    /// A percentage meter for one window. Returns `nil` when the window has no budget (`total <= 0`), so a
    /// plan that only meters one window still shows that window instead of a spurious 0%.
    private static func meter(_ entry: [String: Any], label: String, totalKey: String, usageKey: String,
                              periodMs: Int, now: Date) throws -> MetricLine? {
        guard let total = ProviderParse.number(entry[totalKey]), total > 0 else { return nil }
        guard let usageCount = ProviderParse.number(entry[usageKey]) else {
            throw MiniMaxUsageError.invalidResponse
        }

        // SEMANTICS: `current_*_usage_count` is treated as USED-so-far (verify live before merge — see the
        // plan's Task 8). If a live response proves it is REMAINING, flip this one line to:
        //   let used = total - usageCount
        let used = min(max(usageCount, 0), total)
        let percentage = ProviderParse.clampPercent(used / total * 100)

        var resetsAt: Date?
        if let endMs = ProviderParse.number(entry["end_time"]), endMs > 0 {
            resetsAt = Date(timeIntervalSince1970: endMs / 1000)
        } else if let remainsMs = ProviderParse.number(entry["remains_time"]), remainsMs > 0 {
            resetsAt = now.addingTimeInterval(remainsMs / 1000)
        }

        return .progress(label: label, used: percentage, limit: 100, format: .percent,
                         resetsAt: resetsAt, periodDurationMs: periodMs)
    }
}
