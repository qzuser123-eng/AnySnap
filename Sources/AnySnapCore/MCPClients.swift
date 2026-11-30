#if os(macOS)
import Foundation

/// AI clients whose MCP configuration AnySnap can write for the user.
public enum MCPClient: String, CaseIterable {
    case claude        // Claude Desktop
    case antigravity   // Google Antigravity (2.0 app, IDE and CLI share one config)

    public var displayName: String {
        switch self {
        case .claude: return "Claude Desktop"
        case .antigravity: return "Antigravity"
        }
    }

    /// What the user has to do after the config was written.
    public var reloadHint: String {
        switch self {
        case .claude: return "Quit Claude Desktop completely (⌘Q) and open it again."
        case .antigravity: return "In Antigravity open MCP Servers and click Refresh (or restart Antigravity)."
        }
    }

    public var reloadHintZh: String {
        switch self {
        case .claude: return "完全退出 Claude 桌面版（⌘Q）再重新打开。"
        case .antigravity: return "在 Antigravity 的 MCP Servers 面板里点刷新，或者重启 Antigravity。"
        }
    }

    private static var home: URL { FileManager.default.homeDirectoryForCurrentUser }

    /// Config files to update. Claude: only when Claude Desktop has created its folder.
    /// Antigravity: ~/.gemini/config/mcp_config.json (current), plus the older
    /// ~/.gemini/antigravity/mcp_config.json when that folder exists.
    public var configFiles: [URL] {
        let fm = FileManager.default
        switch self {
        case .claude:
            let dir = Self.home.appendingPathComponent("Library/Application Support/Claude")
            return fm.fileExists(atPath: dir.path) ? [dir.appendingPathComponent("claude_desktop_config.json")] : []
        case .antigravity:
            var files = [Self.home.appendingPathComponent(".gemini/config/mcp_config.json")]
            let legacy = Self.home.appendingPathComponent(".gemini/antigravity")
            if fm.fileExists(atPath: legacy.path) {
                files.append(legacy.appendingPathComponent("mcp_config.json"))
            }
            return files
        }
    }

    public enum ConnectError: LocalizedError {
        case notInstalled(String)
        case notAnObject(String)

        public var errorDescription: String? {
            switch self {
            case .notInstalled(let name): return "\(name) was not found on this Mac. Install and open it once, then try again."
            case .notAnObject(let path): return "\(path) is not a JSON object; fix or remove it and try again."
            }
        }
    }

    /// Adds (or updates) the "anysnap" server in every config file. Each existing file is
    /// backed up next to itself first. Returns the files that were written.
    @discardableResult
    public func connect(command: String) throws -> [URL] {
        let files = configFiles
        if files.isEmpty { throw ConnectError.notInstalled(displayName) }
        let fm = FileManager.default
        let stamp: String = {
            let f = DateFormatter()
            f.dateFormat = "yyyyMMdd-HHmmss"
            return f.string(from: Date())
        }()
        var written: [URL] = []
        for file in files {
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            var root: [String: Any] = [:]
            if let data = try? Data(contentsOf: file), !data.isEmpty,
               !(String(data: data, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    throw ConnectError.notAnObject(file.path)
                }
                root = obj
                try? fm.copyItem(at: file, to: URL(fileURLWithPath: file.path + ".bak-anysnap-" + stamp))
            }
            var servers = root["mcpServers"] as? [String: Any] ?? [:]
            servers["anysnap"] = ["command": command, "args": ["mcp"]]
            root["mcpServers"] = servers
            let out = try JSONSerialization.data(withJSONObject: root,
                                                 options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            try out.write(to: file, options: .atomic)
            written.append(file)
        }
        return written
    }

    /// JSON snippet for clients AnySnap doesn't configure itself.
    public static func snippet(command: String) -> String {
        """
        {
          "mcpServers": {
            "anysnap": {
              "command": "\(command)",
              "args": ["mcp"]
            }
          }
        }
        """
    }
}
#endif
