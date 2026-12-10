using System.Diagnostics;
using System.Media;
using Microsoft.Win32;

namespace AnySnap;

/// The tray (notification area) app: hotkey → capture → paste / copy.
public sealed class TrayApp : ApplicationContext
{
    const string MutexName = "Local\\AnySnapTray";
    const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";

    readonly Settings _settings = Settings.Load();
    readonly NotifyIcon _icon;
    readonly Hotkeys _hotkeys;
    readonly System.Windows.Forms.Timer _pruneTimer;
    readonly SynchronizationContext _ui;
    readonly Icon _appIcon;
    IntPtr _lastForeground;
    AgentTracker _agents = null!;
    IntPtr _winEventHook;
    readonly Native.WinEventDelegate _winEventProc;
    int _busy;
    readonly System.Windows.Forms.Timer _updateTimer;
    bool _updating;

    public static bool IsRunning() => Mutex.TryOpenExisting(MutexName, out var m) && m != null;

    public static int Run(bool afterUpdate = false)
    {
        var mutex = new Mutex(true, MutexName, out bool created);
        // After an update the old instance is still quitting: wait for it.
        for (int i = 0; !created && afterUpdate && i < 50; i++)
        {
            mutex.Dispose();
            Thread.Sleep(200);
            mutex = new Mutex(true, MutexName, out created);
        }
        using var _ = mutex;
        if (!created)
        {
            MessageBox.Show(L.T("AnySnap 已经在运行了（在任务栏右下角的通知区域）。", "AnySnap is already running (see the notification area of the taskbar)."),
                "AnySnap", MessageBoxButtons.OK, MessageBoxIcon.Information);
            return 0;
        }
        Application.SetHighDpiMode(HighDpiMode.PerMonitorV2);
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);
        Application.Run(new TrayApp());
        return 0;
    }

    TrayApp()
    {
        _ui = SynchronizationContext.Current ?? new WindowsFormsSynchronizationContext();
        _appIcon = LoadIcon();
        _icon = new NotifyIcon
        {
            Icon = _appIcon,
            Text = "AnySnap",
            Visible = true,
            ContextMenuStrip = new ContextMenuStrip(),
        };
        _icon.ContextMenuStrip.Opening += (_, e) => { BuildMenu(); e.Cancel = false; };
        _icon.MouseClick += (_, e) =>
        {
            if (e.Button == MouseButtons.Left) CaptureFromMenu();
        };

        _hotkeys = new Hotkeys(OnHotkey);
        if (!_hotkeys.Start(_settings))
            Balloon(L.T("快捷键注册失败，可能被其他软件占用。请在托盘菜单里换一个。", "Could not register the hotkey (another app may use it). Pick another one in the tray menu."), ToolTipIcon.Warning);

        _agents = new AgentTracker(_settings);
        _agents.OnForeground(Native.GetForegroundWindow());

        // Remember the last foreground window that isn't ours or the taskbar, for "capture" from the menu.
        _winEventProc = (_, _, hwnd, _, _, _, _) =>
        {
            if (WindowFinder.IsCandidate(hwnd, new HashSet<int>())) _lastForeground = hwnd;
            _agents.OnForeground(hwnd);
        };
        _winEventHook = Native.SetWinEventHook(Native.EVENT_SYSTEM_FOREGROUND, Native.EVENT_SYSTEM_FOREGROUND, IntPtr.Zero,
            _winEventProc, 0, 0, Native.WINEVENT_OUTOFCONTEXT);

        SnapshotStore.PruneExpired();
        _pruneTimer = new System.Windows.Forms.Timer { Interval = 60 * 60 * 1000 };
        _pruneTimer.Tick += (_, _) => SnapshotStore.PruneExpired();
        _pruneTimer.Start();

        UpdateTooltip();

        // Updates: clean up after the last one, then check shortly after start and once a day.
        Updater.CleanupOld();
        // Right after an update the old exe may still be quitting: try again a bit later.
        var cleanup = new System.Windows.Forms.Timer { Interval = 15000 };
        cleanup.Tick += (_, _) => { cleanup.Stop(); cleanup.Dispose(); Updater.CleanupOld(); };
        cleanup.Start();
        _updateTimer = new System.Windows.Forms.Timer { Interval = 20 * 1000 };
        _updateTimer.Tick += (_, _) =>
        {
            _updateTimer.Interval = 24 * 60 * 60 * 1000;
            if (_settings.AutoCheckUpdates) CheckForUpdates(manual: false);
        };
        if (Environment.GetEnvironmentVariable("ANYSNAP_NO_UPDATE_CHECK") != "1") _updateTimer.Start();

        // For README screenshots / UI tests: open the menu (and its "After capture" submenu) on start.
        if (Environment.GetEnvironmentVariable("ANYSNAP_DEMO_MENU") == "1")
        {
            var demo = new System.Windows.Forms.Timer { Interval = 1500 };
            demo.Tick += (_, _) =>
            {
                demo.Stop();
                var menu = _icon.ContextMenuStrip!;
                BuildMenu();
                var area = Screen.PrimaryScreen!.WorkingArea;
                menu.Show(new Point(area.Right - 360, area.Bottom - menu.PreferredSize.Height - 10));
                if (menu.Items[3] is ToolStripMenuItem dest) dest.ShowDropDown();
            };
            demo.Start();
            return;
        }

        if (!_settings.WelcomeShown)
        {
            Balloon(L.T($"AnySnap 已在这里运行。按 {_settings.HotkeyLabel} 截取前台窗口，右键图标打开菜单。",
                        $"AnySnap is running here. Press {_settings.HotkeyLabel} to capture the front window; right-click the icon for the menu."),
                ToolTipIcon.Info);
            _settings.WelcomeShown = true;
            _settings.Save();
        }
    }

    static Icon LoadIcon()
    {
        try
        {
            using var s = typeof(TrayApp).Assembly.GetManifestResourceStream("AnySnap.AnySnap.ico");
            if (s != null) return new Icon(s, SystemInformation.SmallIconSize);
        }
        catch { }
        return Icon.ExtractAssociatedIcon(Environment.ProcessPath!) ?? SystemIcons.Application;
    }

    void UpdateTooltip()
    {
        var t = "AnySnap — " + _settings.HotkeyLabel;
        _icon.Text = t.Length > 63 ? t[..63] : t;
    }

    void Balloon(string text, ToolTipIcon icon = ToolTipIcon.None)
    {
        _icon.ShowBalloonTip(3000, "AnySnap", text, icon);
    }

    // ---- capture ----

    void OnHotkey()
    {
        // Called from the keyboard hook: capture the window that has the focus right now.
        var fg = Native.GetForegroundWindow();
        _ui.Post(_ => { Feedback(fg); Capture(fg); }, null);
    }

    void CaptureFromMenu()
    {
        var target = _lastForeground;
        _ui.Post(_ => { Feedback(target); Capture(target); }, null);
    }

    void Capture(IntPtr preferred)
    {
        if (Interlocked.Exchange(ref _busy, 1) == 1) return;
        var o = new CaptureOptions { IncludeScreenshot = _settings.IncludeScreenshot, PreferredWindow = preferred };
        Task.Run(() =>
        {
            try
            {
                var meta = Snapshotter.Capture(o);
                var process = meta.BundleID != null ? Path.GetFileNameWithoutExtension(meta.BundleID) : "";
                _ui.Post(_ => Deliver(meta, process), null);
            }
            catch (Exception e)
            {
                var msg = e is CaptureException ? e.Message : e.ToString();
                _ui.Post(_ => Balloon(L.T("截取失败：", "Capture failed: ") + msg, ToolTipIcon.Error), null);
            }
            finally
            {
                Interlocked.Exchange(ref _busy, 0);
            }
        });
    }

    /// Shutter sound + flash over the window, right when the hotkey is pressed (like Codex).
    void Feedback(IntPtr hwnd)
    {
        if (_busy == 1) return;
        if (_settings.PlaySound) PlayShutter();
        try { CaptureFlash.Show(hwnd, _settings.Effect); } catch { }
    }

    void Deliver(SnapshotMeta meta, string targetProcess)
    {
        switch (_settings.Destination)
        {
            case Destination.Auto:
            {
                var afmt = _settings.ClipboardFormat == ClipboardFormat.Auto
                    ? (meta.ScreenshotPath != null ? ClipboardFormat.Image : ClipboardFormat.Reference)
                    : _settings.ClipboardFormat;
                var target = _agents.CurrentTarget(out var agentName);
                if (target == IntPtr.Zero)
                {
                    // No agent running, or several and none used yet: don't guess.
                    Delivery.Copy(meta, afmt, targetProcess);
                    Balloon(L.T("没识别到正在用的 AI 应用，快照已复制到剪贴板，请手动粘贴。", "No AI app in use was found; the snapshot was copied to the clipboard."), ToolTipIcon.Info);
                    break;
                }
                Delivery.Copy(meta, afmt, targetProcess);
                if (Native.ProcessId(target) == meta.Pid)
                {
                    // The AI app captured itself (e.g. its settings page): Ctrl+V there would go nowhere.
                    Balloon(L.T($"已截取 {agentName} 自己的画面，截图在剪贴板里。回到对话框按 Ctrl+V 粘贴即可。",
                                $"Captured {agentName} itself; the screenshot is on the clipboard. Go back to the chat and press Ctrl+V."), ToolTipIcon.Info);
                    break;
                }
                Task.Run(() =>
                {
                    if (!Delivery.PasteInto(target))
                        _ui.Post(_ => Balloon(L.T($"没能切换到 {agentName}，快照已在剪贴板，请手动粘贴。", $"Could not switch to {agentName}; the snapshot is on the clipboard."), ToolTipIcon.Info), null);
                });
                break;
            }
            case Destination.Clipboard:
                Delivery.Copy(meta, _settings.ClipboardFormat, targetProcess);
                break;
            case Destination.Claude:
                // Claude reads the full text via MCP, so by default only the screenshot is pasted.
                var fmt = _settings.ClipboardFormat == ClipboardFormat.Auto
                    ? (meta.ScreenshotPath != null ? ClipboardFormat.Image : ClipboardFormat.Reference)
                    : _settings.ClipboardFormat;
                Delivery.Copy(meta, fmt, targetProcess);
                if (string.Equals(targetProcess, "claude", StringComparison.OrdinalIgnoreCase))
                {
                    Balloon(L.T("已截取 Claude 自己的画面，截图在剪贴板里。回到对话框按 Ctrl+V 粘贴即可。",
                                "Captured Claude itself; the screenshot is on the clipboard. Go back to the chat and press Ctrl+V."), ToolTipIcon.Info);
                    break;
                }
                Task.Run(() =>
                {
                    if (!Delivery.PasteIntoClaude())
                        _ui.Post(_ => Balloon(L.T("没有找到正在运行的 Claude 桌面版，快照已复制到剪贴板。", "Claude Desktop is not running; the snapshot was copied to the clipboard."), ToolTipIcon.Info), null);
                });
                break;
            case Destination.SaveOnly:
                break;
        }
    }

    static SoundPlayer? _shutter;

    static void PlayShutter()
    {
        try
        {
            if (_shutter == null)
            {
                var s = typeof(TrayApp).Assembly.GetManifestResourceStream("shutter.wav");
                if (s == null) { SystemSounds.Asterisk.Play(); return; }
                _shutter = new SoundPlayer(s);
                _shutter.Load();
            }
            _shutter.Play();
        }
        catch { }
    }

    // ---- updates ----

    void CheckForUpdates(bool manual)
    {
        if (_updating) return;
        Task.Run(async () =>
        {
            Updater.Release? rel = null;
            string? error = null;
            try { rel = await Updater.LatestAsync(); }
            catch (Exception e) { error = e.Message; }
            _ui.Post(_ => OnUpdateInfo(rel, error, manual), null);
        });
    }

    void OnUpdateInfo(Updater.Release? rel, string? error, bool manual)
    {
        var current = Updater.CurrentVersion;
        if (error != null || rel == null)
        {
            if (manual) MessageBox.Show(L.T("检查更新失败：", "Could not check for updates: ") + (error ?? "no Windows download in the latest release"),
                "AnySnap", MessageBoxButtons.OK, MessageBoxIcon.Warning);
            return;
        }
        if (!Updater.IsNewer(rel.Version, current))
        {
            if (manual) MessageBox.Show(L.T($"已经是最新版本（{current}）。", $"AnySnap is up to date ({current})."),
                "AnySnap", MessageBoxButtons.OK, MessageBoxIcon.Information);
            return;
        }
        if (!manual && rel.Version == _settings.SkippedVersion) return;

        var update = new TaskDialogButton(L.T("立即更新", "Update now"));
        var later = new TaskDialogButton(L.T("以后再说", "Later"));
        var skip = new TaskDialogButton(L.T("跳过这个版本", "Skip this version"));
        var page = new TaskDialogPage
        {
            Caption = "AnySnap",
            Heading = L.T($"AnySnap {rel.Version} 可以更新了（当前 {current}）", $"AnySnap {rel.Version} is available (you have {current})"),
            Text = Updater.ShortNotes(rel.Notes),
            Buttons = { update, later, skip },
            DefaultButton = update,
            Icon = TaskDialogIcon.Information,
        };
        var choice = TaskDialog.ShowDialog(page);
        if (choice == skip) { _settings.SkippedVersion = rel.Version; _settings.Save(); return; }
        if (choice != update) return;

        _updating = true;
        Balloon(L.T($"正在下载 AnySnap {rel.Version}…", $"Downloading AnySnap {rel.Version}…"), ToolTipIcon.Info);
        Task.Run(async () =>
        {
            try
            {
                var exe = await Updater.InstallAsync(rel);
                _ui.Post(_ =>
                {
                    Process.Start(new ProcessStartInfo(exe, "--after-update") { UseShellExecute = false });
                    ExitThread();
                }, null);
            }
            catch (Exception e)
            {
                _ui.Post(_ =>
                {
                    _updating = false;
                    MessageBox.Show(L.T("更新失败：", "Update failed: ") + e.Message + L.T("\n\n可以到 GitHub 手动下载：", "\n\nYou can download it from GitHub: ") + rel.PageUrl,
                        "AnySnap", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                }, null);
            }
        });
    }

    // ---- menu ----

    static ToolStripMenuItem Item(string text, Action onClick, bool isChecked = false, bool enabled = true)
    {
        var i = new ToolStripMenuItem(text) { Checked = isChecked, Enabled = enabled };
        i.Click += (_, _) => onClick();
        return i;
    }

    void BuildMenu()
    {
        var menu = _icon.ContextMenuStrip!;
        menu.Items.Clear();

        menu.Items.Add(Item(L.T($"截取前台窗口（{_settings.HotkeyLabel}）", $"Capture front window ({_settings.HotkeyLabel})"), CaptureFromMenu));
        menu.Items.Add(new ToolStripSeparator());

        // Recent snapshots
        var recent = new ToolStripMenuItem(L.T("最近快照", "Recent snapshots"));
        var items = SnapshotStore.List(10);
        if (items.Count == 0) recent.DropDownItems.Add(Item(L.T("（还没有快照）", "(no snapshots yet)"), () => { }, enabled: false));
        foreach (var m in items)
        {
            var title = $"{m.CreatedAt:HH:mm:ss}  {m.AppName}";
            if (!string.IsNullOrEmpty(m.WindowTitle)) title += " — " + (m.WindowTitle.Length > 40 ? m.WindowTitle[..40] : m.WindowTitle);
            var snap = m;
            recent.DropDownItems.Add(Item(title.Replace("&", "&&"), () =>
                Delivery.Copy(snap, _settings.ClipboardFormat == ClipboardFormat.Auto ? ClipboardFormat.Files : _settings.ClipboardFormat, null)));
        }
        recent.DropDownItems.Add(new ToolStripSeparator());
        var keep = new ToolStripMenuItem(L.T("快照保留时间", "Keep snapshots for"));
        int current = SnapshotStore.RetentionDays;
        foreach (var (days, zh, en) in new[] { (1, "1 天", "1 day"), (3, "3 天（默认）", "3 days (default)"), (7, "7 天", "7 days"), (30, "30 天", "30 days"), (0, "永久保留", "Forever") })
        {
            int d = days;
            keep.DropDownItems.Add(Item(L.T(zh, en), () => { SnapshotStore.RetentionDays = d; SnapshotStore.PruneExpired(); }, current == days));
        }
        recent.DropDownItems.Add(keep);
        recent.DropDownItems.Add(Item(L.T("清空所有快照…", "Delete all snapshots…"), ConfirmClear));
        recent.DropDownItems.Add(Item(L.T("打开快照文件夹", "Open snapshot folder"), () =>
        {
            Directory.CreateDirectory(SnapshotStore.Root);
            Process.Start(new ProcessStartInfo("explorer.exe", $"\"{SnapshotStore.Root}\"") { UseShellExecute = true });
        }));
        menu.Items.Add(recent);

        // Destination
        var dest = new ToolStripMenuItem(L.T("快照目标位置", "After capture"));
        foreach (var (d, zh, en) in new[]
                 {
                     (Destination.Auto, "自动：发给最近用的 AI（Claude / Codex / ChatGPT / Antigravity …）", "Auto: the AI app you used last (Claude / Codex / ChatGPT / Antigravity …)"),
                     (Destination.Clipboard, "复制到剪贴板", "Copy to clipboard"),
                     (Destination.Claude, "固定发给 Claude 桌面版", "Always Claude Desktop"),
                     (Destination.SaveOnly, "仅保存（供 MCP / CLI 读取）", "Save only (for MCP / CLI)"),
                 })
        {
            var dd = d;
            dest.DropDownItems.Add(Item(L.T(zh, en), () => { _settings.Destination = dd; _settings.Save(); }, _settings.Destination == d));
        }
        menu.Items.Add(dest);

        // Clipboard format
        var fmt = new ToolStripMenuItem(L.T("剪贴板格式", "Clipboard format"));
        foreach (var (f, zh, en) in new[]
                 {
                     (ClipboardFormat.Auto, "自动（发给 Claude 时只贴截图；终端用文字引用；其它用文件）", "Auto (screenshot for Claude, text reference for terminals, files otherwise)"),
                     (ClipboardFormat.Files, "截图 + 文字文件", "Screenshot + text file"),
                     (ClipboardFormat.Reference, "文字引用（路径，适合终端 agent）", "Text reference (paths, for terminal agents)"),
                     (ClipboardFormat.Image, "仅截图", "Screenshot only"),
                 })
        {
            var ff = f;
            fmt.DropDownItems.Add(Item(L.T(zh, en), () => { _settings.ClipboardFormat = ff; _settings.Save(); }, _settings.ClipboardFormat == f));
        }
        menu.Items.Add(fmt);

        // Hotkey
        var hk = new ToolStripMenuItem(L.T("快捷键", "Hotkey"));
        foreach (var (k, zh, en) in new[]
                 {
                     (HotkeyKind.LeftRightCtrl, "同时按下左右 Ctrl", "Left + right Ctrl together"),
                     (HotkeyKind.LeftRightAlt, "同时按下左右 Alt", "Left + right Alt together"),
                     (HotkeyKind.LeftRightShift, "同时按下左右 Shift", "Left + right Shift together"),
                 })
        {
            var kk = k;
            hk.DropDownItems.Add(Item(L.T(zh, en), () => SetHotkey(kk), _settings.Hotkey == k));
        }
        if (_settings.CustomHotkey != null)
            hk.DropDownItems.Add(Item(L.T("自定义：", "Custom: ") + _settings.CustomHotkey.Label, () => SetHotkey(HotkeyKind.Custom), _settings.Hotkey == HotkeyKind.Custom));
        hk.DropDownItems.Add(new ToolStripSeparator());
        hk.DropDownItems.Add(Item(L.T("录制自定义快捷键…", "Record custom hotkey…"), RecordHotkey));
        menu.Items.Add(hk);

        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add(Item(L.T("包含截图", "Include screenshot"), () => { _settings.IncludeScreenshot = !_settings.IncludeScreenshot; _settings.Save(); }, _settings.IncludeScreenshot));
        menu.Items.Add(Item(L.T("播放音效", "Play sound"), () => { _settings.PlaySound = !_settings.PlaySound; _settings.Save(); }, _settings.PlaySound));
        var fx = new ToolStripMenuItem(L.T("截图动效", "Capture effect"));
        foreach (var style in Enum.GetValues<FlashStyle>())
        {
            var st = style;
            if (st == FlashStyle.Off) fx.DropDownItems.Add(new ToolStripSeparator());
            fx.DropDownItems.Add(Item(CaptureFlash.Title(st), () =>
            {
                _settings.FlashStyle = st; _settings.Save();
                // Preview it on the window that was in front before the menu opened.
                var target = _lastForeground;
                var t = new System.Windows.Forms.Timer { Interval = 250 };
                t.Tick += (_, _) => { t.Stop(); t.Dispose(); try { CaptureFlash.Show(target, st); } catch { } };
                t.Start();
            }, _settings.Effect == st));
        }
        menu.Items.Add(fx);
        bool startup = IsStartupEnabled();
        menu.Items.Add(Item(L.T("开机时启动", "Start with Windows"), () => SetStartup(!startup), startup));

        menu.Items.Add(new ToolStripSeparator());
        var connect = new ToolStripMenuItem(L.T("连接 AI 客户端（写入 MCP 配置）", "Connect AI client (add MCP config)"));
        connect.DropDownItems.Add(Item(L.T("Claude 桌面版…", "Claude Desktop…"), () => ConnectClient(McpClient.Claude)));
        connect.DropDownItems.Add(Item(L.T("Antigravity（Google 反重力）…", "Google Antigravity…"), () => ConnectClient(McpClient.Antigravity)));
        connect.DropDownItems.Add(Item("Codex…", () => ConnectClient(McpClient.Codex)));
        connect.DropDownItems.Add(new ToolStripSeparator());
        connect.DropDownItems.Add(Item(L.T("复制 MCP 配置（其他客户端）", "Copy MCP config (other clients)"), () =>
        {
            Clipboard.SetText(ClaudeConfig.McpJson());
            Balloon(L.T("MCP 配置已复制到剪贴板。", "MCP config copied to the clipboard."));
        }));
        menu.Items.Add(connect);
        menu.Items.Add(new ToolStripSeparator());
        var upd = new ToolStripMenuItem(L.T($"更新（当前 {Program.Version}）", $"Updates (you have {Program.Version})"));
        upd.DropDownItems.Add(Item(L.T("检查更新…", "Check for updates…"), () => CheckForUpdates(manual: true), enabled: !_updating));
        upd.DropDownItems.Add(Item(L.T("自动检查更新", "Check automatically"), () => { _settings.AutoCheckUpdates = !_settings.AutoCheckUpdates; _settings.Save(); }, _settings.AutoCheckUpdates));
        menu.Items.Add(upd);
        menu.Items.Add(Item(L.T("退出 AnySnap", "Quit AnySnap"), ExitThread));
    }

    void SetHotkey(HotkeyKind k)
    {
        _settings.Hotkey = k;
        _settings.Save();
        if (!_hotkeys.Start(_settings))
            MessageBox.Show(L.T("这个快捷键注册失败，可能被其他软件占用。", "Could not register this hotkey; another app may be using it."), "AnySnap");
        UpdateTooltip();
    }

    void RecordHotkey()
    {
        _hotkeys.Stop();
        using var dlg = new HotkeyRecorder();
        if (dlg.ShowDialog() == DialogResult.OK && dlg.Result != null)
        {
            _settings.CustomHotkey = dlg.Result;
            SetHotkey(HotkeyKind.Custom);
        }
        else
        {
            _hotkeys.Start(_settings);
        }
    }

    void ConfirmClear()
    {
        int n = SnapshotStore.AllIds().Count;
        if (MessageBox.Show(L.T($"删除全部 {n} 个快照？此操作无法撤销。", $"Delete all {n} snapshots? This cannot be undone."),
                "AnySnap", MessageBoxButtons.OKCancel, MessageBoxIcon.Warning) == DialogResult.OK)
            SnapshotStore.RemoveAll();
    }

    void ConnectClient(McpClient client)
    {
        var name = ClaudeConfig.DisplayName(client);
        var files = ClaudeConfig.ConfigFiles(client);
        if (files.Count == 0)
        {
            MessageBox.Show(L.T($"没有找到 {name} 的配置文件夹。请先安装并打开一次 {name}；或者用「复制 MCP 配置」手动添加。",
                    $"{name}'s config folder was not found. Install and open {name} once, or use \"Copy MCP config\" to add it by hand."),
                "AnySnap", MessageBoxButtons.OK, MessageBoxIcon.Information);
            return;
        }
        var exe = Environment.ProcessPath ?? "";
        var where = L.T($"将把 AnySnap（{exe}）加入 {name} 的 MCP 配置（会先备份原文件）。\n\n注意：之后不要再移动 AnySnap.exe，否则需要重新连接。\n\n继续吗？",
            $"AnySnap ({exe}) will be added to {name}'s MCP config (the file is backed up first).\n\nDon't move AnySnap.exe afterwards, or connect again.\n\nContinue?");
        if (MessageBox.Show(where, "AnySnap", MessageBoxButtons.OKCancel, MessageBoxIcon.Question) != DialogResult.OK) return;
        try
        {
            var done = ClaudeConfig.Install(client);
            MessageBox.Show(L.T("完成。", "Done. ") + ClaudeConfig.ReloadHint(client) + L.T("\n\n已更新：\n", "\n\nUpdated:\n")
                            + string.Join("\n", done), "AnySnap", MessageBoxButtons.OK, MessageBoxIcon.Information);
        }
        catch (Exception e)
        {
            MessageBox.Show(L.T("写入失败：", "Failed: ") + e.Message, "AnySnap", MessageBoxButtons.OK, MessageBoxIcon.Error);
        }
    }

    static bool IsStartupEnabled()
    {
        using var k = Registry.CurrentUser.OpenSubKey(RunKey);
        return k?.GetValue("AnySnap") is string;
    }

    static void SetStartup(bool on)
    {
        using var k = Registry.CurrentUser.CreateSubKey(RunKey);
        if (on) k.SetValue("AnySnap", $"\"{Environment.ProcessPath}\"");
        else k.DeleteValue("AnySnap", false);
    }

    protected override void ExitThreadCore()
    {
        _hotkeys.Dispose();
        if (_winEventHook != IntPtr.Zero) Native.UnhookWinEvent(_winEventHook);
        _pruneTimer.Dispose();
        _icon.Visible = false;
        _icon.Dispose();
        base.ExitThreadCore();
    }
}
