import AppKit
import QuartzCore

/// Codex-style flash over the window being captured, so you can see what was taken.
/// It is a separate, click-through window: the screenshot (one window via ScreenCaptureKit)
/// never contains it, and it never takes focus.
enum CaptureFlash {
    private static var live: [NSWindow] = []

    /// `cgFrame`: global screen rect with a top-left origin (CGWindowList coordinates).
    static func show(cgFrame: CGRect) {
        guard cgFrame.width > 20, cgFrame.height > 20, let primary = NSScreen.screens.first else { return }
        let rect = NSRect(x: cgFrame.minX, y: primary.frame.maxY - cgFrame.maxY,
                          width: cgFrame.width, height: cgFrame.height)
        let w = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.ignoresMouseEvents = true
        w.level = .screenSaver
        w.isReleasedWhenClosed = false
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        let v = NSView(frame: NSRect(origin: .zero, size: rect.size))
        v.wantsLayer = true
        v.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.55).cgColor
        v.layer?.borderColor = NSColor.controlAccentColor.cgColor
        v.layer?.borderWidth = 4
        v.layer?.cornerRadius = 10
        w.contentView = v
        w.alphaValue = 0
        w.orderFrontRegardless()
        live.append(w)

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.06
            w.animator().alphaValue = 1
        }, completionHandler: {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.35
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                w.animator().alphaValue = 0
            }, completionHandler: {
                w.orderOut(nil)
                live.removeAll { $0 === w }
            })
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
