import Foundation
import AnySnapCore

#if os(macOS)
let usage = """
anysnap \(AnySnapVersion) — app snapshots for AI agents

USAGE
  anysnap capture [--app NAME] [--no-screenshot] [--include-host] [--in-process] [--json|--context] [--copy]
      Capture the frontmost window. When run from a terminal, the terminal itself is skipped,
      so you get the window behind it. --app targets a specific app instead.
  anysnap latest [--json|--context]     Show the latest snapshot (taken with the hotkey)
  anysnap list [N]                      List recent snapshots
  anysnap show ID [--json|--context]    Show one snapshot
  anysnap mcp                           Run as an MCP server over stdio
  anysnap connect claude|antigravity|codex    Add AnySnap to that client's MCP config
  anysnap update [--yes] [--app PATH]   Check GitHub for a newer version (--yes: download and install it)
  anysnap version
  anysnap doctor                        Check permissions

Output defaults to a short reference with file paths; --context prints the full markdown,
--json prints metadata. Snapshots are stored in \(SnapshotStore.root.path)
"""

let args = Array(CommandLine.arguments.dropFirst())

func flag(_ name: String) -> Bool { args.contains(name) }

func value(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    return args[i + 1]
}

func printErr(_ s: String) {
    FileHandle.standardError.write(Data((s + "\n").utf8))
}

func output(_ m: SnapshotMeta) {
    if flag("--json") {
        print(SnapshotStore.json(m))
    } else if flag("--context") {
        print(SnapshotStore.context(of: m))
    } else {
        print(Delivery.referenceText(m))
    }
    if flag("--copy") {
        Delivery.copy(m, format: .files, forApp: nil)
    }
}

switch args.first ?? "help" {
case "capture":
    var o = CaptureOptions()
    o.includeScreenshot = !flag("--no-screenshot")
    o.appName = value("--app")
    if !flag("--include-host"), let host = Snapshotter.hostApplicationPID() {
        o.excludePIDs.insert(host)
    }
    do {
        if !flag("--in-process"), let viaApp = CaptureBroker.requestCapture(o) {
            output(try viaApp.get())
        } else {
            output(try await Snapshotter.capture(o))
        }
    } catch {
        printErr("capture failed: \(error)")
        exit(1)
    }

case "latest":
    guard let m = SnapshotStore.latest() else {
        printErr("no snapshots yet")
        exit(1)
    }
    output(m)

case "list":
    let n = args.count > 1 ? Int(args[1]) ?? 20 : 20
    let df = ISO8601DateFormatter()
    for m in SnapshotStore.list(limit: n) {
        print("\(m.id)\t\(df.string(from: m.createdAt))\t\(m.appName)\t\(m.windowTitle ?? "")")
    }

case "show":
    guard args.count > 1, let m = SnapshotStore.load(id: args[1]) else {
        printErr("snapshot not found")
        exit(1)
    }
    output(m)

case "connect":
    let name = args.count > 1 ? args[1].lowercased() : ""
    guard let client = MCPClient.allCases.first(where: { $0.rawValue == name }) else {
        printErr("usage: anysnap connect claude|antigravity|codex")
        exit(2)
    }
    // Point the client at the real binary, not a symlink such as ~/.local/bin/anysnap.
    let exe = URL(fileURLWithPath: Bundle.main.executablePath ?? CommandLine.arguments[0]).resolvingSymlinksInPath().path
    do {
        let files = try client.connect(command: exe)
        print("Connected AnySnap to \(client.displayName):")
        files.forEach { print("  " + $0.path) }
        print(client.reloadHint)
    } catch {
        printErr("connect failed: \(error.localizedDescription)")
        exit(1)
    }
case "version", "--version":
    print(AnySnapVersion)

case "verify-app":
    // Used by the tests: is this .app signed by the AnySnap Release certificate?
    guard args.count > 1 else { printErr("usage: anysnap verify-app PATH"); exit(2) }
    do { try Updater.verify(app: URL(fileURLWithPath: args[1])); print("ok") }
    catch { printErr(error.localizedDescription); exit(1) }

case "update":
    // The app this CLI lives in: AnySnap.app/Contents/Helpers/anysnap
    let exeURL = URL(fileURLWithPath: Bundle.main.executablePath ?? CommandLine.arguments[0]).resolvingSymlinksInPath()
    let bundled = exeURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let appURL = value("--app").map { URL(fileURLWithPath: $0) } ?? bundled
    let sem = DispatchSemaphore(value: 0)
    final class Box: @unchecked Sendable { var code: Int32 = 0 }
    let box = Box()
    let yes = flag("--yes")
    // Detached: the main thread waits on the semaphore below.
    Task.detached {
        defer { sem.signal() }
        do {
            let rel = try await Updater.latest()
            let cur = Updater.currentVersion
            print("Current version: \(cur)")
            print("Latest release:  \(rel.version) (\(rel.pageURL.absoluteString))")
            guard Updater.isNewer(rel.version, than: cur) else { print("AnySnap is up to date."); return }
            guard yes else { print("Update available. Run `anysnap update --yes` to install it."); return }
            guard appURL.pathExtension == "app" else { printErr("Not inside AnySnap.app; pass --app PATH"); box.code = 1; return }
            try await Updater.install(rel, over: appURL)
            Updater.cleanupLeftovers(near: appURL)
            print("Updated to \(rel.version): \(appURL.path)")
            print("Restart AnySnap (menu bar → 退出 AnySnap, then open it again).")
        } catch {
            printErr("update failed: \(error.localizedDescription)")
            box.code = 1
        }
    }
    sem.wait()
    exit(box.code)

case "mcp":
    MCPServer().run()

case "doctor":
    let host = Snapshotter.hostApplicationPID()
    print("anysnap \(AnySnapVersion)")
    print("Accessibility:    \(AXReader.isTrusted() ? "granted" : "NOT granted")")
    print("Screen Recording: \(WindowCapture.hasPermission() ? "granted" : "NOT granted")")
    print("Host app pid:     \(host.map(String.init) ?? "none")")
    print("Snapshot folder:  \(SnapshotStore.root.path)")
    print("")
    print("Note: macOS attributes these permissions to the app that launched anysnap")
    print("(Terminal, Claude Desktop, ...). Grant them to that app in System Settings → Privacy & Security.")

default:
    print(usage)
}
#else
// Linux/other builds: only the MCP server (tools report that AnySnap needs macOS).
switch CommandLine.arguments.dropFirst().first ?? "help" {
case "mcp":
    MCPServer().run()
default:
    print("anysnap \(AnySnapVersion) — AnySnap captures Mac windows and only works on macOS.\nUSAGE: anysnap mcp   (MCP server over stdio)")
}
#endif
