using System.Text.Json;
using System.Text.Json.Nodes;

namespace AnySnap;

public enum McpClient { Claude, Antigravity, Codex }

/// Adds AnySnap to the MCP configuration of AI clients (Claude Desktop, Google Antigravity).
public static class ClaudeConfig
{
    public static string DisplayName(McpClient c) => c switch
    {
        McpClient.Claude => "Claude Desktop",
        McpClient.Codex => "Codex",
        _ => "Antigravity",
    };

    public static string ReloadHint(McpClient c) => c switch
    {
        McpClient.Claude => L.T("完全退出 Claude 桌面版（托盘图标 → Quit）再重新打开。", "Quit Claude Desktop completely (tray icon → Quit) and open it again."),
        McpClient.Codex => L.T("重启 Codex。记得关掉 Codex 自带的屏幕快照快捷键，免得两个同时触发。", "Restart Codex. Turn off Codex's own screen-snapshot hotkey so both don't fire."),
        _ => L.T("在 Antigravity 的 MCP Servers 面板里点刷新，或者重启 Antigravity。", "In Antigravity open MCP Servers and click Refresh (or restart Antigravity)."),
    };

    public static string McpJson()
    {
        var obj = new JsonObject
        {
            ["mcpServers"] = new JsonObject
            {
                ["anysnap"] = Entry(),
            },
        };
        return obj.ToJsonString(new JsonSerializerOptions { WriteIndented = true });
    }

    static JsonObject Entry() => new()
    {
        ["command"] = Environment.ProcessPath,
        ["args"] = new JsonArray("mcp"),
    };

    /// Config files of the regular Claude installer and of the Microsoft Store (MSIX) version.
    public static List<string> ConfigFiles() => ConfigFiles(McpClient.Claude);

    public static List<string> ConfigFiles(McpClient client)
    {
        var list = new List<string>();
        if (client == McpClient.Codex)
        {
            list.Add(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), ".codex", "config.toml"));
            return list;
        }
        if (client == McpClient.Antigravity)
        {
            // Antigravity 2.0, IDE and CLI share %USERPROFILE%\.gemini\config\mcp_config.json;
            // older versions used .gemini\antigravity\mcp_config.json.
            var gemini = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), ".gemini");
            list.Add(Path.Combine(gemini, "config", "mcp_config.json"));
            var legacy = Path.Combine(gemini, "antigravity");
            if (Directory.Exists(legacy)) list.Add(Path.Combine(legacy, "mcp_config.json"));
            return list;
        }
        var roaming = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "Claude");
        if (Directory.Exists(roaming)) list.Add(Path.Combine(roaming, "claude_desktop_config.json"));
        var packages = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Packages");
        try
        {
            foreach (var pkg in Directory.GetDirectories(packages, "Claude_*"))
            {
                var dir = Path.Combine(pkg, "LocalCache", "Roaming", "Claude");
                if (Directory.Exists(dir)) list.Add(Path.Combine(dir, "claude_desktop_config.json"));
            }
        }
        catch { }
        return list;
    }

    public static List<string> Install() => Install(McpClient.Claude);

    /// Returns the files that were updated. A backup is written next to each existing file first.
    public static List<string> Install(McpClient client)
    {
        var done = new List<string>();
        if (client == McpClient.Codex)
        {
            var toml = ConfigFiles(client)[0];
            Directory.CreateDirectory(Path.GetDirectoryName(toml)!);
            var old = File.Exists(toml) ? File.ReadAllText(toml) : "";
            if (old.Length > 0) File.Copy(toml, toml + ".bak-anysnap-" + DateTime.Now.ToString("yyyyMMdd-HHmmss"), true);
            File.WriteAllText(toml, TomlWithAnySnap(old, Environment.ProcessPath!));
            done.Add(toml);
            return done;
        }
        foreach (var file in ConfigFiles(client))
        {
            JsonObject root;
            Directory.CreateDirectory(Path.GetDirectoryName(file)!);
            if (File.Exists(file))
            {
                var text = File.ReadAllText(file);
                root = (string.IsNullOrWhiteSpace(text) ? new JsonObject() : JsonNode.Parse(text) as JsonObject)
                       ?? throw new InvalidDataException(file + " is not a JSON object");
                File.Copy(file, file + ".bak-anysnap-" + DateTime.Now.ToString("yyyyMMdd-HHmmss"), true);
            }
            else
            {
                root = new JsonObject();
            }
            if (root["mcpServers"] is not JsonObject servers)
            {
                servers = new JsonObject();
                root["mcpServers"] = servers;
            }
            servers["anysnap"] = Entry();
            File.WriteAllText(file, root.ToJsonString(new JsonSerializerOptions { WriteIndented = true }));
            done.Add(file);
        }
        return done;
    }

    /// Replaces (or appends) the [mcp_servers.anysnap] table, leaving the rest of the file as is.
    public static string TomlWithAnySnap(string text, string command)
    {
        var esc = command.Replace("\\", "\\\\").Replace("\"", "\\\"");
        var block = "[mcp_servers.anysnap]\ncommand = \"" + esc + "\"\nargs = [\"mcp\"]\n";
        var kept = new List<string>();
        bool skipping = false;
        foreach (var raw in text.Replace("\r\n", "\n").Split('\n'))
        {
            var t = raw.Trim();
            if (t.StartsWith("[")) skipping = t == "[mcp_servers.anysnap]" || t.StartsWith("[mcp_servers.anysnap.");
            if (!skipping) kept.Add(raw);
        }
        var body = string.Join("\n", kept).TrimEnd('\n');
        return body.Length == 0 ? block : body + "\n\n" + block;
    }
}
