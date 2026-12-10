using System.Diagnostics;

namespace AnySnap;

/// Remembers the AI agent app the user switched to most recently, so a hotkey capture
/// is pasted into that agent only (Claude, Codex, ChatGPT, Antigravity, Cursor, Windsurf).
public sealed class AgentTracker
{
    /// Process names (without .exe) of desktop AI agents → display name.
    public static readonly Dictionary<string, string> Known = new(StringComparer.OrdinalIgnoreCase)
    {
        ["claude"] = "Claude",
        ["Codex"] = "Codex",
        ["ChatGPT"] = "ChatGPT",
        ["Antigravity"] = "Antigravity",
        ["Cursor"] = "Cursor",
        ["Windsurf"] = "Windsurf",
    };

    readonly Settings _settings;
    IntPtr _lastWindow;

    public AgentTracker(Settings settings) { _settings = settings; }

    static string? ProcessName(int pid)
    {
        try { using var p = Process.GetProcessById(pid); return p.ProcessName; }
        catch { return null; }
    }

    /// Call on every foreground change.
    public void OnForeground(IntPtr hwnd)
    {
        if (hwnd == IntPtr.Zero) return;
        var name = ProcessName(Native.ProcessId(hwnd));
        if (name == null || !Known.ContainsKey(name)) return;
        if (Native.GetWindowTextLength(hwnd) == 0) return;
        _lastWindow = hwnd;
        if (!string.Equals(_settings.LastAgent, name, StringComparison.OrdinalIgnoreCase))
        {
            _settings.LastAgent = name;
            _settings.Save();
        }
    }

    /// Top-level window of the agent to paste into, or Zero when none is running or it is
    /// ambiguous (several agents open and none used yet). `name` gets the agent's display name.
    public IntPtr CurrentTarget(out string name)
    {
        name = "";
        if (_lastWindow != IntPtr.Zero && Native.IsWindow(_lastWindow) &&
            ProcessName(Native.ProcessId(_lastWindow)) is string pn && Known.TryGetValue(pn, out var dn))
        {
            name = dn;
            return _lastWindow;
        }
        if (!string.IsNullOrEmpty(_settings.LastAgent))
        {
            var h = MainWindow(_settings.LastAgent!);
            if (h != IntPtr.Zero) { name = Known.GetValueOrDefault(_settings.LastAgent!, _settings.LastAgent!); return h; }
        }
        var running = Known.Keys.Select(k => (k, h: MainWindow(k))).Where(x => x.h != IntPtr.Zero).ToList();
        if (running.Count == 1) { name = Known[running[0].k]; return running[0].h; }
        return IntPtr.Zero;
    }

    /// First visible, titled, non-tool top-level window of the named process.
    public static IntPtr MainWindow(string processName)
    {
        var pids = new HashSet<int>();
        foreach (var p in Process.GetProcessesByName(processName)) { pids.Add(p.Id); p.Dispose(); }
        if (pids.Count == 0) return IntPtr.Zero;
        IntPtr best = IntPtr.Zero;
        Native.EnumWindows((h, _) =>
        {
            if (!pids.Contains(Native.ProcessId(h))) return true;
            if (!Native.IsWindowVisible(h) && !Native.IsIconic(h)) return true;
            if ((Native.GetWindowLong(h, Native.GWL_EXSTYLE) & Native.WS_EX_TOOLWINDOW) != 0) return true;
            if (Native.GetWindowTextLength(h) == 0) return true;
            best = h;
            return false;
        }, IntPtr.Zero);
        return best;
    }
}
