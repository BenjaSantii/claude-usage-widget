import SwiftUI
import WidgetKit

let autoRefreshSeconds = 900
let home = FileManager.default.homeDirectoryForCurrentUser
let cacheDir = home.appendingPathComponent("Library/Caches/agent-kit")
let configFile = home.appendingPathComponent(".config/claude-usage/config.json")

struct Account: Codable {
    let profile: String
    let name: String
}

struct Config: Codable {
    let accounts: [Account]
}

func loadAccounts() -> [Account] {
    guard let data = try? Data(contentsOf: configFile),
          let config = try? JSONDecoder().decode(Config.self, from: data) else { return [] }
    return config.accounts
}

@MainActor
final class Usage: ObservableObject {
    @Published var accounts: [Account] = []
    @Published var snapshots: [String: Snapshot] = [:]
    @Published var errors: [String: String] = [:]
    @Published var refreshing = false
    @Published var now = Date()
    private var running = false
    private var exported: Data?

    init() {
        let observer = Unmanaged.passUnretained(self).toOpaque()
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(), observer,
            { _, observer, _, _, _ in
                guard let observer else { return }
                let usage = Unmanaged<Usage>.fromOpaque(observer).takeUnretainedValue()
                Task { @MainActor in usage.runScript(force: true) }
            },
            refreshRequest as CFString, nil, .deliverImmediately)
        tick()
        let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
    }

    func tick() {
        now = Date()
        load()
        runScript(force: false)
    }

    func load() {
        accounts = loadAccounts()
        var snaps: [String: Snapshot] = [:]
        var errs: [String: String] = [:]
        for account in accounts {
            let file = cacheDir.appendingPathComponent("rate-limits-\(account.profile).json")
            if let data = try? Data(contentsOf: file),
               let snap = try? JSONDecoder().decode(Snapshot.self, from: data) {
                snaps[account.profile] = snap
            }
            let errFile = cacheDir.appendingPathComponent("usage-refresh-error-\(account.profile).txt")
            if let text = try? String(contentsOf: errFile, encoding: .utf8) {
                errs[account.profile] = text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        snapshots = snaps
        errors = errs
        let lock = cacheDir.appendingPathComponent("usage-refresh.lock").path
        refreshing = running || FileManager.default.fileExists(atPath: lock)
        exportForWidget()
    }

    private func exportForWidget() {
        let rows = accounts.map {
            AccountUsage(profile: $0.profile, name: $0.name, snapshot: snapshots[$0.profile], error: errors[$0.profile])
        }
        guard let data = try? JSONEncoder().encode(rows), data != exported,
              let dir = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard (try? data.write(to: dir.appendingPathComponent(sharedFile), options: .atomic)) != nil else { return }
        exported = data
        WidgetCenter.shared.reloadAllTimelines()
    }

    func runScript(force: Bool) {
        guard !running,
              let script = Bundle.main.path(forResource: "claude-usage-refresh", ofType: "sh") else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [script]
            + (force ? [] : ["--if-older", String(autoRefreshSeconds)])
            + accounts.map(\.profile)
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { _ in
            Task { @MainActor in
                self.running = false
                self.now = Date()
                self.load()
            }
        }
        do {
            try process.run()
            running = true
            if force { refreshing = true }
        } catch {}
    }
}

struct UsageView: View {
    @ObservedObject var usage: Usage

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Uso de Claude").font(.system(size: 13, weight: .semibold))
                Spacer()
                if usage.refreshing {
                    Text("actualizando…").foregroundStyle(.secondary)
                } else {
                    Button { usage.runScript(force: true) } label: {
                        Text("↻ actualizar").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            if usage.accounts.isEmpty {
                Text("Sin cuentas en ~/.config/claude-usage/config.json").foregroundStyle(.secondary)
            }
            ForEach(usage.accounts, id: \.profile) { account in
                let snap = usage.snapshots[account.profile]
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(account.name).fontWeight(.semibold)
                        Spacer()
                        Text(parseDate(snap?.updatedAt).map { "actualizado hace \(duration(usage.now.timeIntervalSince($0)))" } ?? "sin sesiones aún")
                            .foregroundStyle(.secondary)
                    }
                    if let error = usage.errors[account.profile] {
                        Text(errorText(error))
                            .foregroundStyle(Color(red: 1, green: 0.37, blue: 0.34))
                            .help(error)
                    }
                    WindowRow(label: "5h", limit: snap?.rateLimits?.first { $0.kind == "five_hour" }, now: usage.now)
                    WindowRow(label: "7d", limit: snap?.rateLimits?.first { $0.kind == "seven_day" }, now: usage.now)
                }
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(Color(white: 0.95))
        .padding(.vertical, 14)
        .padding(.horizontal, 16)
        .frame(width: 292)
        .background(Color(red: 0.08, green: 0.08, blue: 0.086).opacity(0.72))
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .environment(\.colorScheme, .dark)
        .fixedSize()
    }
}

final class ClickableHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let usage = Usage()
    private var windows: [(NSWindow, NSScreen)] = []
    private let top: CGFloat = 48
    private let left: CGFloat = 24

    func applicationDidFinishLaunching(_ notification: Notification) {
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.buildWindows() }
        }
        buildWindows()
    }

    private func buildWindows() {
        windows.forEach { $0.0.close() }
        windows = NSScreen.screens.map { screen in
            let host = ClickableHostingView(rootView: UsageView(usage: usage))
            let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
            NotificationCenter.default.addObserver(
                forName: NSWindow.didResizeNotification, object: window, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.place() }
            }
            window.setContentSize(host.fittingSize)
            return (window, screen)
        }
        place()
        windows.forEach { $0.0.orderFront(nil) }
    }

    private func place() {
        for (window, screen) in windows {
            let origin = NSPoint(x: screen.frame.minX + left, y: screen.frame.maxY - top - window.frame.height)
            if window.frame.origin != origin { window.setFrameOrigin(origin) }
        }
    }
}

@main
struct ClaudeUsageBarApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Settings { EmptyView() }
    }
}
