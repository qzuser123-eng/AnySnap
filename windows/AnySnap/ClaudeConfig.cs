using System.Text.Json;
using System.Text.Json.Nodes;

namespace AnySnap;

public enum McpClient { Claude, Antigravity }

/// Adds AnySnap to the MCP configuration of AI clients (Claude Desktop, Google Antigravity).
public static class ClaudeConfig
{
    public static string DisplayName(McpClient c) => c switch
    {
        McpClient.Claude => "Claude Desktop",
        _ => "Antigravity",
    };

    public static string ReloadHint(McpClient c) => c switch
    {
        McpClient.Claude => L.T("完全退出 Claude 桌面版（托盘图标 → Quit）再重新打开。", "Quit Claude Desktop completely (tray icon → Quit) and open it again."),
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
}
