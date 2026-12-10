# End-to-end tests for AnySnap on Windows (run by GitHub Actions on a real Windows desktop).
# Windows PowerShell 5.1 (STA, for clipboard checks):  powershell -File e2e.ps1 -Exe path\AnySnap.exe -Out results
param(
    [Parameter(Mandatory = $true)][string]$Exe,
    [Parameter(Mandatory = $true)][string]$Out
)
$ErrorActionPreference = 'Continue'
$Exe = (Resolve-Path $Exe).Path
New-Item -ItemType Directory -Force -Path $Out | Out-Null
$Out = (Resolve-Path $Out).Path
$work = Join-Path $env:RUNNER_TEMP 'anysnap-e2e'
Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force -Path $work | Out-Null
$env:ANYSNAP_HOME = Join-Path $work 'snapshots'

Add-Type -AssemblyName System.Windows.Forms
Add-Type @"
using System;
using System.Runtime.InteropServices;
public static class W {
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
    public static void Front(IntPtr h) {
        keybd_event(0x12, 0, 0, UIntPtr.Zero); keybd_event(0x12, 0, 2, UIntPtr.Zero);
        ShowWindow(h, 9); SetForegroundWindow(h);
    }
    public static void LeftRightCtrl() {
        keybd_event(0xA2, 0x1D, 0, UIntPtr.Zero);        // left ctrl down
        keybd_event(0xA3, 0x1D, 1, UIntPtr.Zero);        // right ctrl down (extended)
        System.Threading.Thread.Sleep(80);
        keybd_event(0xA3, 0x1D, 1 | 2, UIntPtr.Zero);
        keybd_event(0xA2, 0x1D, 2, UIntPtr.Zero);
    }
    public static uint ForegroundPid() { uint p; GetWindowThreadProcessId(GetForegroundWindow(), out p); return p; }
}
"@

$results = New-Object System.Collections.ArrayList
function Check([string]$name, [bool]$ok, [string]$detail = '') {
    $status = if ($ok) { 'PASS' } else { 'FAIL' }
    [void]$results.Add("$status  $name  $detail")
    Write-Host "$status  $name  $detail"
}

function Invoke-Mcp([object[]]$requests, [string]$tag) {
    $in = Join-Path $work "$tag.in.jsonl"
    $outFile = Join-Path $work "$tag.out.jsonl"
    $err = Join-Path $work "$tag.err.txt"
    $lines = $requests | ForEach-Object { $_ | ConvertTo-Json -Depth 10 -Compress }
    [System.IO.File]::WriteAllLines($in, [string[]]$lines, (New-Object System.Text.UTF8Encoding($false)))
    $p = Start-Process -FilePath $Exe -ArgumentList 'mcp' -RedirectStandardInput $in -RedirectStandardOutput $outFile `
        -RedirectStandardError $err -NoNewWindow -PassThru
    if (-not $p.WaitForExit(90000)) { $p.Kill(); Write-Host "MCP $tag timed out" }
    Copy-Item $outFile (Join-Path $Out "$tag.mcp-output.jsonl") -ErrorAction SilentlyContinue
    $text = [System.IO.File]::ReadAllText($outFile, [System.Text.Encoding]::UTF8)
    $resp = @{}
    foreach ($l in ($text -split "`n")) {
        if ($l.Trim().Length -eq 0) { continue }
        try { $o = $l | ConvertFrom-Json; $resp[[int]$o.id] = $o } catch { Write-Host "bad json line: $l" }
    }
    return $resp
}

$init = @{ jsonrpc = '2.0'; id = 1; method = 'initialize'; params = @{ protocolVersion = '2025-06-18'; capabilities = @{}; clientInfo = @{ name = 'e2e'; version = '1' } } }
$initialized = @{ jsonrpc = '2.0'; method = 'notifications/initialized' }

function Capture-Mcp([string]$app, [string]$tag) {
    $call = @{ jsonrpc = '2.0'; id = 2; method = 'tools/call'; params = @{ name = 'capture_window'; arguments = @{ app = $app; max_chars = 200000 } } }
    $r = Invoke-Mcp @($init, $initialized, $call) $tag
    $res = $r[2]
    $text = ''
    if ($res -and $res.result) {
        foreach ($c in $res.result.content) {
            if ($c.type -eq 'text') { $text = $c.text }
            if ($c.type -eq 'image') { [System.IO.File]::WriteAllBytes((Join-Path $Out "$tag.jpg"), [Convert]::FromBase64String($c.data)) }
        }
    } elseif ($res) { $text = ($res | ConvertTo-Json -Depth 5) }
    [System.IO.File]::WriteAllText((Join-Path $Out "$tag.context.md"), $text, (New-Object System.Text.UTF8Encoding($false)))
    return $text
}

function Wait-Window([string]$processName, [int]$seconds = 20) {
    $deadline = (Get-Date).AddSeconds($seconds)
    while ((Get-Date) -lt $deadline) {
        $p = Get-Process -Name $processName -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 } | Select-Object -First 1
        if ($p) { return $p }
        Start-Sleep -Milliseconds 500
    }
    return $null
}

Write-Host "OS: $([Environment]::OSVersion.VersionString)  user interactive: $([Environment]::UserInteractive)"

# 1. MCP introspection
$r = Invoke-Mcp @($init, $initialized, @{ jsonrpc = '2.0'; id = 2; method = 'tools/list' }) 'introspection'
Check 'mcp initialize' ($r[1].result.serverInfo.name -eq 'anysnap') ($r[1].result.serverInfo | ConvertTo-Json -Compress)
$names = @($r[2].result.tools | ForEach-Object { $_.name })
Check 'mcp tools/list' ($names.Count -eq 4) ($names -join ',')

# 2. Notepad: long file, the last line is scrolled out of view
$txt = Join-Path $work 'anysnap-notepad-test.txt'
$body = (1..400 | ForEach-Object { 'line {0:D3} alpha beta gamma' -f $_ }) -join "`r`n"
[System.IO.File]::WriteAllText($txt, "FIRST-LINE-MARKER`r`n$body`r`nEND-OF-FILE-MARKER`r`n")
Start-Process notepad.exe -ArgumentList "`"$txt`""
$np = Wait-Window 'notepad'
Start-Sleep -Seconds 3
Check 'notepad started' ($np -ne $null) ($np.MainWindowTitle)
$t = Capture-Mcp 'notepad' 'notepad'
Check 'notepad: first line' ($t -match 'FIRST-LINE-MARKER')
Check 'notepad: off-screen last line' ($t -match 'END-OF-FILE-MARKER') ("chars=" + $t.Length)
Check 'notepad: screenshot' (Test-Path (Join-Path $Out 'notepad.jpg'))

# 3. File Explorer with a selected file
$folder = Join-Path $work 'Explorer Test Folder'
New-Item -ItemType Directory -Force -Path $folder | Out-Null
'a' | Set-Content (Join-Path $folder 'alpha.txt')
'b' | Set-Content (Join-Path $folder 'selected-file.txt')
'c' | Set-Content (Join-Path $folder 'zeta.txt')
Start-Process explorer.exe -ArgumentList "/select,`"$(Join-Path $folder 'selected-file.txt')`""
Start-Sleep -Seconds 6
try {
    $shell = New-Object -ComObject Shell.Application
    foreach ($w in @($shell.Windows())) {
        try {
            if ($w.Document.Folder.Self.Path -eq $folder) {
                $item = $w.Document.Folder.ParseName('selected-file.txt')
                $w.Document.SelectItem($item, 1 + 4 + 8 + 16)   # select, deselect others, ensure visible, focus
                Write-Host "selected via Shell: $($item.Path)"
            }
        } catch { }
    }
} catch { Write-Host "shell select failed: $_" }
Start-Sleep -Seconds 1
$t = Capture-Mcp 'explorer' 'explorer'
Check 'explorer: folder path' ($t.Contains($folder))
Check 'explorer: selected file path' ($t.Contains((Join-Path $folder 'selected-file.txt')))
Check 'explorer: file list text' ($t -match 'zeta')

# 4. Browsers: long page, marker at the bottom
$html = Join-Path $work 'anysnap-browser-test.html'
$rows = (1..300 | ForEach-Object { "<p>Paragraph $_ of the AnySnap browser test page.</p>" }) -join "`n"
[System.IO.File]::WriteAllText($html, "<!doctype html><html><head><meta charset='utf-8'><title>AnySnap Browser Test</title></head><body><h1>TOP-OF-PAGE-MARKER</h1>$rows<footer>BOTTOM-OF-PAGE-MARKER</footer></body></html>")
$url = ([Uri]$html).AbsoluteUri
$browsers = @(
    @{ name = 'msedge'; exe = "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe" },
    @{ name = 'chrome'; exe = "$env:ProgramFiles\Google\Chrome\Application\chrome.exe" }
)
foreach ($b in $browsers) {
    if (-not (Test-Path $b.exe)) { Check "$($b.name): installed" $false $b.exe; continue }
    $profileDir = Join-Path $work "$($b.name)-profile"
    Start-Process $b.exe -ArgumentList @("--user-data-dir=`"$profileDir`"", '--no-first-run', '--no-default-browser-check', '--new-window', $url, 'about:blank')
    Start-Sleep -Seconds 10
    $p = Wait-Window $b.name
    if ($p) { [W]::Front($p.MainWindowHandle); Start-Sleep -Seconds 2 }
    $t = Capture-Mcp $b.name $b.name
    Check "$($b.name): top of page" ($t -match 'TOP-OF-PAGE-MARKER')
    Check "$($b.name): off-screen bottom of page" ($t -match 'BOTTOM-OF-PAGE-MARKER') ("chars=" + $t.Length)
    Check "$($b.name): URL" ($t -match 'anysnap-browser-test\.html')
    Check "$($b.name): tabs listed" ($t -match 'Tabs in this browser window')
    Get-Process -Name $b.name -ErrorAction SilentlyContinue | Stop-Process -Force
    Start-Sleep -Seconds 1
}

# 4b. Update leftovers are cleaned up when the tray app starts (and again 15 s later)
$cleanDir = Join-Path $work 'cleanup-test'
New-Item -ItemType Directory -Force -Path $cleanDir | Out-Null
$cleanExe = Join-Path $cleanDir 'AnySnap.exe'
Copy-Item $Exe $cleanExe -Force
$oldExe = "$cleanExe.old"
Copy-Item $Exe $oldExe -Force
$tmpLeft = Join-Path $env:TEMP 'AnySnap-update-leftover-test'
New-Item -ItemType Directory -Force -Path $tmpLeft | Out-Null
'x' | Set-Content (Join-Path $tmpLeft 'AnySnap.exe')
# The "old version" is still running (like right after an update), so its file is locked.
$psi = New-Object System.Diagnostics.ProcessStartInfo $oldExe, 'mcp'
$psi.UseShellExecute = $false; $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true
$oldProc = [System.Diagnostics.Process]::Start($psi)
Start-Sleep -Seconds 1
$env:ANYSNAP_HOME = Join-Path $work 'cleanup-snapshots'
$env:ANYSNAP_NO_UPDATE_CHECK = '1'
$cleanTray = Start-Process -FilePath $cleanExe -PassThru
Start-Sleep -Seconds 5
Check 'cleanup: temp download folder removed at start' (-not (Test-Path $tmpLeft))
Check 'cleanup: locked old exe survives the first try' (Test-Path $oldExe) ("old process running: " + (-not $oldProc.HasExited))
$oldProc.Kill(); $oldProc.WaitForExit(5000) | Out-Null
Start-Sleep -Seconds 15
Check 'cleanup: old exe removed by the retry 15 s later' (-not (Test-Path $oldExe))
Stop-Process -Id $cleanTray.Id -Force -ErrorAction SilentlyContinue
Start-Sleep -Seconds 1

# 5. Tray app + hotkey (left Ctrl + right Ctrl) on Notepad
$trayHome = Join-Path $work 'tray-snapshots'
$env:ANYSNAP_HOME = $trayHome
$env:ANYSNAP_NO_UPDATE_CHECK = '1'
$env:ANYSNAP_FLASH_HOLD = '2500'     # keep the capture flash up long enough to photograph it
Start-Process -FilePath $Exe
Start-Sleep -Seconds 4
$tray = Get-Process -Name 'AnySnap' -ErrorAction SilentlyContinue
Check 'tray app running' ($tray -ne $null)
$np = Wait-Window 'notepad'
if ($np) { [W]::Front($np.MainWindowHandle); Start-Sleep -Seconds 1 }
Check 'notepad in front before hotkey' ([W]::ForegroundPid() -eq $np.Id) ("fg pid=" + [W]::ForegroundPid())
[System.Windows.Forms.Clipboard]::Clear()
[W]::LeftRightCtrl()
Start-Sleep -Milliseconds 700
try {
    # Photograph the flash over Notepad
    $bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $fb = New-Object System.Drawing.Bitmap $bounds.Width, $bounds.Height
    $fg = [System.Drawing.Graphics]::FromImage($fb)
    $fg.CopyFromScreen($bounds.Location, [System.Drawing.Point]::Empty, $bounds.Size)
    $fb.Save((Join-Path $Out 'flash.png'), [System.Drawing.Imaging.ImageFormat]::Png)
    $fg.Dispose(); $fb.Dispose()
} catch { Write-Host "flash screenshot failed: $_" }
Check 'flash: Notepad keeps the focus' ([W]::ForegroundPid() -eq $np.Id) ("fg pid=" + [W]::ForegroundPid())
Start-Sleep -Seconds 8
$snaps = @(Get-ChildItem $trayHome -Directory -ErrorAction SilentlyContinue)
Check 'hotkey: snapshot written' ($snaps.Count -ge 1) ("count=" + $snaps.Count)
if ($snaps.Count -ge 1) {
    $ctx = Get-Content -Raw -Encoding UTF8 (Join-Path $snaps[0].FullName 'context.md')
    Copy-Item (Join-Path $snaps[0].FullName 'context.md') (Join-Path $Out 'hotkey.context.md')
    Copy-Item (Join-Path $snaps[0].FullName 'screenshot.png') (Join-Path $Out 'hotkey.png') -ErrorAction SilentlyContinue
    Check 'hotkey: captured notepad text' ($ctx -match 'END-OF-FILE-MARKER')
}
Check 'hotkey: screenshot on clipboard (no AI app running -> copied)' ([System.Windows.Forms.Clipboard]::ContainsImage())

# 5b. Destination "Auto": a stand-in agent named Codex.exe gets the paste, nothing else does
$fakeDir = Join-Path $work 'fake-agent'
New-Item -ItemType Directory -Force -Path $fakeDir | Out-Null
$fakeExe = Join-Path $fakeDir 'Codex.exe'
Copy-Item (Join-Path $PSHOME 'powershell.exe') $fakeExe -Force
$formCmd = "Add-Type -AssemblyName System.Windows.Forms; `$f = New-Object System.Windows.Forms.Form; `$f.Text = 'Codex stand-in'; `$t = New-Object System.Windows.Forms.RichTextBox; `$t.Dock = 'Fill'; `$f.Controls.Add(`$t); [System.Windows.Forms.Application]::Run(`$f)"
Start-Process -FilePath $fakeExe -ArgumentList @('-NoProfile', '-Command', $formCmd)
$codex = Wait-Window 'Codex' 30
Check 'auto: stand-in Codex window' ($codex -ne $null)
if ($codex) {
    [W]::Front($codex.MainWindowHandle); Start-Sleep -Seconds 2      # the user "uses" Codex
    [W]::Front($np.MainWindowHandle); Start-Sleep -Seconds 1         # then looks at Notepad
    $before = @(Get-ChildItem $trayHome -Directory -ErrorAction SilentlyContinue).Count
    [System.Windows.Forms.Clipboard]::Clear()
    [W]::LeftRightCtrl()
    Start-Sleep -Seconds 8
    $after = @(Get-ChildItem $trayHome -Directory -ErrorAction SilentlyContinue).Count
    Check 'auto: notepad captured' ($after -gt $before) ("before=$before after=$after")
    Check 'auto: Codex brought to front' ([W]::ForegroundPid() -eq $codex.Id) ("fg pid=" + [W]::ForegroundPid() + " codex pid=" + $codex.Id)
    Check 'auto: screenshot on clipboard' ([System.Windows.Forms.Clipboard]::ContainsImage())
    $settingsJson = Get-Content -Raw (Join-Path (Split-Path $trayHome) 'settings.json') -ErrorAction SilentlyContinue
    Check 'auto: last agent remembered' ($settingsJson -match '"LastAgent":\s*"Codex"') ($settingsJson -replace "\s+", " ")
    # Capturing the agent itself (e.g. its settings): no paste into it, the screenshot stays on the clipboard
    [W]::Front($codex.MainWindowHandle); Start-Sleep -Seconds 1
    $before = @(Get-ChildItem $trayHome -Directory -ErrorAction SilentlyContinue).Count
    [System.Windows.Forms.Clipboard]::Clear()
    [W]::LeftRightCtrl()
    Start-Sleep -Seconds 6
    $after = @(Get-ChildItem $trayHome -Directory -ErrorAction SilentlyContinue).Count
    Check 'self-capture: Codex window captured' ($after -gt $before) ("before=$before after=$after")
    Check 'self-capture: screenshot on clipboard' ([System.Windows.Forms.Clipboard]::ContainsImage())
    Check 'self-capture: Codex stays in front' ([W]::ForegroundPid() -eq $codex.Id) ("fg pid=" + [W]::ForegroundPid())
    Stop-Process -Id $codex.Id -Force -ErrorAction SilentlyContinue
}

# 5c. Every capture effect, photographed over Notepad (for a visual check)
$env:ANYSNAP_FLASH_HOLD = '2500'
foreach ($style in 'Outline', 'Fill', 'Viewfinder', 'FillOutline') {
    [W]::Front($np.MainWindowHandle); Start-Sleep -Milliseconds 800
    $p = Start-Process -FilePath $Exe -ArgumentList @('flash-demo', $style) -PassThru
    Start-Sleep -Milliseconds 900
    try {
        $bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
        $fb = New-Object System.Drawing.Bitmap $bounds.Width, $bounds.Height
        $fg = [System.Drawing.Graphics]::FromImage($fb)
        $fg.CopyFromScreen($bounds.Location, [System.Drawing.Point]::Empty, $bounds.Size)
        $fb.Save((Join-Path $Out "flash-$style.png"), [System.Drawing.Imaging.ImageFormat]::Png)
        $fg.Dispose(); $fb.Dispose()
    } catch { Write-Host "flash screenshot failed: $_" }
    $done = $p.WaitForExit(8000)
    Check "effect ${style}: finishes by itself" $done
    Check "effect ${style}: Notepad keeps the focus" ([W]::ForegroundPid() -eq $np.Id) ("fg pid=" + [W]::ForegroundPid())
    if (-not $done) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue }
}
Remove-Item Env:ANYSNAP_FLASH_HOLD -ErrorAction SilentlyContinue

# 6. CLI
$list = & $Exe list 5 | Out-String
Check 'cli list' ($list.Length -gt 0) ($list.Trim() -split "`n" | Select-Object -First 1)

# 6b. connect antigravity: writes %USERPROFILE%\.gemini\config\mcp_config.json
$agCfg = Join-Path $env:USERPROFILE '.gemini\config\mcp_config.json'
New-Item -ItemType Directory -Force -Path (Split-Path $agCfg) | Out-Null
'{ "mcpServers": { "other": { "command": "x" } } }' | Set-Content -Encoding UTF8 $agCfg
$con = & $Exe connect antigravity | Out-String
$cfg = Get-Content -Raw $agCfg | ConvertFrom-Json
Check 'connect antigravity: anysnap entry' ($cfg.mcpServers.anysnap.command -eq $Exe -and $cfg.mcpServers.anysnap.args[0] -eq 'mcp') ($con.Trim() -split "`n" | Select-Object -First 1)
Check 'connect antigravity: other servers kept' ($cfg.mcpServers.other.command -eq 'x')
Check 'connect antigravity: backup written' (@(Get-ChildItem (Split-Path $agCfg) -Filter 'mcp_config.json.bak-anysnap-*').Count -ge 1)

# 6c. connect codex: replaces an old [mcp_servers.anysnap] table in %USERPROFILE%\.codex\config.toml, keeps the rest
$cxCfg = Join-Path $env:USERPROFILE '.codex\config.toml'
New-Item -ItemType Directory -Force -Path (Split-Path $cxCfg) | Out-Null
"model = `"gpt-5`"`r`n`r`n[mcp_servers.anysnap]`r`ncommand = `"old`"`r`n`r`n[mcp_servers.other]`r`ncommand = `"x`"`r`n" | Set-Content -Encoding UTF8 -NoNewline $cxCfg
$con = & $Exe connect codex | Out-String
$null = & $Exe connect codex
$toml = Get-Content -Raw $cxCfg
Copy-Item $cxCfg (Join-Path $Out 'codex-config.toml')
$escExe = $Exe.Replace('\', '\\')
Check 'connect codex: anysnap entry' ($toml.Contains("command = `"$escExe`"") -and $toml.Contains('args = ["mcp"]')) ($con.Trim() -split "`n" | Select-Object -First 1)
Check 'connect codex: old entry replaced, once' (-not $toml.Contains('"old"') -and ([regex]::Matches($toml, '\[mcp_servers\.anysnap\]').Count -eq 1))
Check 'connect codex: other settings kept' ($toml.Contains('model = "gpt-5"') -and $toml.Contains('[mcp_servers.other]'))
Check 'connect codex: backup written' (@(Get-ChildItem (Split-Path $cxCfg) -Filter 'config.toml.bak-anysnap-*').Count -ge 1)

# 6d. update: a copy that pretends to be 0.0.1 downloads the latest release and replaces itself
# (skipped while a release is being built: its downloads are still being uploaded)
if ($env:GITHUB_EVENT_NAME -ne 'release') {
    $updDir = Join-Path $work 'update-test'
    New-Item -ItemType Directory -Force -Path $updDir | Out-Null
    $updExe = Join-Path $updDir 'AnySnap.exe'
    Copy-Item $Exe $updExe -Force
    $env:ANYSNAP_FAKE_VERSION = '0.0.1'
    $chk = & $updExe update | Out-String
    Check 'update: newer release found' ($chk -match 'Update available') ($chk.Trim() -replace "\s+", " ")
    $upd = & $updExe update --yes | Out-String
    Remove-Item Env:ANYSNAP_FAKE_VERSION
    $newVer = (Get-Item $updExe).VersionInfo.ProductVersion
    $latestTag = ($chk -split "`n" | Where-Object { $_ -match 'Latest release:' }) -replace '.*Latest release:\s+(\S+).*', '$1'
    Check 'update: exe replaced by the release' ($newVer -like "$($latestTag.Trim())*") ("now $newVer, latest $latestTag; " + ($upd.Trim() -replace "\s+", " "))
    Check 'update: old exe kept aside' (Test-Path "$updExe.old")
    $ver = & $updExe doctor | Out-String
    Check 'update: new exe runs' ($ver -match ("AnySnap " + [regex]::Escape($latestTag.Trim()))) (($ver.Trim() -split "`n" | Select-Object -First 1))
    $same = & $Exe update | Out-String
    Check 'update: this build is up to date' ($same -match 'up to date') ($same.Trim() -replace "\s+", " ")
}

# 7. Desktop screenshot for a visual check of the tray icon / state
try {
    $bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $bmp = New-Object System.Drawing.Bitmap $bounds.Width, $bounds.Height
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.CopyFromScreen($bounds.Location, [System.Drawing.Point]::Empty, $bounds.Size)
    $bmp.Save((Join-Path $Out 'desktop.png'), [System.Drawing.Imaging.ImageFormat]::Png)
} catch { Write-Host "desktop screenshot failed: $_" }

Get-Process -Name 'AnySnap' -ErrorAction SilentlyContinue | Stop-Process -Force

# 8. Tray menu screenshots (English and Chinese) for the README
foreach ($lang in 'en', 'zh') {
    $env:ANYSNAP_LANG = $lang
    $env:ANYSNAP_DEMO_MENU = '1'
    Start-Process -FilePath $Exe
    Start-Sleep -Seconds 5
    try {
        $bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
        $bmp = New-Object System.Drawing.Bitmap $bounds.Width, $bounds.Height
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        $g.CopyFromScreen($bounds.Location, [System.Drawing.Point]::Empty, $bounds.Size)
        $bmp.Save((Join-Path $Out "tray-menu-$lang.png"), [System.Drawing.Imaging.ImageFormat]::Png)
        $g.Dispose(); $bmp.Dispose()
    } catch { Write-Host "menu screenshot failed: $_" }
    Get-Process -Name 'AnySnap' -ErrorAction SilentlyContinue | Stop-Process -Force
    Start-Sleep -Seconds 1
}
Remove-Item Env:ANYSNAP_DEMO_MENU, Env:ANYSNAP_LANG -ErrorAction SilentlyContinue
Get-Process -Name 'notepad' -ErrorAction SilentlyContinue | Stop-Process -Force

$results | Set-Content -Encoding UTF8 (Join-Path $Out 'summary.txt')
$failed = @($results | Where-Object { $_ -like 'FAIL*' }).Count
Write-Host "`n$($results.Count - $failed) passed, $failed failed"
exit $failed
