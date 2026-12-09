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

    private let live: Bool

    init() {
        live = true
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    /// A store with fixed contents that never scans, for `--snapshot`.
    init(fixed entries: [PortEntry], containerUsage: [String: Usage] = [:]) {
        live = false
        self.entries = entries
        self.containerUsage = containerUsage
    }

    func usage(for entry: PortEntry) -> Usage? {
        entry.container.flatMap { containerUsage[$0] } ?? entry.usage
    }

    func setMenuOpen(_ open: Bool) {
        menuOpen = open
        if open { refresh() }
    }

    func refresh() {
        guard live else { return }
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

struct ColumnHeader: View {
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 8) {
            Text("port").frame(width: Metrics.portWidth, alignment: .leading)
            Text("process")
            Spacer(minLength: 4)
            Text("cpu / mem").frame(width: Metrics.usageWidth, alignment: .trailing)
            Color.clear.frame(width: Metrics.actionsWidth, height: 1)
        }
        .font(Mono.font(10))
        .foregroundStyle(theme.muted)
        .padding(.horizontal, Metrics.cellPadding)
        .frame(height: Metrics.columnHeaderHeight)
        .overlay(alignment: .bottom) { Rectangle().fill(theme.rule).frame(height: 1) }
    }
}

struct PortRow: View {
    let entry: PortEntry
    let striped: Bool
    @EnvironmentObject var store: PortStore
    @Environment(\.theme) private var theme
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            Text(verbatim: ":\(entry.port)")
                .font(Mono.font(12, .bold))
                .frame(width: Metrics.portWidth, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(entry.title).font(Mono.font(12)).lineLimit(1).truncationMode(.middle)
                    if entry.exposed {
                        Text("LAN").font(Mono.font(9, .bold))
                            .foregroundStyle(Theme.orangeInk)
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .background(Theme.orange, in: RoundedRectangle(cornerRadius: 2))
                            .fixedSize()
                            .help("Listening on all network interfaces, not only this Mac")
                    }
                }
                Text(entry.subtitle).font(Mono.font(10.5)).foregroundStyle(theme.muted).lineLimit(1)
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 1) {
                if let usage = store.usage(for: entry) {
                    Text(usage.cpuText).font(Mono.font(12))
                    Text(usage.memoryText).font(Mono.font(10.5)).foregroundStyle(theme.muted)
                }
            }
            .frame(width: Metrics.usageWidth, alignment: .trailing)
            .help("CPU (percent of one core) and memory")
            HStack(spacing: 8) {
                TextLink(title: "open") { NSWorkspace.shared.open(URL(string: "http://localhost:\(entry.port)")!) }
                    .help("Open http://localhost:\(String(entry.port))")
                if entry.isDev {
                    TextLink(title: "stop", warns: true) { store.stop(entry) }
                        .help(entry.container == nil ? "Stop this process" : "Stop this container")
                }
            }
            .frame(width: Metrics.actionsWidth, alignment: .trailing)
        }
        .padding(.horizontal, Metrics.cellPadding)
        .frame(height: Metrics.rowHeight)
        .background(hovering ? theme.hover : striped ? theme.stripe : .clear)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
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

/// The column header and one row per port, to go inside a card.
struct PortTable: View {
    let entries: [PortEntry]
    @Environment(\.theme) private var theme

    var body: some View {
        ColumnHeader()
        if entries.isEmpty {
            Text("Nothing is listening right now.")
                .font(Mono.font(12)).foregroundStyle(theme.muted)
                .padding(.horizontal, Metrics.cellPadding)
                .frame(height: Metrics.rowHeight)
        }
        ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
            PortRow(entry: entry, striped: index % 2 == 1)
        }
    }
}

/// An ASCII checkbox: `[x] Launch at login`.
struct LoginToggle: View {
    @State private var enabled = SMAppService.mainApp.status == .enabled

    var body: some View {
        Button {
            do {
                if enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
            } catch {}
            enabled = SMAppService.mainApp.status == .enabled
        } label: {
            Text(verbatim: "[\(enabled ? "x" : " ")] Launch at login")
                .font(Mono.font(11))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Copies the listed ports as Markdown tables. Includes "Apps and system" only while that section is open.
struct CopyMarkdownButton: View {
    let includeOther: Bool
    @EnvironmentObject var store: PortStore
    @State private var copied = false

    var body: some View {
        Button {
            var sections = [(title: "Dev ports", entries: store.dev)]
            if includeOther { sections.append((title: "Apps and system", entries: store.other)) }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(Markdown.tables(sections, usage: store.usage(for:)), forType: .string)
            copied = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
        } label: {
            // Both labels are laid out, so the button keeps one width.
            ZStack {
                Text("Copy as Markdown").opacity(copied ? 0 : 1)
                Text("Copied").opacity(copied ? 1 : 0)
            }
        }
        .buttonStyle(RaisedButtonStyle(primary: true))
        .disabled(store.entries.isEmpty)
    }
}

struct PortList: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        PortPanel().environment(\.theme, .of(scheme))
    }
}

struct PortPanel: View {
    @EnvironmentObject var store: PortStore
    @Environment(\.theme) private var theme
    @AppStorage("showOther") private var showOther = false
    private let sectionGap: CGFloat = 8
    private let toggleHeight: CGFloat = 24

    private var otherTitle: String {
        "\(showOther ? "▼" : "▶") Apps and system (\(store.other.count))"
    }

    private var listHeight: CGFloat {
        var h = Metrics.cardHeight(rows: max(store.dev.count, 1))
        if !store.other.isEmpty {
            h += sectionGap + (showOther ? Metrics.cardHeight(rows: store.other.count) : toggleHeight)
        }
        return min(h, 480)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Rectangle().fill(Theme.signal).frame(width: 9, height: 9)
                Text("portwatch").font(Mono.font(14, .bold))
                Spacer()
                Text(verbatim: "\(store.dev.count) dev · \(store.other.count) other")
                    .font(Mono.font(10.5)).foregroundStyle(theme.muted)
            }
            .padding(.horizontal, Metrics.margin)
            // No scroll bar: on Macs that always show one it takes a strip off the cards' right edge.
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: sectionGap) {
                    Card {
                        Text(verbatim: "Dev ports (\(store.dev.count))")
                    } content: {
                        PortTable(entries: store.dev)
                    }
                    if !store.other.isEmpty {
                        if showOther {
                            Card {
                                Button { showOther = false } label: { Text(otherTitle).contentShape(Rectangle()) }
                                    .buttonStyle(.plain)
                            } content: {
                                PortTable(entries: store.other)
                            }
                        } else {
                            Button { showOther = true } label: {
                                Text(otherTitle).font(Mono.font(12, .bold))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.leading, 16)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).frame(height: toggleHeight)
                        }
                    }
                }
                .padding(.horizontal, Metrics.margin)
            }
            .frame(height: listHeight)
            DottedRule().padding(.horizontal, Metrics.margin)
            HStack(spacing: 10) {
                LoginToggle()
                Spacer()
                CopyMarkdownButton(includeOther: showOther)
                Button("Quit") { NSApp.terminate(nil) }.buttonStyle(RaisedButtonStyle())
            }
            .padding(.horizontal, Metrics.margin)
            .padding(.trailing, 2)
        }
        .padding(.top, 12)
        .padding(.bottom, 14)
        .frame(width: Metrics.width)
        .foregroundStyle(theme.ink)
        .background(theme.background)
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
    @MainActor static func main() {
        // `--list`, `--markdown` and `--snapshot` do one thing and exit, without starting the menu bar app.
        let args = CommandLine.arguments
        if let flag = args.firstIndex(of: "--snapshot"), flag + 1 < args.count {
            Snapshot.write(to: args[flag + 1], dark: args.contains("--dark"), demo: args.contains("--demo"))
            return
        }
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
