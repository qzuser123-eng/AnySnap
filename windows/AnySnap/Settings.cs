using System.Globalization;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace AnySnap;

public enum Destination { Auto, Clipboard, Claude, SaveOnly }
public enum HotkeyKind { LeftRightCtrl, LeftRightAlt, LeftRightShift, Custom }

public sealed class CustomHotkey
{
    public uint Modifiers { get; set; }
    public uint Key { get; set; }
    public string Label { get; set; } = "";
}

/// Settings stored in %LOCALAPPDATA%\AnySnap\settings.json
public sealed class Settings
{
    [JsonConverter(typeof(JsonStringEnumConverter))] public HotkeyKind Hotkey { get; set; } = HotkeyKind.LeftRightCtrl;
    public CustomHotkey? CustomHotkey { get; set; }
    [JsonConverter(typeof(JsonStringEnumConverter))] public Destination Destination { get; set; } = Destination.Auto;
    [JsonConverter(typeof(JsonStringEnumConverter))] public ClipboardFormat ClipboardFormat { get; set; } = ClipboardFormat.Auto;
    public bool IncludeScreenshot { get; set; } = true;
    public bool PlaySound { get; set; } = true;
    /// Effect over the captured window, like Codex. (v0.4.0 had an on/off "Flash" switch.)
    public bool Flash { get; set; } = true;
    [JsonConverter(typeof(JsonStringEnumConverter))] public FlashStyle? FlashStyle { get; set; }
    [JsonIgnore] public FlashStyle Effect => FlashStyle ?? (Flash ? AnySnap.FlashStyle.Outline : AnySnap.FlashStyle.Off);
    public bool AutoCheckUpdates { get; set; } = true;
    public string? SkippedVersion { get; set; }
    public bool WelcomeShown { get; set; }
    /// Process name of the AI agent used most recently (for Destination.Auto).
    public string? LastAgent { get; set; }
    /// v0.3: the old default (Claude only) is moved to Auto once.
    public bool MigratedDestAuto { get; set; } = true;

    static string FilePath => Path.Combine(SnapshotStore.AppDataDir, "settings.json");

    public static Settings Load()
    {
        try
        {
            if (File.Exists(FilePath))
            {
                var json = File.ReadAllText(FilePath);
                var s = JsonSerializer.Deserialize<Settings>(json) ?? new Settings();
                // Files written before v0.3 lack the flag: move their old default (Claude) to Auto once.
                if (!json.Contains("\"MigratedDestAuto\""))
                {
                    if (s.Destination == Destination.Claude) s.Destination = Destination.Auto;
                    s.MigratedDestAuto = true;
                    s.Save();
                }
                return s;
            }
        }
        catch { }
        return new Settings();
    }

    public void Save()
    {
        try
        {
            Directory.CreateDirectory(SnapshotStore.AppDataDir);
            File.WriteAllText(FilePath, JsonSerializer.Serialize(this, new JsonSerializerOptions { WriteIndented = true }));
        }
        catch { }
    }

    public string HotkeyLabel => Hotkey switch
    {
        HotkeyKind.LeftRightCtrl => L.T("左 Ctrl + 右 Ctrl", "Left Ctrl + Right Ctrl"),
        HotkeyKind.LeftRightAlt => L.T("左 Alt + 右 Alt", "Left Alt + Right Alt"),
        HotkeyKind.LeftRightShift => L.T("左 Shift + 右 Shift", "Left Shift + Right Shift"),
        _ => CustomHotkey?.Label ?? "?",
    };
}

/// Chinese UI when Windows is set to Chinese, English otherwise.
public static class L
{
    public static readonly bool Zh = (Environment.GetEnvironmentVariable("ANYSNAP_LANG") ?? CultureInfo.CurrentUICulture.Name)
        .StartsWith("zh", StringComparison.OrdinalIgnoreCase);
    public static string T(string zh, string en) => Zh ? zh : en;
}
