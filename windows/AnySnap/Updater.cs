using System.Diagnostics;
using System.IO.Compression;
using System.Net.Http;
using System.Runtime.InteropServices;
using System.Text.Json;

namespace AnySnap;

/// Checks GitHub Releases for a newer AnySnap and replaces AnySnap.exe in place.
public static class Updater
{
    public const string Repo = "qzuser123-eng/AnySnap";

    public sealed record Release(string Tag, string Version, string Notes, string AssetUrl, string AssetName, string PageUrl);

    /// ANYSNAP_FAKE_VERSION lets the tests pretend to be an old version.
    public static string CurrentVersion =>
        Environment.GetEnvironmentVariable("ANYSNAP_FAKE_VERSION") is { Length: > 0 } v ? v : Program.Version;

    static string ArchSuffix => RuntimeInformation.ProcessArchitecture == Architecture.Arm64 ? "-Windows-arm64.zip" : "-Windows-x64.zip";

    static HttpClient Http()
    {
        var h = new HttpClient { Timeout = TimeSpan.FromSeconds(60) };
        h.DefaultRequestHeaders.UserAgent.ParseAdd("AnySnap/" + Program.Version);
        h.DefaultRequestHeaders.Accept.ParseAdd("application/vnd.github+json");
        // CI runners share IPs and hit GitHub's anonymous rate limit; they pass a token.
        if (Environment.GetEnvironmentVariable("ANYSNAP_GITHUB_TOKEN") is { Length: > 0 } t)
            h.DefaultRequestHeaders.Authorization = new System.Net.Http.Headers.AuthenticationHeaderValue("Bearer", t);
        return h;
    }

    public static bool IsNewer(string candidate, string current)
    {
        static int[] Parse(string s) => s.TrimStart('v', 'V').Split('-', '+')[0].Split('.')
            .Select(p => int.TryParse(p, out var n) ? n : 0).ToArray();
        var a = Parse(candidate); var b = Parse(current);
        for (int i = 0; i < Math.Max(a.Length, b.Length); i++)
        {
            int x = i < a.Length ? a[i] : 0, y = i < b.Length ? b[i] : 0;
            if (x != y) return x > y;
        }
        return false;
    }

    /// The latest published (non-pre-release) release that has a Windows zip for this CPU.
    public static async Task<Release?> LatestAsync()
    {
        using var http = Http();
        using var resp = await http.GetAsync($"https://api.github.com/repos/{Repo}/releases/latest");
        var json = await resp.Content.ReadAsStringAsync();
        using var doc = JsonDocument.Parse(json);
        var r = doc.RootElement;
        if (!r.TryGetProperty("tag_name", out _))
            throw new HttpRequestException("GitHub: " + (r.TryGetProperty("message", out var m) ? m.GetString() : resp.StatusCode.ToString()));
        var tag = r.GetProperty("tag_name").GetString() ?? "";
        foreach (var a in r.GetProperty("assets").EnumerateArray())
        {
            var name = a.GetProperty("name").GetString() ?? "";
            if (name.EndsWith(ArchSuffix, StringComparison.OrdinalIgnoreCase))
                return new Release(tag, tag.TrimStart('v', 'V'), r.TryGetProperty("body", out var b) ? b.GetString() ?? "" : "",
                    a.GetProperty("browser_download_url").GetString() ?? "", name, r.GetProperty("html_url").GetString() ?? "");
        }
        return null;
    }

    /// Downloads the release and replaces the running AnySnap.exe (Windows allows renaming a running exe).
    /// Returns the path of the new exe.
    public static async Task<string> InstallAsync(Release rel)
    {
        var exe = Environment.ProcessPath ?? throw new InvalidOperationException("unknown exe path");
        var dir = Path.GetDirectoryName(exe)!;
        var tmp = Path.Combine(Path.GetTempPath(), "AnySnap-update-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(tmp);
        try
        {
            var zip = Path.Combine(tmp, rel.AssetName);
            using (var http = Http())
            using (var resp = await http.GetAsync(rel.AssetUrl, HttpCompletionOption.ResponseHeadersRead))
            {
                resp.EnsureSuccessStatusCode();
                await using var fs = File.Create(zip);
                await resp.Content.CopyToAsync(fs);
            }
            string? newExe = null;
            using (var archive = ZipFile.OpenRead(zip))
            {
                var entry = archive.Entries.FirstOrDefault(e => e.Name.Equals("AnySnap.exe", StringComparison.OrdinalIgnoreCase))
                            ?? throw new InvalidDataException("AnySnap.exe not found in " + rel.AssetName);
                newExe = Path.Combine(tmp, "AnySnap.exe");
                entry.ExtractToFile(newExe, true);
            }
            var info = FileVersionInfo.GetVersionInfo(newExe);
            if (info.ProductName != "AnySnap" || !(info.ProductVersion ?? "").StartsWith(rel.Version))
                throw new InvalidDataException($"unexpected file in the download ({info.ProductName} {info.ProductVersion})");

            var old = exe + ".old";
            try { if (File.Exists(old)) File.Delete(old); } catch { }
            File.Move(exe, old, true);
            try
            {
                File.Copy(newExe, exe, true);
            }
            catch
            {
                File.Move(old, exe, true);   // roll back
                throw;
            }
            return exe;
        }
        finally
        {
            try { Directory.Delete(tmp, true); } catch { }
        }
    }

    /// Removes what an update leaves behind: AnySnap.exe.old (it was still running then)
    /// and temporary download folders. Called at every start of the tray app.
    public static void CleanupOld()
    {
        try
        {
            var old = Environment.ProcessPath + ".old";
            if (File.Exists(old)) File.Delete(old);
        }
        catch { }
        try
        {
            foreach (var d in Directory.GetDirectories(Path.GetTempPath(), "AnySnap-update-*"))
                try { Directory.Delete(d, true); } catch { }
        }
        catch { }
    }

    public static string ShortNotes(string notes, int max = 600)
    {
        var s = notes.Replace("\r", "").Replace("**", "").Replace("`", "").Trim();
        return s.Length > max ? s[..max] + "…" : s;
    }
}
