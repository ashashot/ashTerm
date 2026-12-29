@main
struct SidebarQuotaTests {
    static func main() throws {
        let now = Date(timeIntervalSince1970: 1000)
        func window(used: Double) -> SidebarQuota.Window {
            .init(label: "5h", used: used, reset: nil)
        }
        precondition(window(used: 100).remaining == 0)
        precondition(window(used: 100).level == .low)
        precondition(window(used: 80.1).level == .low)
        precondition(window(used: 80).level == .medium)
        precondition(window(used: 50.1).level == .medium)
        precondition(window(used: 50).level == .high)
        precondition(window(used: 0).level == .high)
        precondition(window(used: 0).remaining == 100)
        let event = #"{"timestamp":"1970-01-01T00:16:40.000Z","payload":{"type":"token_count","rate_limits":{"limit_id":"codex","primary":{"used_percent":25,"window_minutes":300,"resets_at":1100},"secondary":{"used_percent":19,"window_minutes":10080,"resets_at":1500}}}}"#
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let other = event.replacingOccurrences(of: "codex", with: "review")
        let data = Data("partial\n\(event)\n\(other)\n{".utf8)
        try data.write(to: directory.appendingPathComponent("rollout-test.jsonl"))
        let quota = SidebarQuota.latestCodex(in: directory, now: now)
        precondition(quota?.updated == now)
        precondition(quota?.windows.map(\.label) == ["5h", "7d"])
        precondition(quota?.current(at: now.addingTimeInterval(100))?.windows.map(\.used) == [19])
        precondition(quota?.current(at: now.addingTimeInterval(500)) == nil)
        precondition(SidebarQuota.codex(tail: Data(other.utf8)) == nil)

        let report = quota!.report("Codex", at: now)
        precondition(report.contains("75% left") && report.contains("81% left"))
        precondition(!report.contains("rollout-test"))
        precondition(quota!.report("Codex", at: now.addingTimeInterval(500)).contains("unknown"))
        let stale = SidebarQuota(updated: now, windows: [.init(label: "7d", used: 0, reset: now.addingTimeInterval(8000))])
        precondition(stale.report("Claude", at: now.addingTimeInterval(3600)).contains("unknown"))

        func gemini(_ text: String) -> SidebarQuota? { SidebarQuota.gemini(screen: text, at: now) }
        precondition(gemini("42% used\nUsage limit: 100")?.windows.first?.used == 42)
        precondition(gemini("42% used\nUsage limit: 100")?.current(at: now.addingTimeInterval(3600)) == nil)
        precondition(gemini("Context 87% used") == nil)
        precondition(gemini("30% used (Limit resets in 2h 3m)")?.windows.first?.reset == now.addingTimeInterval(7380))
        precondition(gemini("Limit reached, resets in 8m")?.windows.first?.used == 100)
        precondition(gemini("101% used (Limit resets in 1h)") == nil)

        let sent = ProviderLimits(name: "Codex", hint: "h", quota: quota)
        precondition(sent.windows.map(\.label) == ["5h", "7d"])
        precondition(sent.windows.map(\.remaining) == [75, 81])
        precondition(sent.updatedAt == now && sent.windows.first?.resetsAt == Date(timeIntervalSince1970: 1100))
        let empty = ProviderLimits(name: "Claude", hint: "h", quota: nil)
        precondition(empty.windows.isEmpty && empty.updatedAt == nil)
    }
}
