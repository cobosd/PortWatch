import Foundation

enum Markdown {
    /// One Markdown table per section, ready to paste into a chat.
    static func tables(_ sections: [(title: String, entries: [PortEntry])], usage: (PortEntry) -> Usage?) -> String {
        let home = NSHomeDirectory()
        func cell(_ text: String) -> String { text.replacingOccurrences(of: "|", with: "\\|") }
        var out: [String] = []
        for section in sections where !section.entries.isEmpty {
            out.append("**\(section.title)**\n")
            out.append("| Port | Name | Process | PID | CPU | Memory | Reach | Folder |")
            out.append("| --- | --- | --- | --- | --- | --- | --- | --- |")
            for e in section.entries {
                let u = usage(e)
                let isContainer = e.container != nil
                let folder = isContainer || e.cwd == "/" ? "" :
                    (e.cwd.hasPrefix(home) ? "~" + e.cwd.dropFirst(home.count) : e.cwd)
                let cols = [String(e.port), e.title, isContainer ? "container" : e.process,
                            isContainer ? "" : String(e.pid), u?.cpuText ?? "", u?.memoryText ?? "",
                            e.exposed ? "LAN" : "local", folder]
                out.append("| " + cols.map(cell).joined(separator: " | ") + " |")
            }
            out.append("")
        }
        return out.joined(separator: "\n")
    }
}
