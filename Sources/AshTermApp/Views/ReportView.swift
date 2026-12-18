import AppKit
import AshCore
import Charts
import SwiftUI
import UniformTypeIdentifiers

enum ReportPeriod: String, CaseIterable, Identifiable {
    case today, week, month
    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .today: "Today"
        case .week: "7 days"
        case .month: "30 days"
        }
    }

    var start: Date {
        let today = Calendar.current.startOfDay(for: Date())
        switch self {
        case .today: return today
        case .week: return Calendar.current.date(byAdding: .day, value: -6, to: today) ?? today
        case .month: return Calendar.current.date(byAdding: .day, value: -29, to: today) ?? today
        }
    }
}

/// Agent spending by day, project and model, from the history database.
struct ReportView: View {
    @Environment(SessionStore.self) private var store
    @State private var period = ReportPeriod.week
    @State private var records: [UsageRecord] = []
    @State private var selectedDay: Date?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.lg) {
                HStack {
                    Picker("Period", selection: $period) {
                        ForEach(ReportPeriod.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    Spacer()
                    Menu("Export", systemImage: "square.and.arrow.up") {
                        Button("CSV…") { export(as: .commaSeparatedText) }
                        Button("JSON…") { export(as: .json) }
                    }
                    .fixedSize()
                    .disabled(records.isEmpty)
                }

                HStack(spacing: DesignTokens.Spacing.sm) {
                    if hasAPICost {
                        StatTile(title: "At API prices", value: "≈ " + Format.dollars(totalCost))
                    }
                    StatTile(title: "Tokens", value: Format.tokens(totalTokens))
                    StatTile(title: "Sessions with agents", value: String(Set(records.map(\.sessionID)).count))
                    StatTile(title: "Agent runs", value: String(records.count))
                }

                if records.isEmpty {
                    // docs/mockups/38-no-spend.png
                    ContentUnavailableView("No spending data", systemImage: "chart.bar",
                                           description: Text("Agents launched in ashTerm appear here once they answer. Try a longer period."))
                        .frame(maxWidth: .infinity, minHeight: 200)
                } else {
                    if period != .today, hasAPICost {
                        dailyChart
                    }
                    BreakdownTable(title: "Project", rows: breakdown { Format.abbreviatePath($0.directory) },
                                   showsCost: hasAPICost, label: { URL(fileURLWithPath: $0).lastPathComponent })
                    BreakdownTable(title: "Model", rows: breakdown { $0.agent.model ?? "unknown" },
                                   showsCost: hasAPICost)
                    BreakdownTable(title: hasAPICost ? "Most expensive sessions" : "Heaviest sessions",
                                   rows: Array(breakdown { $0.sessionName }.prefix(10)), showsCost: hasAPICost)
                }

                Text(hasAPICost ? "Cost is computed at Claude API prices for runs with an API key. Subscription runs count only in tokens."
                                : "No API cost was reported for this period. Subscription and local runs count only in tokens.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(DesignTokens.Spacing.lg)
        }
        .controlSize(.large)
        .frame(minWidth: 640, minHeight: 520)
        .task(id: period) { await load() }
    }

    // MARK: Data

    private func load() async {
        records = (try? await store.recorder.store?.usage(from: period.start, to: Date().addingTimeInterval(60))) ?? []
    }

    private var hasAPICost: Bool { records.contains { $0.agent.billing == .api && ($0.agent.costUSD ?? 0) > 0 } }
    private var totalCost: Double { records.reduce(0) { $0 + ($1.agent.costUSD ?? 0) } }
    private var totalTokens: Int { records.reduce(0) { $0 + $1.agent.usage.total } }

    struct BreakdownRow: Identifiable {
        var id: String { name }
        let name: String
        /// `nil` when the group has no API runs: there is no bill to show.
        let cost: Double?
        let tokens: Int
        let runs: Int
    }

    private func breakdown(by key: (UsageRecord) -> String) -> [BreakdownRow] {
        Dictionary(grouping: records, by: key)
            .map { name, items in
                let api = items.filter { $0.agent.billing == .api }
                let prices = api.compactMap(\.agent.costUSD)
                return BreakdownRow(name: name, cost: prices.isEmpty ? nil : prices.reduce(0, +),
                             tokens: items.reduce(0) { $0 + $1.agent.usage.total }, runs: items.count)
            }
            .sorted { ($0.cost ?? 0, $0.tokens) > ($1.cost ?? 0, $1.tokens) }
    }

    /// Every day of the period, including days with nothing, so gaps read as zero.
    private var dailyCosts: [(day: Date, cost: Double)] {
        let byDay = Dictionary(grouping: records, by: \.day).mapValues { $0.reduce(0) { $0 + ($1.agent.costUSD ?? 0) } }
        var days: [(Date, Double)] = []
        var day = period.start
        let today = Calendar.current.startOfDay(for: Date())
        while day <= today {
            days.append((day, byDay[day] ?? 0))
            day = Calendar.current.date(byAdding: .day, value: 1, to: day) ?? today.addingTimeInterval(86_400)
        }
        return days
    }

    private var dailyChart: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
            Text("Cost by day")
                .font(.system(size: DesignTokens.TextSize.section, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Chart {
                ForEach(dailyCosts, id: \.day) { item in
                    // Today stands out, as in docs/mockups/07-report.png.
                    BarMark(x: .value("Day", item.day, unit: .day), y: .value("$", item.cost), width: .ratio(0.6))
                        .foregroundStyle(Calendar.current.isDateInToday(item.day) ? Color.cyan : Color.accentColor)
                        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4))
                }
                if let selectedDay, let item = dailyCosts.first(where: { Calendar.current.isDate($0.day, inSameDayAs: selectedDay) }) {
                    RuleMark(x: .value("Day", item.day, unit: .day))
                        .foregroundStyle(.secondary.opacity(0.3))
                        .annotation(position: .top, overflowResolution: .init(x: .fit, y: .disabled)) {
                            VStack(spacing: 2) {
                                Text(Format.dayMonth(item.day)).font(.caption).foregroundStyle(.secondary)
                                Text(item.cost > 0 ? "≈ " + Format.dollars(item.cost) : "No API cost").font(.callout.weight(.semibold))
                            }
                            .padding(6)
                            .background(.background, in: RoundedRectangle(cornerRadius: 6))
                            .shadow(radius: 2)
                        }
                }
            }
            .chartXSelection(value: $selectedDay)
            .chartYAxis {
                AxisMarks { value in
                    AxisGridLine().foregroundStyle(.quaternary)
                    AxisValueLabel { Text(Format.dollars(value.as(Double.self))) }
                }
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .day, count: period == .month ? 5 : 1)) { _ in
                    AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                }
            }
            .frame(height: 220)
        }
    }

    // MARK: Export

    private func export(as type: UTType) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [type]
        panel.nameFieldStringValue = "ashterm-usage-\(period.rawValue).\(type == .json ? "json" : "csv")"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let data = type == .json ? jsonData() : Data(csvText().utf8)
        try? data.write(to: url, options: .atomic)
    }

    private func csvText() -> String {
        func field(_ value: String) -> String {
            value.contains(where: { ",\"\n".contains($0) }) ? "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : value
        }
        var lines = ["date,session,directory,agent,name,model,input,output,cache_read,cache_write,requests,cost_usd,billing"]
        for record in records {
            let agent = record.agent
            lines.append([
                ISO8601DateFormatter().string(from: agent.lastSeen), field(record.sessionName), field(record.directory),
                field(agent.label), field(agent.name ?? ""), field(agent.model ?? ""), String(agent.usage.input),
                String(agent.usage.output), String(agent.usage.cacheRead), String(agent.usage.cacheWrite),
                String(agent.requests), agent.costUSD.map { String(format: "%.4f", $0) } ?? "",
                agent.billing.rawValue,
            ].joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private func jsonData() -> Data {
        let objects: [[String: Any]] = records.map { record in
            let agent = record.agent
            return [
                "date": ISO8601DateFormatter().string(from: agent.lastSeen), "session": record.sessionName,
                "directory": record.directory, "agent": agent.label, "name": agent.name ?? NSNull(),
                "model": agent.model ?? NSNull(), "agentSessionID": agent.agentSessionID,
                "tokens": ["input": agent.usage.input, "output": agent.usage.output, "cacheRead": agent.usage.cacheRead,
                           "cacheWrite5m": agent.usage.cacheWrite5m, "cacheWrite1h": agent.usage.cacheWrite1h],
                "requests": agent.requests, "costUSD": agent.costUSD ?? NSNull(), "billing": agent.billing.rawValue,
            ]
        }
        return (try? JSONSerialization.data(withJSONObject: objects, options: [.prettyPrinted, .sortedKeys])) ?? Data()
    }
}

private struct StatTile: View {
    let title: LocalizedStringKey
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
            Text(title)
                .font(.system(size: DesignTokens.TextSize.body))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .help(title)
            Text(value)
                .font(.system(size: DesignTokens.TextSize.display, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(DesignTokens.Spacing.md)
        .dashboardCardBackground()
        .accessibilityElement(children: .combine)
    }
}

/// A table under a heading row of its own: the group name, Runs, Tokens and At API prices.
private struct BreakdownTable: View {
    let title: LocalizedStringKey
    let rows: [ReportView.BreakdownRow]
    let showsCost: Bool
    /// What a row shows for its key, e.g. a project's name for its path; the key goes to help.
    var label: (String) -> String = { $0 }

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: DesignTokens.Spacing.md, verticalSpacing: DesignTokens.Spacing.sm) {
            GridRow {
                Text(title).gridColumnAlignment(.leading)
                Text("Runs").gridColumnAlignment(.trailing)
                Text("Tokens").gridColumnAlignment(.trailing)
                if showsCost { Text("At API prices").gridColumnAlignment(.trailing) }
            }
            .font(.system(size: DesignTokens.TextSize.body, weight: .medium))
            .foregroundStyle(.secondary)
            .accessibilityAddTraits(.isHeader)
            ForEach(rows) { row in
                Divider().gridCellUnsizedAxes(.horizontal)
                GridRow {
                    Text(label(row.name))
                        .fontWeight(.semibold)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(row.name)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(String(row.runs))
                    Text(Format.tokens(row.tokens))
                    if showsCost {
                        Text(row.cost.map { "≈ " + Format.dollars($0) } ?? "—")
                            .fontWeight(.medium)
                            .accessibilityLabel(row.cost.map { Format.dollars($0) } ?? "No API cost")
                    }
                }
                .font(.system(size: DesignTokens.TextSize.body))
                .monospacedDigit()
            }
        }
    }
}
