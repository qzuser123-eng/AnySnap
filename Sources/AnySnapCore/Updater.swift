#if os(macOS)
import Foundation
import Security
import CryptoKit

/// Checks GitHub Releases for a newer AnySnap and replaces AnySnap.app in place.
/// A download is installed only if it is signed by the "AnySnap Release" certificate,
/// so macOS keeps the user's permissions and nobody else's build can slip in.
public enum Updater {
    public static let repo = "qzuser123-eng/AnySnap"
    /// SHA-256 of the "AnySnap Release" signing certificate (DER).
    static let releaseCertSHA256 = "763fae65794db420ec89abc5c37c183145dd8e1f51b46c8de9678b4424fdc851"

    public struct Release {
        public let tag: String
        public let version: String
        public let notes: String
        public let assetURL: URL
        public let pageURL: URL
    }

    public enum UpdateError: LocalizedError {
        case noAsset, badArchive, signature(String), notWritable(String), api(String)
        public var errorDescription: String? {
            switch self {
            case .noAsset: return "The latest release has no macOS download."
            case .badArchive: return "AnySnap.app was not found in the download."
            case .signature(let s): return "The download is not signed by AnySnap's release certificate (\(s))."
            case .notWritable(let p): return "Can't replace \(p): no write access."
            case .api(let m): return "GitHub: \(m)"
            }
        }
    }

    /// ANYSNAP_FAKE_VERSION lets the tests pretend to be an old version.
    public static var currentVersion: String {
        if let v = ProcessInfo.processInfo.environment["ANYSNAP_FAKE_VERSION"], !v.isEmpty { return v }
        return AnySnapVersion
    }

    public static func isNewer(_ candidate: String, than current: String) -> Bool {
        func parts(_ s: String) -> [Int] {
            let core = s.trimmingCharacters(in: CharacterSet(charactersIn: "vV")).split(whereSeparator: { $0 == "-" || $0 == "+" }).first ?? ""
            return core.split(separator: ".").map { Int($0) ?? 0 }
        }
        let a = parts(candidate), b = parts(current)
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    static func request(_ url: URL) -> URLRequest {
        var r = URLRequest(url: url, timeoutInterval: 60)
        r.setValue("AnySnap/\(AnySnapVersion)", forHTTPHeaderField: "User-Agent")
        r.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        // CI runners share IPs and hit GitHub's anonymous rate limit; they pass a token.
        if let t = ProcessInfo.processInfo.environment["ANYSNAP_GITHUB_TOKEN"], !t.isEmpty, url.host == "api.github.com" {
            r.setValue("Bearer \(t)", forHTTPHeaderField: "Authorization")
        }
        return r
    }

    public static func latest() async throws -> Release {
        let url = URL(string: "https://api.github.com/repos/\(repo)/releases/latest")!
        let (data, _) = try await URLSession.shared.data(for: request(url))
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw UpdateError.api("unexpected response") }
        if obj["tag_name"] == nil, let m = obj["message"] as? String { throw UpdateError.api(m) }
        guard let tag = obj["tag_name"] as? String,
              let assets = obj["assets"] as? [[String: Any]] else { throw UpdateError.noAsset }
        guard let asset = assets.first(where: { ($0["name"] as? String)?.hasSuffix("-macOS.zip") == true }),
              let s = asset["browser_download_url"] as? String, let assetURL = URL(string: s) else { throw UpdateError.noAsset }
        let page = URL(string: obj["html_url"] as? String ?? "https://github.com/\(repo)/releases/latest")!
        return Release(tag: tag, version: tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV")),
                       notes: obj["body"] as? String ?? "", assetURL: assetURL, pageURL: page)
    }

    /// Throws unless `app` has a valid signature from the AnySnap Release certificate.
    public static func verify(app: URL) throws {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else {
            throw UpdateError.signature("unreadable")
        }
        let st = SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode), nil)
        guard st == errSecSuccess else { throw UpdateError.signature("invalid, OSStatus \(st)") }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any],
              let certs = dict[kSecCodeInfoCertificates as String] as? [SecCertificate],
              let leaf = certs.first else { throw UpdateError.signature("no certificate (ad-hoc signed)") }
        let der = SecCertificateCopyData(leaf) as Data
        let hash = SHA256.hash(data: der).map { String(format: "%02x", $0) }.joined()
        guard hash == releaseCertSHA256 else { throw UpdateError.signature("other certificate") }
    }

    /// Downloads, verifies and installs the release over `appURL`. The running app keeps
    /// working (its files stay open); relaunch it afterwards.
    public static func install(_ rel: Release, over appURL: URL) async throws {
        let fm = FileManager.default
        let parent = appURL.deletingLastPathComponent()
        guard fm.isWritableFile(atPath: parent.path) else { throw UpdateError.notWritable(parent.path) }
        let tmp = fm.temporaryDirectory.appendingPathComponent("AnySnap-update-\(UUID().uuidString)")
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }

        let (downloaded, resp) = try await URLSession.shared.download(for: request(rel.assetURL))
        if let h = resp as? HTTPURLResponse, h.statusCode != 200 { throw URLError(.badServerResponse) }
        let zip = tmp.appendingPathComponent("update.zip")
        try fm.moveItem(at: downloaded, to: zip)

        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-x", "-k", zip.path, tmp.appendingPathComponent("x").path]
        try ditto.run(); ditto.waitUntilExit()
        guard ditto.terminationStatus == 0 else { throw UpdateError.badArchive }
        let extracted = tmp.appendingPathComponent("x")
        guard let name = try fm.contentsOfDirectory(atPath: extracted.path).first(where: { $0.hasSuffix(".app") }) else {
            throw UpdateError.badArchive
        }
        let newApp = extracted.appendingPathComponent(name)
        try verify(app: newApp)

        // Swap: move the old app aside (inside the same folder, so it's a rename), move the new one in.
        let staged = parent.appendingPathComponent(".AnySnap-update-\(UUID().uuidString).app")
        try fm.moveItem(at: newApp, to: staged)
        let old = parent.appendingPathComponent(".AnySnap-old-\(UUID().uuidString).app")
        try fm.moveItem(at: appURL, to: old)
        do {
            try fm.moveItem(at: staged, to: appURL)
        } catch {
            try? fm.moveItem(at: old, to: appURL)
            try? fm.removeItem(at: staged)
            throw error
        }
        try? fm.removeItem(at: old)
        let xattr = Process()
        xattr.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        xattr.arguments = ["-dr", "com.apple.quarantine", appURL.path]
        try? xattr.run(); xattr.waitUntilExit()
    }

    /// Removes leftovers of an interrupted update next to the app (".AnySnap-old-*.app",
    /// ".AnySnap-update-*.app", ".AnySnap-*.zip", ".AnySnap-new"). Called at launch.
    @discardableResult
    public static func cleanupLeftovers(near appURL: URL = Bundle.main.bundleURL) -> [String] {
        let fm = FileManager.default
        let dir = appURL.deletingLastPathComponent()
        guard let names = try? fm.contentsOfDirectory(atPath: dir.path) else { return [] }
        var removed: [String] = []
        for n in names where n.hasPrefix(".AnySnap-") {
            let isLeftover = n.hasPrefix(".AnySnap-old-") || n.hasPrefix(".AnySnap-update-")
                || n == ".AnySnap-new" || n.hasSuffix(".zip")
            guard isLeftover else { continue }
            let u = dir.appendingPathComponent(n)
            if u.standardizedFileURL == appURL.standardizedFileURL { continue }
            if (try? fm.removeItem(at: u)) != nil { removed.append(n) }
        }
        // Temporary download folders from earlier runs.
        let tmp = fm.temporaryDirectory
        for n in (try? fm.contentsOfDirectory(atPath: tmp.path)) ?? [] where n.hasPrefix("AnySnap-update-") {
            try? fm.removeItem(at: tmp.appendingPathComponent(n))
        }
        return removed
    }

    public static func shortNotes(_ notes: String, max: Int = 600) -> String {
        var s = notes.replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "`", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        if s.count > max { s = String(s.prefix(max)) + "…" }
        return s
    }
}
#endif
