import CoreImage.CIFilterBuiltins
import PanelCore
import SwiftUI

struct ClipsPage: View {
    @ObservedObject var model: PanelModel
    @AppStorage("panel.captureClips") private var capturing = true
    @FocusState private var field: PanelField?

    private var workspace: Workspace { model.workspace }

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Segments(model.clipsSection) { model.clipsSection = $0 }
                Spacer()
                if model.clipsSection != .drop {
                    Text(model.clipsSection == .files ? "\(workspace.files.count)" : "\(model.sync.clips.count)" + (workspace.license.map { " of \($0.clipboardLimit)" } ?? ""))
                        .font(.body13).foregroundStyle(Ink.dim).monospacedDigit()
                }
            }
            switch model.clipsSection {
            case .snippets: snippets
            case .files: files
            case .drop: PhoneDrop(model: model)
            }
        }
        .onAppear { moveFocus() }
        .onChange(of: model.wantsField) { moveFocus() }
    }

    private func moveFocus() {
        guard model.wantsField == .filter else { return }
        model.wantsField = nil
        DispatchQueue.main.async { field = .filter }
    }

    private var snippets: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                TextField("Filter snippets", text: $model.clipFilter, prompt: prompt("Filter snippets"))
                    .textFieldStyle(FieldStyle()).focused($field, equals: .filter)
                    .onSubmit { field = nil; model.selected = model.shownClips.first?.id }
                ConfirmButton(model: model, id: "clear", name: "Clear unpinned", question: "Clear them?") { workspace.clearClips() }
                    .disabled(!model.sync.clips.contains { !$0.pinned })
            }
            Rows(selected: model.selected) {
                if model.shownClips.isEmpty {
                    EmptyNote(!model.clipFilter.isEmpty ? "No snippet contains that text."
                        : capturing ? "Copied text appears here and on your other devices. Passwords from password managers are skipped."
                        : "Clipboard history is off. Turn it on in Settings.")
                }
                ForEach(model.shownClips) { clip in
                    let words = Format.oneLine(clip.text("text"))
                    Row(selected: model.selected == clip.id, name: "Copy \(words.prefix(80))", action: { workspace.copy(clip.text("text")) }) {
                        TwoLines(title: words, detail: [clip.text("source"), Format.ago(clip.updatedAt, now: model.now)].filter { !$0.isEmpty }.joined(separator: " · "))
                    } extra: {
                        IconButton(clip.pinned ? "pin.fill" : "pin", clip.pinned ? "Unpin snippet" : "Pin snippet") { model.togglePin(clip) }
                        ConfirmButton(model: model, id: clip.id, symbol: "eye.slash", name: "Redact on every device", question: "Redact?") { workspace.redact(clip) }
                    }
                }
            }
        }
    }

    private var files: some View {
        VStack(spacing: 8) {
            HStack {
                Text(workspace.transfer.isEmpty ? "Drop files here. Up to 10 MB each, kept for 24 hours." : workspace.transfer)
                    .font(.body13).foregroundStyle(Ink.dim).lineLimit(1)
                Spacer()
                PanelButton("Add files") { model.pickFiles() }.disabled(!workspace.online || !workspace.transfer.isEmpty)
            }
            Rows(selected: model.selected) {
                if workspace.files.isEmpty {
                    EmptyNote(workspace.filesKnown ? "The shelf is empty. Add a file here, or send one from your phone with Phone Drop." : "Files load once the server is reachable.")
                }
                ForEach(workspace.files) { file in
                    let here = workspace.saved[file.id] != nil
                    Row(selected: model.selected == file.id, name: (here ? "Open " : "Save ") + file.name, action: { workspace.open(file) }) {
                        TwoLines(title: file.name, detail: "\(Format.bytes(Double(file.sizeBytes))) · expires in \(Format.until(file.expiresAt - model.now))")
                    } extra: {
                        PanelButton(here ? "Open" : "Save") { workspace.open(file) }
                        ConfirmButton(model: model, id: file.id, symbol: "trash", name: "Delete file", question: "Delete?") { workspace.delete(file) }
                    }
                }
            }
        }
    }
}

private struct PhoneDrop: View {
    @ObservedObject var model: PanelModel

    private var workspace: Workspace { model.workspace }

    var body: some View {
        let live = workspace.dropLive(at: model.now)
        VStack(spacing: 10) {
            Spacer()
            if live, let drop = workspace.drop {
                QRCode(text: drop.url)
                Text("Scan with your phone's camera").font(.body13).foregroundStyle(Ink.text)
                Text("Expires in \(Format.clock(Int((drop.until - model.now) / 1000))) · \(workspace.received.count) of \(drop.uses) \(drop.uses == 1 ? "file" : "files")")
                    .font(.body13).foregroundStyle(Ink.dim).monospacedDigit()
            } else if !workspace.dropError.isEmpty {
                Text(workspace.dropError).font(.body13).foregroundStyle(Ink.alert).multilineTextAlignment(.center)
            } else if workspace.received.isEmpty {
                Text(workspace.drop == nil ? "Send files from a phone on your private network. No app needed." : "That link has expired.")
                    .font(.body13).foregroundStyle(Ink.text).multilineTextAlignment(.center)
            }
            ForEach(workspace.received.prefix(4)) { file in
                Row(name: "Save \(file.name)", action: { workspace.open(file) }) {
                    Image(systemName: "checkmark.circle.fill")
                    Text("Received \(file.name)").font(.body13).lineLimit(1).truncationMode(.middle)
                } extra: {
                    PanelButton(workspace.saved[file.id] == nil ? "Save" : "Open") { workspace.open(file) }
                }
            }
            if live, let drop = workspace.drop {
                HStack(spacing: 8) {
                    PanelButton("Copy link") { workspace.copy(drop.url, secret: true) }
                    PanelButton("Create new link") { workspace.createDrop(uses: model.dropUses) }.disabled(workspace.dropBusy)
                }
            } else {
                Segments(options: [1, 5, 10].map { (value: $0, label: $0 == 1 ? "1 file" : "\($0) files") }, chosen: model.dropUses) { model.dropUses = $0 }
                PanelButton(workspace.dropBusy ? "Creating link…" : "Drop from phone", primary: true) { workspace.createDrop(uses: model.dropUses) }
                    .disabled(!workspace.online || workspace.dropBusy)
                Text("10 MB per file. The link lasts 5 minutes.").font(.small11).foregroundStyle(Ink.dim)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}

/// Black on white with the four-module margin that cameras need.
private struct QRCode: View {
    let text: String

    private var image: NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let code = filter.outputImage else { return nil }
        let representation = NSCIImageRep(ciImage: code)
        let image = NSImage(size: representation.size)
        image.addRepresentation(representation)
        return image
    }

    var body: some View {
        if let image {
            Image(nsImage: image).interpolation(.none).resizable().scaledToFit()
                .padding(20)
                .frame(width: 210, height: 210)
                .background(Color.white)
                .accessibilityLabel("QR code for the upload link")
        }
    }
}
