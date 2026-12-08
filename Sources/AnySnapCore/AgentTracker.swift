#if os(macOS)
import AppKit

/// Remembers which AI agent app the user used most recently, so a hotkey capture
/// goes to that agent (and only that one) instead of a hard-coded app.
public final class AgentTracker {
    public struct Agent { public let bundleID: String; public let name: String }

    /// Desktop AI agents AnySnap can paste into. Matched by bundle id, then by app name.
    public static let known: [Agent] = [
        Agent(bundleID: "com.anthropic.claudefordesktop", name: "Claude"),
        Agent(bundleID: "com.openai.codex", name: "Codex"),
        Agent(bundleID: "com.openai.chat", name: "ChatGPT"),
        Agent(bundleID: "com.google.antigravity", name: "Antigravity"),
        Agent(bundleID: "com.todesktop.230313mzl4w4u92", name: "Cursor"),
        Agent(bundleID: "com.exafunction.windsurf", name: "Windsurf"),
    ]

    public static let shared = AgentTracker()
    private let key = "lastAgentBundleID"
    private var observer: NSObjectProtocol?

    public static func agent(for app: NSRunningApplication?) -> Agent? {
        guard let app else { return nil }
        if let b = app.bundleIdentifier, let a = known.first(where: { $0.bundleID == b }) { return a }
        let name = app.localizedName ?? ""
        if let a = known.first(where: { name.caseInsensitiveCompare($0.name) == .orderedSame }) {
            return Agent(bundleID: app.bundleIdentifier ?? a.bundleID, name: a.name)
        }
        return nil
    }

    /// The agent the user switched to most recently (persisted across restarts).
    public private(set) var lastBundleID: String? {
        get { UserDefaults.standard.string(forKey: key) }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    public func start() {
        if let a = Self.agent(for: NSWorkspace.shared.frontmostApplication) { lastBundleID = a.bundleID }
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if let a = Self.agent(for: app) { self?.lastBundleID = a.bundleID }
        }
    }

    /// Where a capture should go: the last-used agent if it is still running,
    /// otherwise the only running agent. nil when it is ambiguous or none is running.
    public func currentTarget() -> NSRunningApplication? {
        if let b = lastBundleID, let app = NSRunningApplication.runningApplications(withBundleIdentifier: b).first {
            return app
        }
        let running = NSWorkspace.shared.runningApplications.filter { Self.agent(for: $0) != nil }
        return running.count == 1 ? running[0] : nil
    }
}
#endif
