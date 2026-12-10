using System.Drawing.Drawing2D;

namespace AnySnap;

/// Codex-style flash over the window that is being captured, so the user sees what was taken.
/// The overlay never takes focus and is not part of the screenshot (PrintWindow renders only the target).
public sealed class CaptureFlash : Form
{
    readonly System.Windows.Forms.Timer _timer = new() { Interval = 15 };
    readonly DateTime _start = DateTime.UtcNow;
    readonly int _holdMs;
    static readonly Color Accent = Color.FromArgb(10, 132, 255);

    CaptureFlash(Rectangle r)
    {
        FormBorderStyle = FormBorderStyle.None;
        ShowInTaskbar = false;
        TopMost = true;
        StartPosition = FormStartPosition.Manual;
        BackColor = Color.White;
        Opacity = 0;
        Bounds = r;
        DoubleBuffered = true;
        _holdMs = int.TryParse(Environment.GetEnvironmentVariable("ANYSNAP_FLASH_HOLD"), out var h) ? h : 0;
        _timer.Tick += (_, _) => Step();
    }

    protected override bool ShowWithoutActivation => true;

    protected override CreateParams CreateParams
    {
        get
        {
            var cp = base.CreateParams;
            cp.ExStyle |= 0x08000000 /*NOACTIVATE*/ | 0x80 /*TOOLWINDOW*/ | 0x20 /*TRANSPARENT*/ | 0x80000 /*LAYERED*/ | 0x8 /*TOPMOST*/;
            return cp;
        }
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        using var pen = new Pen(Accent, 6) { Alignment = PenAlignment.Inset };
        e.Graphics.DrawRectangle(pen, 0, 0, Width - 1, Height - 1);
    }

    void Step()
    {
        double t = (DateTime.UtcNow - _start).TotalMilliseconds;
        const double rise = 60, fall = 320, peak = 0.55;
        double o;
        if (t < rise) o = peak * t / rise;
        else if (t < rise + _holdMs) o = peak;
        else if (t < rise + _holdMs + fall) o = peak * (1 - (t - rise - _holdMs) / fall);
        else { _timer.Stop(); Close(); return; }
        Opacity = o;
    }

    /// Shows the flash over `hwnd` (call on the UI thread).
    public static void Show(IntPtr hwnd)
    {
        if (hwnd == IntPtr.Zero) return;
        var b = Native.FrameBounds(hwnd);
        var r = new Rectangle(b.Left, b.Top, b.Width, b.Height);
        if (r.Width < 20 || r.Height < 20) return;
        var f = new CaptureFlash(r);
        f.Show();
        f._timer.Start();
    }
}
