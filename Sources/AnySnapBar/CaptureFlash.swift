import AppKit
import QuartzCore

enum FlashStyle: String, CaseIterable {
    case outline      // glowing outline only (default)
    case fill         // whole window flashes white
    case viewfinder   // four corner brackets close in
    case fillOutline  // white flash + outline
    case off

    var title: String {
        switch self {
        case .outline: return "轮廓发光"
        case .fill: return "整窗闪白"
        case .viewfinder: return "取景框"
        case .fillOutline: return "闪白 + 轮廓"
        case .off: return "关闭"
        }
    }
}

/// Codex-style feedback over the window being captured, so you can see what was taken.
/// It is a separate, click-through window: the screenshot (one window via ScreenCaptureKit)
/// never contains it, and it never takes focus.
enum CaptureFlash {
    private static var live: [NSWindow] = []

    /// `cgFrame`: global screen rect with a top-left origin (CGWindowList coordinates).
    static func show(cgFrame: CGRect, style: FlashStyle) {
        guard style != .off, cgFrame.width > 20, cgFrame.height > 20, let primary = NSScreen.screens.first else { return }
        let target = NSRect(x: cgFrame.minX, y: primary.frame.maxY - cgFrame.maxY,
                            width: cgFrame.width, height: cgFrame.height)
        // Room around the window for the glow.
        let margin: CGFloat = style == .outline || style == .fillOutline ? 24 : 0
        let rect = target.insetBy(dx: -margin, dy: -margin)
        let w = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.ignoresMouseEvents = true
        w.level = .screenSaver
        w.isReleasedWhenClosed = false
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        let root = NSView(frame: NSRect(origin: .zero, size: rect.size))
        root.wantsLayer = true
        w.contentView = root
        let inner = CGRect(x: margin, y: margin, width: target.width, height: target.height)
        let accent = NSColor.controlAccentColor

        var fadeIn = 0.07, hold = 0.12, fadeOut = 0.45
        switch style {
        case .fill:
            let l = CALayer(); l.frame = inner; l.cornerRadius = 10
            l.backgroundColor = NSColor.white.withAlphaComponent(0.85).cgColor
            root.layer?.addSublayer(l)
            fadeIn = 0.04; hold = 0.02; fadeOut = 0.32
        case .outline, .fillOutline:
            if style == .fillOutline {
                let f = CALayer(); f.frame = inner; f.cornerRadius = 10
                f.backgroundColor = NSColor.white.withAlphaComponent(0.5).cgColor
                root.layer?.addSublayer(f)
            }
            let ring = CALayer(); ring.frame = inner; ring.cornerRadius = 10
            ring.borderWidth = 3; ring.borderColor = accent.cgColor
            ring.shadowColor = accent.cgColor; ring.shadowOpacity = 1; ring.shadowRadius = 12; ring.shadowOffset = .zero
            ring.shadowPath = CGPath(roundedRect: ring.bounds, cornerWidth: 10, cornerHeight: 10, transform: nil)
            root.layer?.addSublayer(ring)
            if style == .outline { hold = 0.18; fadeOut = 0.55 }
        case .viewfinder:
            let len = min(42, min(inner.width, inner.height) / 4)
            let path = CGMutablePath()
            let r = inner.insetBy(dx: 10, dy: 10)
            for (x, y, dx, dy) in [(r.minX, r.minY, 1.0, 1.0), (r.maxX, r.minY, -1.0, 1.0),
                                   (r.minX, r.maxY, 1.0, -1.0), (r.maxX, r.maxY, -1.0, -1.0)] {
                path.move(to: CGPoint(x: x + dx * len, y: y)); path.addLine(to: CGPoint(x: x, y: y))
                path.addLine(to: CGPoint(x: x, y: y + dy * len))
            }
            let s = CAShapeLayer(); s.frame = root.bounds; s.path = path
            s.fillColor = nil; s.strokeColor = NSColor.white.cgColor; s.lineWidth = 5
            s.lineCap = .round; s.lineJoin = .round
            s.shadowColor = NSColor.black.cgColor; s.shadowOpacity = 0.55; s.shadowRadius = 4; s.shadowOffset = .zero
            root.layer?.addSublayer(s)
            // Brackets start a little wider and close in on the window.
            let grow = CABasicAnimation(keyPath: "transform.scale")
            grow.fromValue = 1.06; grow.toValue = 1.0; grow.duration = 0.22
            grow.timingFunction = CAMediaTimingFunction(name: .easeOut)
            s.anchorPoint = CGPoint(x: 0.5, y: 0.5); s.frame = root.bounds
            s.add(grow, forKey: "grow")
            fadeIn = 0.08; hold = 0.22; fadeOut = 0.35
        case .off:
            return
        }
        if let h = ProcessInfo.processInfo.environment["ANYSNAP_FLASH_HOLD"].flatMap(Double.init) { hold += h / 1000 }

        w.alphaValue = 0
        w.orderFrontRegardless()
        live.append(w)
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = fadeIn
            w.animator().alphaValue = 1
        }, completionHandler: {
            DispatchQueue.main.asyncAfter(deadline: .now() + hold) {
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = fadeOut
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    w.animator().alphaValue = 0
                }, completionHandler: {
                    w.orderOut(nil)
                    live.removeAll { $0 === w }
                })
            }
        })
    }

    /// Frame of the front window of the frontmost app (what a hotkey capture will take).
    static func frontWindowFrame() -> CGRect? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return nil }
        let opts: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let info = CGWindowListCopyWindowInfo(opts, kCGNullWindowID) as? [[String: Any]] else { return nil }
        for w in info {
            guard (w[kCGWindowOwnerPID as String] as? Int32) == pid,
                  (w[kCGWindowLayer as String] as? Int) == 0,
                  let b = w[kCGWindowBounds as String] as? [String: Any],
                  let r = CGRect(dictionaryRepresentation: b as CFDictionary),
                  r.width > 40, r.height > 40 else { continue }
            return r
        }
        return nil
    }
}
