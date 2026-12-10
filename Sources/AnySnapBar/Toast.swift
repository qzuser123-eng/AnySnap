import AppKit

/// A small non-blocking message at the top of the screen that fades out by itself.
enum Toast {
    private static var current: NSWindow?

    static func show(_ text: String, seconds: TimeInterval = 3.5) {
        current?.orderOut(nil)
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 14, weight: .medium)
        label.textColor = .white
        label.maximumNumberOfLines = 3
        label.preferredMaxLayoutWidth = 520
        let size = label.fittingSize
        let pad: CGFloat = 18
        let rect = NSRect(x: screen.visibleFrame.midX - (size.width + pad * 2) / 2,
                          y: screen.visibleFrame.maxY - size.height - pad * 2 - 16,
                          width: size.width + pad * 2, height: size.height + pad * 2)
        let w = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.level = .statusBar
        w.ignoresMouseEvents = true
        w.isReleasedWhenClosed = false
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        let bg = NSView(frame: NSRect(origin: .zero, size: rect.size))
        bg.wantsLayer = true
        bg.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.78).cgColor
        bg.layer?.cornerRadius = 12
        label.frame = NSRect(x: pad, y: pad, width: size.width, height: size.height)
        bg.addSubview(label)
        w.contentView = bg
        w.alphaValue = 0
        w.orderFrontRegardless()
        current = w
        NSAnimationContext.runAnimationGroup { $0.duration = 0.15; w.animator().alphaValue = 1 }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.4; w.animator().alphaValue = 0 },
                                                 completionHandler: { w.orderOut(nil); if current === w { current = nil } })
        }
    }
}
