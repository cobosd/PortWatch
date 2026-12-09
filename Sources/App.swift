import ServiceManagement
import SwiftUI

@MainActor
final class PortStore: ObservableObject {
    @Published var entries: [PortEntry] = []
    @Published var containerUsage: [String: Usage] = [:]
    private var timer: Timer?
    private var menuOpen = false
    private var statsRunning = false
    private var statsFetched = Date.distantPast
    private let queue = DispatchQueue(label: "local.portwatch.scan", qos: .utility)
    private let statsQueue = DispatchQueue(label: "local.portwatch.stats", qos: .utility)

    var dev: [PortEntry] { entries.filter(\.isDev) }
    var other: [PortEntry] { entries.filter { !$0.isDev } }

    init() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func usage(for entry: PortEntry) -> Usage? {
        entry.container.flatMap { containerUsage[$0] } ?? entry.usage
    }

    func setMenuOpen(_ open: Bool) {
        menuOpen = open
        if open { refresh() }
    }

    func refresh() {
        queue.async {
            let found = Scanner.scan()
            DispatchQueue.main.async {
                if self.entries != found { self.entries = found }
                self.refreshContainerUsage()
            }
        }
    }

    /// `docker stats` is slow, so it only runs while the menu is open, and at most every 6 seconds.
    private func refreshContainerUsage() {
        guard menuOpen, !statsRunning, Date().timeIntervalSince(statsFetched) > 6,
              entries.contains(where: { $0.container != nil }) else { return }
        statsRunning = true
        statsQueue.async {
            let usage = Scanner.containerUsage()
            DispatchQueue.main.async {
                self.containerUsage = usage
                self.statsFetched = Date()
                self.statsRunning = false
            }
        }
    }

    /// Stops what owns the port: the container if Docker publishes it, otherwise the process.
    func stop(_ entry: PortEntry, force: Bool = false) {
        guard entry.isDev else { return }
        if let container = entry.container, let docker = Scanner.docker {
            queue.async {
                _ = Scanner.run(docker, [force ? "kill" : "stop", container], timeout: 30)
                DispatchQueue.main.async { self.refresh() }
            }
        } else if entry.container == nil {
            kill(entry.pid, force ? SIGKILL : SIGTERM)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self.refresh() }
        }
    }
}

struct PortRow: View {
    static let height: CGFloat = 38
    let entry: PortEntry
    @EnvironmentObject var store: PortStore

    var body: some View {
        HStack(spacing: 8) {
            Text(verbatim: ":\(entry.port)")
                .font(.system(.body, design: .monospaced).weight(.semibold))
                .frame(width: 62, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(entry.title).lineLimit(1).truncationMode(.middle)
                    if entry.exposed {
                        Text("LAN").font(.system(size: 9, weight: .semibold))
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .background(.orange.opacity(0.25), in: Capsule())
                            .help("Listening on all network interfaces, not only this Mac")
                    }
                }
                Text(entry.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            if let usage = store.usage(for: entry) {
                VStack(alignment: .trailing, spacing: 1) {
                    Text(usage.cpuText)
                    Text(usage.memoryText)
                }
                .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                .frame(width: 56, alignment: .trailing)
                .help("CPU (percent of one core) and memory")
            }
            Button { NSWorkspace.shared.open(URL(string: "http://localhost:\(entry.port)")!) } label: {
                Image(systemName: "safari")
            }.help("Open http://localhost:\(String(entry.port))")
            if entry.isDev {
                Button { store.stop(entry) } label: { Image(systemName: "stop.circle") }
                    .help(entry.container == nil ? "Stop this process" : "Stop this container")
            }
        }
        .buttonStyle(.borderless)
        .frame(height: Self.height)
        .help(entry.command)
        .contextMenu {
            Button("Copy localhost:\(String(entry.port))") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString("localhost:\(entry.port)", forType: .string)
            }
            if entry.container == nil, !entry.cwd.isEmpty, entry.cwd != "/" {
                Button("Show Folder in Finder") { NSWorkspace.shared.open(URL(fileURLWithPath: entry.cwd)) }
            }
            if entry.isDev {
                Divider()
                Button("Stop") { store.stop(entry) }
                Button("Force Stop") { store.stop(entry, force: true) }
            }
        }
    }
}

struct LoginToggle: View {
    @State private var enabled = SMAppService.mainApp.status == .enabled

    var body: some View {
        Toggle("Launch at login", isOn: Binding(get: { enabled }, set: { wanted in
            do {
                if wanted { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {}
            enabled = SMAppService.mainApp.status == .enabled
        })).toggleStyle(.checkbox)
    }
}

/// Copies the listed ports as Markdown tables. Includes "Apps and system" only while that section is open.
struct CopyMarkdownButton: View {
    let includeOther: Bool
    @EnvironmentObject var store: PortStore
    @State private var copied = false

    var body: some View {
        Button(copied ? "Copied" : "Copy as Markdown") {
            var sections = [(title: "Dev ports", entries: store.dev)]
            if includeOther { sections.append((title: "Apps and system", entries: store.other)) }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(Markdown.tables(sections, usage: store.usage(for:)), forType: .string)
            copied = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
        }
        .disabled(store.entries.isEmpty)
    }
}

struct PortList: View {
    @EnvironmentObject var store: PortStore
    @AppStorage("showOther") private var showOther = false
    private let headerHeight: CGFloat = 30

    private var listHeight: CGFloat {
        var h = headerHeight + CGFloat(max(store.dev.count, 1)) * PortRow.height
        if !store.other.isEmpty {
            h += headerHeight + (showOther ? CGFloat(store.other.count) * PortRow.height : 0)
        }
        return min(h, 470)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Dev ports (\(store.dev.count))").font(.headline)
                        .frame(height: headerHeight, alignment: .leading)
                    if store.dev.isEmpty {
                        Text("Nothing is listening right now.").foregroundStyle(.secondary)
                            .frame(height: PortRow.height, alignment: .leading)
                    }
                    ForEach(store.dev) { PortRow(entry: $0) }
                    if !store.other.isEmpty {
                        Button { showOther.toggle() } label: {
                            HStack(spacing: 5) {
                                Image(systemName: showOther ? "chevron.down" : "chevron.right").font(.caption)
                                Text("Apps and system (\(store.other.count))")
                                Spacer()
                            }
                            .foregroundStyle(.secondary).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).frame(height: headerHeight)
                        if showOther { ForEach(store.other) { PortRow(entry: $0) } }
                    }
                }
                .padding(.horizontal, 12)
            }
            .frame(height: listHeight)
            Divider()
            HStack {
                LoginToggle()
                Spacer()
                CopyMarkdownButton(includeOther: showOther)
                Button("Quit") { NSApp.terminate(nil) }
            }
            .padding(.horizontal, 12)
        }
        .padding(.vertical, 10)
        .frame(width: 420)
        .onAppear { store.setMenuOpen(true) }
        .onDisappear { store.setMenuOpen(false) }
    }
}

struct PortWatchApp: App {
    @StateObject private var store = PortStore()

    /// The logo as a template image, so macOS tints it for light and dark menu bars.
    private static let menuIcon: NSImage? = {
        guard let image = Bundle.main.image(forResource: "MenuIcon") else { return nil }
        image.size = NSSize(width: 18, height: 18)
        image.isTemplate = true
        return image
    }()

    var body: some Scene {
        MenuBarExtra {
            PortList().environmentObject(store)
        } label: {
            if let icon = Self.menuIcon {
                Image(nsImage: icon)
            } else {
                Image(systemName: "point.3.connected.trianglepath.dotted")
            }
            if !store.dev.isEmpty { Text(verbatim: "\(store.dev.count)") }
        }
        .menuBarExtraStyle(.window)
    }
}

@main
enum Main {
    static func main() {
        // `--list` and `--markdown` print the current ports and exit, without starting the menu bar app.
        let args = CommandLine.arguments
        if args.contains("--list") || args.contains("--markdown") {
            let entries = Scanner.scan()
            let containers = entries.contains { $0.container != nil } ? Scanner.containerUsage() : [:]
            let usage: (PortEntry) -> Usage? = { e in e.container.flatMap { containers[$0] } ?? e.usage }
            if args.contains("--markdown") {
                print(Markdown.tables([("Dev ports", entries.filter(\.isDev)),
                                       ("Apps and system", entries.filter { !$0.isDev })], usage: usage))
            } else {
                for e in entries {
                    let u = usage(e)
                    print("\(e.isDev ? "dev  " : "other") :\(e.port)\t\(e.title)\t\(e.subtitle)\t\(e.exposed ? "LAN" : "local")\t\(u?.cpuText ?? "-")\t\(u?.memoryText ?? "-")")
                }
            }
            return
        }
        PortWatchApp.main()
    }
}
