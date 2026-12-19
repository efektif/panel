import SwiftUI
import AppKit

struct SettingsPage: View {
    @ObservedObject var model: PanelModel
    @ObservedObject var sync: SyncManager
    @State private var serverURL: String = UserDefaults.standard.string(forKey: "panel.serverURL") ?? ""
    @State private var token: String = ""
    @State private var savedMessage = ""

    init(model: PanelModel) {
        self.model = model
        self.sync = model.sync
        _serverURL = State(initialValue: UserDefaults.standard.string(forKey: "panel.serverURL") ?? "")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                PageHeader(title: "Settings")
                field("Server URL", text: $serverURL, placeholder: "http://100.x.y.z:8787")
                field("Token (stored in Keychain)", text: $token, placeholder: "paste bearer token", secure: true)
                HStack {
                    Button("Save & reconnect") { saveConnection() }
                        .buttonStyle(.borderedProminent).controlSize(.small)
                    if !savedMessage.isEmpty {
                        Text(savedMessage).font(.system(size: 10)).foregroundStyle(.green)
                    }
                }
                .padding(.horizontal, 14)

                Card {
                    VStack(alignment: .leading, spacing: 4) {
                        infoRow("Device ID", sync.deviceId)
                        infoRow("Sync", sync.connected ? "Connected" : (sync.lastError ?? "Offline"))
                        infoRow("Last sync", sync.lastSync?.formatted(date: .omitted, time: .shortened) ?? "—")
                        infoRow("Version", Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0")
                    }
                }
                .padding(.horizontal, 14)

                HStack(spacing: 8) {
                    Button("Send test notice") {
                        Task {
                            await sync.sendNotice(level: "info", title: "Panel test", body: "Hello from this Mac")
                            await sync.refreshNotices()
                            savedMessage = "Notice sent"
                        }
                    }
                    .controlSize(.small)
                    Button("Check for updates") { UpdateService.shared.checkForUpdates() }
                        .controlSize(.small)
                }
                .padding(.horizontal, 14)

                Text("Saved server URL applies after reopening Panel. Token changes apply on next launch.")
                    .font(.system(size: 9)).foregroundStyle(.white.opacity(0.4)).padding(.horizontal, 14)
            }
            .padding(.bottom, 10)
        }
        .onAppear {
            token = Keychain.read(service: "panel", account: "token") ?? ""
        }
    }

    private func field(_ title: String, text: Binding<String>, placeholder: String, secure: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 10, weight: .medium)).foregroundStyle(.white.opacity(0.55))
            Group {
                if secure {
                    SecureField(placeholder, text: text)
                } else {
                    TextField(placeholder, text: text)
                }
            }
            .textFieldStyle(.plain)
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(.white)
            .padding(7)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.1)))
        }
        .padding(.horizontal, 14)
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).font(.system(size: 10)).foregroundStyle(.white.opacity(0.5))
            Spacer()
            Text(value).font(.system(size: 10, design: .monospaced)).foregroundStyle(.white.opacity(0.8)).lineLimit(1).truncationMode(.middle)
        }
    }

    private func saveConnection() {
        let url = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !url.isEmpty { UserDefaults.standard.set(url, forKey: "panel.serverURL") }
        if !token.isEmpty { Keychain.set(service: "panel", account: "token", value: token) }
        savedMessage = "Saved"
    }
}
