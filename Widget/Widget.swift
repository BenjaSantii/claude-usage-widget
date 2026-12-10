import AppIntents
import SwiftUI
import WidgetKit

struct RefreshIntent: AppIntent {
    static let title: LocalizedStringResource = "Actualizar uso de Claude"

    func perform() async throws -> some IntentResult {
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(refreshRequest as CFString), nil, nil, true)
        return .result()
    }
}

struct UsageEntry: TimelineEntry {
    let date: Date
    let rows: [AccountUsage]
}

struct Provider: TimelineProvider {
    func read() -> [AccountUsage] {
        guard let dir = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup),
              let data = try? Data(contentsOf: dir.appendingPathComponent(sharedFile)),
              let rows = try? JSONDecoder().decode([AccountUsage].self, from: data) else { return [] }
        return rows
    }

    func placeholder(in context: Context) -> UsageEntry {
        UsageEntry(date: Date(), rows: ["Cuenta 1", "Cuenta 2"].map { AccountUsage(profile: $0, name: $0, snapshot: nil, error: nil) })
    }

    func getSnapshot(in context: Context, completion: @escaping (UsageEntry) -> Void) {
        completion(UsageEntry(date: Date(), rows: read()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<UsageEntry>) -> Void) {
        let now = Date()
        let rows = read()
        let entries = (0..<6).map { UsageEntry(date: now.addingTimeInterval(Double($0) * 300), rows: rows) }
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(1800))))
    }
}

struct AccountBlock: View {
    let row: AccountUsage
    let now: Date
    let compact: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(row.name).fontWeight(.semibold)
                Spacer()
                if let error = row.error {
                    Text(errorText(error)).foregroundStyle(Color(red: 1, green: 0.37, blue: 0.34)).lineLimit(1)
                } else if !compact {
                    Text(parseDate(row.snapshot?.updatedAt).map { "hace \(duration(now.timeIntervalSince($0)))" } ?? "sin datos")
                        .foregroundStyle(.secondary)
                }
            }
            if compact {
                CompactRow(label: "5h", limit: row.snapshot?.rateLimits?.first { $0.kind == "five_hour" }, now: now)
                CompactRow(label: "7d", limit: row.snapshot?.rateLimits?.first { $0.kind == "seven_day" }, now: now)
            } else {
                WindowRow(label: "5h", limit: row.snapshot?.rateLimits?.first { $0.kind == "five_hour" }, now: now)
                WindowRow(label: "7d", limit: row.snapshot?.rateLimits?.first { $0.kind == "seven_day" }, now: now)
            }
        }
    }
}

struct CompactRow: View {
    let label: String
    let limit: Limit?
    let now: Date

    var body: some View {
        HStack(spacing: 5) {
            Text(label).foregroundStyle(.secondary).frame(width: 16, alignment: .leading)
            let pct = limit.map { shownPercent($0, now: now) }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule().fill(barColor(pct ?? 0))
                        .frame(width: geo.size.width * CGFloat(min(100, pct ?? 0)) / 100)
                }
            }
            .frame(height: 5)
            Text(pct.map { "\($0)%" } ?? "–").monospacedDigit().frame(width: 30, alignment: .trailing)
        }
    }
}

struct UsageWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: UsageEntry

    var header: some View {
        HStack {
            Text("Uso de Claude").fontWeight(.semibold)
            Spacer()
            Button(intent: RefreshIntent()) {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
        }
    }

    var body: some View {
        Group {
            if family == .systemLarge {
                VStack(alignment: .leading, spacing: 10) {
                    header
                    ForEach(entry.rows, id: \.profile) { AccountBlock(row: $0, now: entry.date, compact: false) }
                    Spacer(minLength: 0)
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    header
                    Grid(horizontalSpacing: 14, verticalSpacing: 8) {
                        ForEach(Array(stride(from: 0, to: entry.rows.count, by: 2)), id: \.self) { i in
                            GridRow {
                                AccountBlock(row: entry.rows[i], now: entry.date, compact: true)
                                if i + 1 < entry.rows.count {
                                    AccountBlock(row: entry.rows[i + 1], now: entry.date, compact: true)
                                }
                            }
                        }
                    }
                }
            }
        }
        .font(.system(size: 11))
        .containerBackground(.fill.tertiary, for: .widget)
    }
}

@main
struct UsageWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ClaudeUsage", provider: Provider()) { entry in
            UsageWidgetView(entry: entry)
        }
        .configurationDisplayName("Uso de Claude")
        .description("Límites de 5h y 7d de tus cuentas de Claude.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}
