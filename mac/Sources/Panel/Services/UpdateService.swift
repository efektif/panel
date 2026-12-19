import AppKit
import CryptoKit
import Foundation

/// In-app Ed25519 updater: checks `<server>/releases/manifest.json`, verifies SHA-256 +
/// Ed25519 (public key embedded in Info.plist as `PanelUpdatePublicKey`), checks the new
/// bundle's code signature, then swaps `~/Applications/Panel.app`.
@MainActor
final class UpdateService {
    static let shared = UpdateService()
    private let currentVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0"
    private var timer: Timer?

    func startBackgroundChecks() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 24 * 3600, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.check(interactive: false) }
        }
    }

    func checkForUpdates() {
        check(interactive: true)
    }

    private func check(interactive: Bool) {
        guard let api = APIClient() else { return }
        var req = URLRequest(url: api.baseURL.appendingPathComponent("releases/manifest.json"))
        req.setValue("Bearer \(api.token)", forHTTPHeaderField: "Authorization")
        req.timeoutInterval = 8
        Task {
            do {
                let (data, resp) = try await URLSession.shared.data(for: req)
                guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                    throw NSError(domain: "panel.update", code: 1, userInfo: [NSLocalizedDescriptionKey: "manifest HTTP \((resp as? HTTPURLResponse)?.statusCode ?? -1)"])
                }
                let manifest = (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
                let latest = (manifest["version"] as? String) ?? ""
                let artifacts = (manifest["artifacts"] as? [[String: Any]]) ?? []
                let mac = artifacts.first { ($0["platform"] as? String) == "macos" }
                if !latest.isEmpty, let mac, compare(latest, currentVersion) > 0 {
                    if interactive {
                        prompt(version: latest, artifact: mac, api: api)
                    } else {
                        notify(title: "Panel update available", body: "Version \(latest) is ready — open the menu bar › Check for Updates.")
                    }
                } else if interactive {
                    info("Panel is up to date", "You have \(currentVersion).")
                }
            } catch {
                if interactive { info("Update check failed", error.localizedDescription) }
            }
        }
    }

    private func prompt(version: String, artifact: [String: Any], api: APIClient) {
        let alert = NSAlert()
        alert.messageText = "Panel \(version) is available"
        alert.informativeText = "You have \(currentVersion). Install and relaunch?"
        alert.addButton(withTitle: "Install Update")
        alert.addButton(withTitle: "Later")
        if alert.runModal() == .alertFirstButtonReturn {
            Task { await install(artifact: artifact, api: api) }
        }
    }

    private func install(artifact: [String: Any], api: APIClient) async {
        do {
            guard let path = artifact["url"] as? String,
                  let sha = artifact["sha256"] as? String,
                  let sigB64 = artifact["signature"] as? String else {
                throw NSError(domain: "panel.update", code: 2, userInfo: [NSLocalizedDescriptionKey: "manifest artifact incomplete"])
            }
            let url = path.hasPrefix("http") ? URL(string: path)! : api.baseURL.appendingPathComponent(String(path.drop(while: { $0 == "/" })))
            var req = URLRequest(url: url)
            req.setValue("Bearer \(api.token)", forHTTPHeaderField: "Authorization")
            req.timeoutInterval = 60
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                throw NSError(domain: "panel.update", code: 3, userInfo: [NSLocalizedDescriptionKey: "download failed"])
            }
            let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            guard digest == sha.lowercased() else {
                throw NSError(domain: "panel.update", code: 4, userInfo: [NSLocalizedDescriptionKey: "sha256 mismatch"])
            }
            guard let pubB64 = Bundle.main.object(forInfoDictionaryKey: "PanelUpdatePublicKey") as? String, !pubB64.isEmpty,
                  let pubData = Data(base64Encoded: pubB64), let sig = Data(base64Encoded: sigB64) else {
                throw NSError(domain: "panel.update", code: 5, userInfo: [NSLocalizedDescriptionKey: "update public key missing in app Info.plist"])
            }
            let key = try Curve25519.Signing.PublicKey(rawRepresentation: pubData)
            guard key.isValidSignature(sig, for: data) else {
                throw NSError(domain: "panel.update", code: 6, userInfo: [NSLocalizedDescriptionKey: "signature verification failed"])
            }

            let fm = FileManager.default
            let work = fm.temporaryDirectory.appendingPathComponent("panel-update-\(UUID().uuidString)")
            try fm.createDirectory(at: work, withIntermediateDirectories: true)
            let zip = work.appendingPathComponent("Panel.zip")
            try data.write(to: zip)
            try run("/usr/bin/ditto", ["-x", "-k", zip.path, work.appendingPathComponent("unpack").path])
            let unpack = work.appendingPathComponent("unpack")
            let apps = try fm.contentsOfDirectory(at: unpack, includingPropertiesForKeys: nil).filter { $0.pathExtension == "app" }
            guard let newApp = apps.first else {
                throw NSError(domain: "panel.update", code: 7, userInfo: [NSLocalizedDescriptionKey: "no .app in update archive"])
            }
            // Verify the new bundle's code signature before installing.
            try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", newApp.path])

            let dest = fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications/Panel.app")
            try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            let backup = dest.deletingLastPathComponent().appendingPathComponent("Panel.app.bak")
            if fm.fileExists(atPath: dest.path) {
                try? fm.removeItem(at: backup)
                try fm.moveItem(at: dest, to: backup)
            }
            do {
                try fm.copyItem(at: newApp, to: dest)
            } catch {
                try? fm.moveItem(at: backup, to: dest)
                throw error
            }
            try? fm.removeItem(at: work)
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            task.arguments = ["-n", dest.path]
            try? task.run()
            NSApp.terminate(nil)
        } catch {
            info("Update failed", error.localizedDescription)
        }
    }

    private func run(_ path: String, _ args: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            throw NSError(domain: "panel.update", code: Int(p.terminationStatus), userInfo: [NSLocalizedDescriptionKey: "\(path) failed"])
        }
    }

    private func compare(_ a: String, _ b: String) -> Int {
        let pa = a.split(separator: ".").map { Int($0) ?? 0 }
        let pb = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(pa.count, pb.count) {
            let x = i < pa.count ? pa[i] : 0
            let y = i < pb.count ? pb[i] : 0
            if x != y { return x > y ? 1 : -1 }
        }
        return 0
    }

    private func info(_ title: String, _ body: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = body
        a.runModal()
    }

    private func notify(title: String, body: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = body
        a.addButton(withTitle: "OK")
        DispatchQueue.main.async { a.runModal() }
    }
}
