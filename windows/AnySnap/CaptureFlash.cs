using System.Drawing.Drawing2D;

namespace AnySnap;

public enum FlashStyle { Outline, Fill, Viewfinder, FillOutline, Off }

/// Codex-style feedback over the window being captured, so the user sees what was taken.
/// The overlay never takes focus and is not part of the screenshot (PrintWindow renders only the target).
public sealed class CaptureFlash : Form
{
    readonly System.Windows.Forms.Timer _timer = new() { Interval = 15 };
    readonly DateTime _start = DateTime.UtcNow;
    readonly FlashStyle _style;
    readonly Rectangle _inner;   // the window, in this form's client coordinates
    readonly double _rise, _hold, _fall, _peak;
    static readonly Color Accent = Color.FromArgb(10, 132, 255);
    static readonly Color Key = Color.FromArgb(255, 0, 255);

    CaptureFlash(Rectangle window, FlashStyle style)
    {
        _style = style;
        int margin = style is FlashStyle.Outline or FlashStyle.FillOutline ? 10 : 0;
        FormBorderStyle = FormBorderStyle.None;
        ShowInTaskbar = false;
        TopMost = true;
        StartPosition = FormStartPosition.Manual;
        Bounds = Rectangle.Inflate(window, margin, margin);
        _inner = new Rectangle(margin, margin, window.Width, window.Height);
        DoubleBuffered = true;
        Opacity = 0;
        // Fill styles are a white sheet; outline styles draw on a see-through (color-keyed) background.
        if (style == FlashStyle.Fill) BackColor = Color.White;
        else { BackColor = Key; TransparencyKey = Key; }
        (_rise, _hold, _fall, _peak) = style switch
        {
            FlashStyle.Fill => (40.0, 20.0, 300.0, 0.8),
            FlashStyle.FillOutline => (60.0, 60.0, 320.0, 0.6),
            FlashStyle.Viewfinder => (70.0, 220.0, 350.0, 1.0),
            _ => (70.0, 180.0, 520.0, 1.0),
        };
        if (int.TryParse(Environment.GetEnvironmentVariable("ANYSNAP_FLASH_HOLD"), out var h)) _hold += h;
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
        var g = e.Graphics;
        g.SmoothingMode = SmoothingMode.None;   // anti-aliasing would blend with the color key
        switch (_style)
        {
            case FlashStyle.FillOutline:
                using (var b = new SolidBrush(Color.White)) g.FillRectangle(b, _inner);
                DrawGlow(g);
                break;
            case FlashStyle.Outline:
                DrawGlow(g);
                break;
            case FlashStyle.Viewfinder:
                DrawBrackets(g);
                break;
        }
    }

    void DrawGlow(Graphics g)
    {
        // A soft outer glow (lighter rings) around a solid accent ring.
        for (int i = 8; i >= 1; i--)
        {
            var c = Color.FromArgb(Accent.R + (255 - Accent.R) * i / 12, Accent.G + (255 - Accent.G) * i / 12, 255);
            using var p = new Pen(Color.FromArgb(255, c), 1);
            g.DrawRectangle(p, Rectangle.Inflate(_inner, i, i));
        }
        using var ring = new Pen(Accent, 4) { Alignment = PenAlignment.Inset };
        g.DrawRectangle(ring, _inner.X, _inner.Y, _inner.Width - 1, _inner.Height - 1);
    }

    void DrawBrackets(Graphics g)
    {
        // Corners close in over the first 220 ms.
        double t = Math.Min(1, (DateTime.UtcNow - _start).TotalMilliseconds / 220);
        int grow = (int)(Math.Min(_inner.Width, _inner.Height) * 0.03 * (1 - t));
        var r = Rectangle.Inflate(_inner, grow - 12, grow - 12);
        int len = Math.Min(48, Math.Min(r.Width, r.Height) / 4);
        using var shadow = new Pen(Color.FromArgb(40, 40, 40), 8) { StartCap = LineCap.Square, EndCap = LineCap.Square };
        using var pen = new Pen(Color.White, 5) { StartCap = LineCap.Square, EndCap = LineCap.Square };
        foreach (var p in new[] { shadow, pen })
        {
            g.DrawLines(p, new[] { new Point(r.Left, r.Top + len), new Point(r.Left, r.Top), new Point(r.Left + len, r.Top) });
            g.DrawLines(p, new[] { new Point(r.Right - len, r.Top), new Point(r.Right, r.Top), new Point(r.Right, r.Top + len) });
            g.DrawLines(p, new[] { new Point(r.Left, r.Bottom - len), new Point(r.Left, r.Bottom), new Point(r.Left + len, r.Bottom) });
            g.DrawLines(p, new[] { new Point(r.Right - len, r.Bottom), new Point(r.Right, r.Bottom), new Point(r.Right, r.Bottom - len) });
        }
    }

    void Step()
    {
        double t = (DateTime.UtcNow - _start).TotalMilliseconds;
        double o;
        if (t < _rise) o = _peak * t / _rise;
        else if (t < _rise + _hold) o = _peak;
        else if (t < _rise + _hold + _fall) o = _peak * (1 - (t - _rise - _hold) / _fall);
        else { _timer.Stop(); Close(); FlashClosed?.Invoke(); return; }
        Opacity = o;
        if (_style == FlashStyle.Viewfinder && t < 260) Invalidate();
    }

    /// Raised when a flash has finished (used by the `flash-demo` command).
    public static event Action? FlashClosed;

    /// Shows the effect over `hwnd` (call on the UI thread).
    public static void Show(IntPtr hwnd, FlashStyle style)
    {
        if (hwnd == IntPtr.Zero || style == FlashStyle.Off) return;
        var b = Native.FrameBounds(hwnd);
        var r = new Rectangle(b.Left, b.Top, b.Width, b.Height);
        if (r.Width < 20 || r.Height < 20) { FlashClosed?.Invoke(); return; }
        var f = new CaptureFlash(r, style);
        f.Show();
        f._timer.Start();
    }

    public static string Title(FlashStyle s) => s switch
    {
        FlashStyle.Outline => L.T("轮廓发光", "Glowing outline"),
        FlashStyle.Fill => L.T("整窗闪白", "White flash"),
        FlashStyle.Viewfinder => L.T("取景框", "Viewfinder corners"),
        FlashStyle.FillOutline => L.T("闪白 + 轮廓", "White flash + outline"),
        _ => L.T("关闭", "Off"),
    };
}
