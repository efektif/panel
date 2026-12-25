import AppKit
import PanelCore
import SwiftUI

struct SettingsPage: View {
    @ObservedObject var model: PanelModel
    @ObservedObject private var updates = UpdateService.shared
    @AppStorage("panel.captureClips") private var captureClips = true
    @AppStorage("panel.shareMedia") private var shareMedia = true
    @AppStorage("panel.onlineLyrics") private var onlineLyrics = false
    @State private var address = Settings.server
    @State private var token = ""
    @State private var addressProblem = ""
    @State private var city = ""
    @State private var changingCity = false
    @FocusState private var field: PanelField?

    private var workspace: Workspace { model.workspace }

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    server
                    Rule().padding(.top, 6)
                    SectionTitle("Style")
                    Segments(model.style) { model.style = $0 }
                    Rule().padding(.top, 6)
                    prayer.id("prayer")
                    Rule().padding(.top, 6)
                    SectionTitle("Sharing")
                    SwitchRow(label: "Keep clipboard history", detail: "Copied text goes to your server and devices", isOn: $captureClips)
                    SwitchRow(label: "Share now playing", detail: "Shows this Mac's track on your other devices", isOn: $shareMedia)
                    SwitchRow(label: "Look up synced lyrics", detail: "Sends track title and artist to lrclib.net", isOn: $onlineLyrics)
                    Rule().padding(.top, 6)
                    plan
                    Rule().padding(.top, 6)
                    HStack {
                        Text(updates.available.isEmpty ? "Version \(updates.currentVersion)" : "Version \(updates.available) is available").font(.body13).foregroundStyle(Ink.dim)
                        Spacer()
                        PanelButton(updates.available.isEmpty ? "Check for updates" : "Install update") { updates.checkForUpdates() }
                    }
                    Text("Control-Option-P opens and closes the panel from any app.").font(.small11).foregroundStyle(Ink.dim)
                }
                .padding(.bottom, 6)
            }
            .onAppear {
                guard model.wantsField == .city else { return }
                model.wantsField = nil
                DispatchQueue.main.async {
                    reader.scrollTo("prayer", anchor: .top)
                    field = .city
                }
            }
        }
        .onChange(of: shareMedia) { model.media.relaySoon() }
        .onChange(of: onlineLyrics) { model.media.findLyrics() }
    }

    // MARK: server

    private var server: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle("Server")
            TextField("Server address", text: $address, prompt: prompt("Server address, http://100.x.y.z:8787"))
                .textFieldStyle(FieldStyle()).focused($field, equals: .address).onSubmit(connect)
            HStack(spacing: 6) {
                SecureField("Token", text: $token, prompt: prompt(Settings.token.isEmpty ? "Token" : "Token saved. Type to replace it"))
                    .textFieldStyle(FieldStyle()).focused($field, equals: .token).onSubmit(connect)
                PanelButton("Connect", action: connect)
            }
            Text(state).font(.body13).foregroundStyle(!addressProblem.isEmpty || model.sync.link == .unauthorized ? Ink.alert : Ink.dim)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var state: String {
        if !addressProblem.isEmpty { return addressProblem }
        switch model.sync.link {
        case .online: return "Connected."
        case .connecting: return "Connecting…"
        case .offline: return "Cannot reach the server. Check the address and that Tailscale is connected."
        case .unauthorized: return "The server refused this token. Enter the one it was set up with."
        case .setup: return "Enter the token from your server setup to sync."
        }
    }

    private func connect() {
        guard model.sync.connect(server: address, token: token) else {
            addressProblem = "Enter a server address starting with http:// or https://"
            return
        }
        addressProblem = ""
        token = ""
        field = nil
    }

    // MARK: prayer

    @ViewBuilder private var prayer: some View {
        let place = workspace.prayer?.location
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle("Prayer times")
            if let place, !changingCity {
                HStack {
                    Text(place.city ?? "\(place.latitude), \(place.longitude)").font(.body13).foregroundStyle(Ink.text)
                    Spacer()
                    PanelButton("Change city") { changingCity = true; DispatchQueue.main.async { field = .city } }
                    PanelButton("Turn off") { workspace.setPrayer(nil) }
                }
            } else {
                TextField("City", text: $city, prompt: prompt(workspace.online ? "City, or latitude, longitude" : "Connect to the server to set a location"))
                    .textFieldStyle(FieldStyle()).focused($field, equals: .city).disabled(!workspace.online)
                    .onSubmit { if let first = Cities.search(city).first { choose(first) } }
                let matches = Cities.search(city)
                ForEach(matches, id: \.city) { match in
                    Row(name: "Use \(match.city ?? "")", action: { choose(match) }) {
                        Text(match.city ?? "").font(.body13).foregroundStyle(Ink.text)
                        Spacer()
                        Text(match.timezone).font(.body13).foregroundStyle(Ink.dim)
                    }
                }
                if matches.isEmpty && !city.trimmingCharacters(in: .whitespaces).isEmpty {
                    Text("City not listed. Enter its latitude, longitude instead.").font(.body13).foregroundStyle(Ink.dim)
                }
            }
            if let place {
                Segments(options: PrayerLocation.methods.map { (value: $0.id, label: $0.label) }, chosen: place.method ?? "kemenag") { method in change { $0.method = method } }
                SwitchRow(label: "Later Asr (Hanafi)", isOn: Binding(get: { place.hanafiAsr ?? false }, set: { on in change { $0.hanafiAsr = on } }))
                if place.method == "umm_al_qura" {
                    SwitchRow(label: "Ramadan Isha", detail: "120 minutes after Maghrib instead of 90", isOn: Binding(get: { place.ramadan ?? false }, set: { on in change { $0.ramadan = on } }))
                }
            }
        }
    }

    private func change(_ edit: (inout PrayerLocation) -> Void) {
        guard var place = workspace.prayer?.location else { return }
        edit(&place)
        workspace.setPrayer(place)
    }

    /// A new city keeps the chosen method.
    private func choose(_ match: PrayerLocation) {
        var next = match
        if let place = workspace.prayer?.location {
            next.method = place.method
            next.hanafiAsr = place.hanafiAsr
            next.ramadan = place.ramadan
        }
        workspace.setPrayer(next)
        changingCity = false
        city = ""
        field = nil
    }

    // MARK: plan

    private var plan: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle("Plan")
            if let license = workspace.license {
                Text(license.isPro ? "Pro, with \(license.clipboardLimit) snippets of history."
                    : "Free, with sync on every device and \(license.clipboardLimit) snippets. Pro keeps 2000.")
                    .font(.body13).foregroundStyle(Ink.text).fixedSize(horizontal: false, vertical: true)
                if !license.isPro && !workspace.checkout.isEmpty {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 6) {
                        ForEach(workspace.checkout) { option in
                            PanelButton(option.label) { if let url = URL(string: option.url) { NSWorkspace.shared.open(url) } }
                                .help("Opens \(URL(string: option.url)?.host ?? "the checkout page")")
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            } else {
                Text("Your plan loads once the server is reachable.").font(.body13).foregroundStyle(Ink.dim)
            }
        }
    }
}
