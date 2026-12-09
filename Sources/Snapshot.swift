import AppKit
import SwiftUI

/// Renders the menu to a PNG without showing it: `PortWatch --snapshot out.png [--dark] [--demo]`.
/// `--demo` uses made-up ports, for screenshots that are safe to publish. Add `-showOther YES` to open the second section.
@MainActor
enum Snapshot {
    static func write(to path: String, dark: Bool, demo: Bool) {
        _ = NSApplication.shared
        let store: PortStore
        if demo {
            store = PortStore(fixed: demoEntries, containerUsage: ["myapp-postgres-1": Usage(cpu: 0.4, memory: 148 << 20)])
        } else {
            let entries = Scanner.scan()
            store = PortStore(fixed: entries,
                              containerUsage: entries.contains { $0.container != nil } ? Scanner.containerUsage() : [:])
        }
        let view = PortList().environmentObject(store).environment(\.colorScheme, dark ? .dark : .light)
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        guard let png = bitmap.representation(using: .png, properties: [:]) else { return }
        do {
            try png.write(to: URL(fileURLWithPath: path))
            print("Wrote \(path)")
        } catch {
            print("Could not write \(path): \(error.localizedDescription)")
        }
    }

    private static var demoEntries: [PortEntry] {
        let code = NSHomeDirectory() + "/code"
        func process(_ port: Int, _ name: String, _ pid: Int32, _ cwd: String, lan: Bool = false, dev: Bool = true,
                     cpu: Double, mb: Int64) -> PortEntry {
            PortEntry(port: port, pid: pid, process: name, cwd: cwd, command: name, exposed: lan, isDev: dev,
                      container: nil, usage: Usage(cpu: cpu, memory: mb << 20))
        }
        return [
            process(3000, "node", 4821, code + "/myapp/web", lan: true, cpu: 2.4, mb: 312),
            PortEntry(port: 5432, pid: 733, process: "OrbStack Helper", cwd: "/", command: "", exposed: true,
                      isDev: true, container: "myapp-postgres-1", usage: nil),
            process(6379, "redis-server", 921, "/", cpu: 0.1, mb: 3),
            process(8787, "bun", 5190, code + "/myapp/server", cpu: 14, mb: 96),
            process(5000, "ControlCenter", 612, "/", lan: true, dev: false, cpu: 0.0, mb: 41),
            process(7000, "ControlCenter", 612, "/", lan: true, dev: false, cpu: 0.0, mb: 41),
            process(49213, "rapportd", 588, "/", lan: true, dev: false, cpu: 0.0, mb: 12),
        ]
    }
}
