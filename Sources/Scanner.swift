import Darwin
import Foundation

/// CPU (percent of one core) and memory (bytes) of a process or container.
struct Usage: Hashable {
    let cpu: Double
    let memory: Int64

    var cpuText: String { String(format: cpu >= 10 ? "%.0f%%" : "%.1f%%", cpu) }
    var memoryText: String {
        let mb = Double(memory) / 1_048_576
        return mb >= 1024 ? String(format: "%.1f GB", mb / 1024) : String(format: "%.0f MB", mb)
    }
}

struct PortEntry: Identifiable, Hashable {
    let port: Int
    let pid: Int32
    let process: String
    let cwd: String
    let command: String
    let exposed: Bool        // bound to more than loopback, so reachable from the network
    let isDev: Bool
    let container: String?   // Docker container that publishes this port, if any
    let usage: Usage?        // of the listening process; containers get theirs from `docker stats`
    var id: String { "\(pid):\(port)" }

    /// Short label for where the process runs, e.g. "myapp/server".
    var project: String {
        let home = NSHomeDirectory()
        if cwd == home || cwd.hasPrefix(home + "/") {
            let parts = cwd.dropFirst(home.count).split(separator: "/")
            return parts.isEmpty ? "~" : parts.suffix(2).joined(separator: "/")
        }
        return ""
    }
    var title: String { container ?? (project.isEmpty ? process : project) }
    var subtitle: String {
        if container != nil { return "container · \(process)" }
        return project.isEmpty ? "pid \(pid)" : "\(process) · pid \(pid)"
    }
}

/// Finds listening TCP ports. Call from one serial queue: the Docker lookup is cached in static state.
enum Scanner {
    /// Services that count as development even when their working folder says nothing.
    static let devNames: Set<String> = [
        "postgres", "redis-server", "mysqld", "mariadbd", "mongod", "memcached", "nginx", "httpd",
        "caddy", "ollama", "minio", "clickhouse", "elasticsearch", "rabbitmq-server",
    ]
    /// Working folders that mean "an installed app or the system", not something you started for a project.
    static let systemFolders = ["/Applications", "/System", "/Library", "/usr", "/private/var", "/var",
                                NSHomeDirectory() + "/Library"]
    /// macOS hands out ports from here up on its own, so nobody chose them.
    static let firstEphemeralPort = 49152
    static let dockerPaths = ["/usr/local/bin/docker", "/opt/homebrew/bin/docker",
                              NSHomeDirectory() + "/.orbstack/bin/docker"]

    private static var dockerCache: (ports: Set<Int>, at: Date, names: [Int: String]) = ([], .distantPast, [:])

    static func run(_ path: String, _ args: [String], timeout: TimeInterval = 5) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return "" }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { if p.isRunning { p.terminate() } }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    static var docker: String? { dockerPaths.first { FileManager.default.isExecutableFile(atPath: $0) } }

    static func executablePath(_ pid: Int32) -> String {
        var buf = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        return proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 ? String(cString: buf) : ""
    }

    static func workingDirectory(_ pid: Int32) -> String {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) > 0 else { return "" }
        return withUnsafePointer(to: &info.pvi_cdir.vip_path) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
        }
    }

    /// Host port -> container name, from `docker ps`. Re-read when the published ports change, or every 30s.
    static func containerNames(for ports: Set<Int>) -> [Int: String] {
        guard !ports.isEmpty, let docker else { return [:] }
        if dockerCache.ports == ports, Date().timeIntervalSince(dockerCache.at) < 30 { return dockerCache.names }
        var names: [Int: String] = [:]
        for line in run(docker, ["ps", "--format", "{{.Names}}\t{{.Ports}}"]).split(separator: "\n") {
            let cols = line.split(separator: "\t", maxSplits: 1)
            guard cols.count == 2 else { continue }
            // e.g. "0.0.0.0:6380->6379/tcp, [::]:6380->6379/tcp" or "0.0.0.0:8000-8002->8000-8002/tcp"
            for mapping in cols[1].components(separatedBy: ", ") {
                guard let arrow = mapping.range(of: "->"),
                      let colon = mapping[..<arrow.lowerBound].lastIndex(of: ":") else { continue }
                let bounds = mapping[mapping.index(after: colon)..<arrow.lowerBound].split(separator: "-").compactMap { Int($0) }
                guard let first = bounds.first, let last = bounds.last, last - first < 1000 else { continue }
                for port in first...max(first, last) { names[port] = String(cols[0]) }
            }
        }
        dockerCache = (ports, Date(), names)
        return names
    }

    /// Container name -> usage, from `docker stats`. Takes a second or two, so keep it off the scan queue.
    static func containerUsage() -> [String: Usage] {
        guard let docker else { return [:] }
        let units: [(String, Double)] = [("GiB", 1_073_741_824), ("MiB", 1_048_576), ("KiB", 1024), ("B", 1)]
        var result: [String: Usage] = [:]
        let raw = run(docker, ["stats", "--no-stream", "--format", "{{.Name}}\t{{.CPUPerc}}\t{{.MemUsage}}"], timeout: 15)
        for line in raw.split(separator: "\n") {
            let cols = line.split(separator: "\t")
            guard cols.count == 3, let cpu = Double(cols[1].dropLast()) else { continue }   // "0.15%"
            let used = cols[2].split(separator: "/").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""  // "45.3MiB"
            guard let (suffix, factor) = units.first(where: { used.hasSuffix($0.0) }),
                  let value = Double(used.dropLast(suffix.count)) else { continue }
            result[String(cols[0])] = Usage(cpu: cpu, memory: Int64(value * factor))
        }
        return result
    }

    static func scan() -> [PortEntry] {
        // lsof -F prints one field per line: p<pid>, f<fd>, n<address:port>
        let raw = run("/usr/sbin/lsof", ["-nP", "-iTCP", "-sTCP:LISTEN", "-F", "pn"])
        var bindings: [Int32: [Int: Bool]] = [:]   // pid -> port -> exposed
        var pid: Int32 = 0
        for line in raw.split(separator: "\n") {
            guard let kind = line.first else { continue }
            let value = line.dropFirst()
            if kind == "p" {
                pid = Int32(value) ?? 0
            } else if kind == "n", pid != 0, let colon = value.lastIndex(of: ":"),
                      let port = Int(value[value.index(after: colon)...]) {
                let host = String(value[..<colon])
                let loopback = host == "127.0.0.1" || host == "[::1]" || host == "localhost"
                bindings[pid, default: [:]][port] = (bindings[pid]?[port] ?? false) || !loopback
            }
        }
        bindings[getpid()] = nil
        guard !bindings.isEmpty else { return [] }

        var commands: [Int32: String] = [:]
        var usages: [Int32: Usage] = [:]
        let pids = bindings.keys.map(String.init).joined(separator: ",")
        for line in run("/bin/ps", ["-ww", "-o", "pid=,%cpu=,rss=,command=", "-p", pids]).split(separator: "\n") {
            let cols = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
            guard cols.count == 4, let p = Int32(cols[0]) else { continue }
            commands[p] = String(cols[3])
            if let cpu = Double(cols[1].replacingOccurrences(of: ",", with: ".")), let rssKB = Int64(cols[2]) {
                usages[p] = Usage(cpu: cpu, memory: rssKB * 1024)
            }
        }

        struct Proc { let pid: Int32, name: String, path: String, cwd: String, isDocker: Bool, ports: [Int: Bool] }
        var procs: [Proc] = []
        for (pid, ports) in bindings {
            let path = executablePath(pid)
            guard !path.isEmpty else { continue }   // exited while we were looking
            let name = (path as NSString).lastPathComponent
            let lower = path.lowercased()
            procs.append(Proc(pid: pid, name: name, path: path, cwd: workingDirectory(pid),
                              isDocker: lower.contains("orbstack") || lower.contains("docker"), ports: ports))
        }
        let containers = containerNames(for: Set(procs.filter(\.isDocker).flatMap { $0.ports.keys }))

        var result: [PortEntry] = []
        for proc in procs {
            let inWorkFolder = !proc.cwd.isEmpty && proc.cwd != "/"
                && !systemFolders.contains { proc.cwd == $0 || proc.cwd.hasPrefix($0 + "/") }
            let devProcess = !proc.isDocker && (inWorkFolder || devNames.contains(proc.name.lowercased()))
            for (port, exposed) in proc.ports {
                let container = proc.isDocker ? containers[port] : nil
                let isDev = container != nil || (devProcess && port < firstEphemeralPort)
                result.append(PortEntry(port: port, pid: proc.pid, process: proc.name, cwd: proc.cwd,
                                        command: commands[proc.pid] ?? proc.path, exposed: exposed,
                                        isDev: isDev, container: container,
                                        usage: container == nil ? usages[proc.pid] : nil))
            }
        }
        return result.sorted { ($0.port, $0.pid) < ($1.port, $1.pid) }
    }
}
