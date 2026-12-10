import SwiftUI

let appGroup = Bundle.main.object(forInfoDictionaryKey: "AppGroup") as? String ?? ""
let sharedFile = "usage.json"
let refreshRequest = "claudeusage.refresh-request"

struct AccountUsage: Codable {
    let profile: String
    let name: String
    let snapshot: Snapshot?
    let error: String?
}

func errorText(_ error: String) -> String {
    error.range(of: "login|authenticat", options: [.regularExpression, .caseInsensitive]) != nil
        ? "login vencido" : "no se pudo actualizar"
}

struct Limit: Codable {
    let kind: String
    let percentUsed: Double
    let resetsAt: String?
}

struct Snapshot: Codable {
    let updatedAt: String
    let rateLimits: [Limit]?
}

func parseDate(_ text: String?) -> Date? {
    guard let text else { return nil }
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let date = formatter.date(from: text) { return date }
    formatter.formatOptions = [.withInternetDateTime]
    return formatter.date(from: text)
}

func duration(_ seconds: TimeInterval) -> String {
    let mins = max(0, Int((seconds / 60).rounded()))
    if mins < 60 { return "\(mins)m" }
    let h = mins / 60
    return h >= 24 ? "\(h / 24)d \(h % 24)h" : "\(h)h \(mins % 60)m"
}

func shownPercent(_ limit: Limit, now: Date) -> Int {
    if let reset = parseDate(limit.resetsAt), reset <= now { return 0 }
    return Int(limit.percentUsed.rounded())
}

func barColor(_ pct: Int) -> Color {
    if pct >= 90 { return Color(red: 1, green: 0.37, blue: 0.34) }
    if pct >= 70 { return Color(red: 1, green: 0.74, blue: 0.18) }
    return Color(red: 0.16, green: 0.78, blue: 0.25)
}

struct WindowRow: View {
    let label: String
    let limit: Limit?
    let now: Date

    var body: some View {
        HStack(spacing: 8) {
            Text(label).frame(width: 20, alignment: .leading).foregroundStyle(.secondary)
            if let limit {
                let pct = shownPercent(limit, now: now)
                let reset = parseDate(limit.resetsAt)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.quaternary)
                        Capsule().fill(barColor(pct))
                            .frame(width: geo.size.width * CGFloat(min(100, pct)) / 100)
                    }
                }
                .frame(height: 6)
                Text("\(pct)%").monospacedDigit().frame(width: 36, alignment: .trailing)
                Text(reset.map { $0 > now ? duration($0.timeIntervalSince(now)) : "" } ?? "")
                    .monospacedDigit().foregroundStyle(.secondary).frame(width: 52, alignment: .trailing)
            } else {
                Text("sin datos").foregroundStyle(.secondary)
                Spacer()
            }
        }
    }
}

