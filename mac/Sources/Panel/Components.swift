import PanelCore
import SwiftUI

/// One ink on a dark surface. Color is kept for what needs attention.
enum Ink {
    static let text = Color.white
    static let dim = Color.white.opacity(0.72)
    static let line = Color.white.opacity(0.16)
    static let track = Color.white.opacity(0.2)
    static let hover = Color.white.opacity(0.1)
    static let chosen = Color.white.opacity(0.18)
    static let warn = Color(red: 1, green: 0.78, blue: 0.35)
    static let alert = Color(red: 1, green: 0.5, blue: 0.47)

    static func level(_ value: Double) -> Color { value >= 95 ? alert : value >= 85 ? warn : text }
    static func level(_ name: String) -> Color { name == "alert" ? alert : name == "warn" ? warn : dim }
}

extension Font {
    static let body13 = Font.system(size: 13)
    static let strong13 = Font.system(size: 13, weight: .semibold)
    static let small11 = Font.system(size: 11)
}

/// Every button is at least 28 points high, and square when it is only an icon.
struct PanelButtonStyle: ButtonStyle {
    var primary = false
    var iconOnly = false
    var tint = Ink.text

    func makeBody(configuration: Configuration) -> some View {
        Face(style: self, label: configuration.label, pressed: configuration.isPressed)
    }

    private struct Face<Label: View>: View {
        let style: PanelButtonStyle
        let label: Label
        let pressed: Bool
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            label
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(style.tint)
                .lineLimit(1)
                .padding(.horizontal, style.iconOnly ? 0 : 11)
                .frame(minWidth: 28, minHeight: 28)
                .background(RoundedRectangle(cornerRadius: 7).fill(style.primary ? Ink.chosen : hovering || pressed ? Ink.hover : .clear))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(style.iconOnly ? .clear : Ink.line, lineWidth: 1))
                .contentShape(Rectangle())
                .opacity(enabled ? (pressed ? 0.8 : 1) : 0.45)
                .onHover { hovering = $0 }
        }
    }
}

struct PanelButton: View {
    let title: String
    var primary = false
    let action: () -> Void

    init(_ title: String, primary: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.primary = primary
        self.action = action
    }

    var body: some View { Button(title, action: action).buttonStyle(PanelButtonStyle(primary: primary)) }
}

struct IconButton: View {
    let symbol: String
    let name: String
    let action: () -> Void

    init(_ symbol: String, _ name: String, action: @escaping () -> Void) {
        self.symbol = symbol
        self.name = name
        self.action = action
    }

    var body: some View {
        Button(action: action) { Image(systemName: symbol) }
            .buttonStyle(PanelButtonStyle(iconOnly: true))
            .help(name)
            .accessibilityLabel(name)
    }
}

/// For what cannot be undone: the first press turns into the question.
struct ConfirmButton: View {
    @ObservedObject var model: PanelModel
    let id: String
    var symbol: String?
    let name: String
    let question: String
    let action: () -> Void

    var body: some View {
        if model.armed == id {
            Button(question) { model.confirm(id, action) }.buttonStyle(PanelButtonStyle(tint: Ink.alert))
        } else if let symbol {
            IconButton(symbol, name) { model.confirm(id, action) }
        } else {
            PanelButton(name) { model.confirm(id, action) }
        }
    }
}

struct Segments<Value: Hashable>: View {
    let options: [(value: Value, label: String)]
    let chosen: Value
    let choose: (Value) -> Void

    var body: some View {
        HStack(spacing: 5) {
            ForEach(options, id: \.value) { option in
                PanelButton(option.label, primary: option.value == chosen) { choose(option.value) }
                    .accessibilityAddTraits(option.value == chosen ? .isSelected : [])
            }
        }
    }
}

extension Segments where Value: RawRepresentable & CaseIterable, Value.RawValue == String {
    init(_ chosen: Value, choose: @escaping (Value) -> Void) {
        self.init(options: Value.allCases.map { (value: $0, label: $0.rawValue) }, chosen: chosen, choose: choose)
    }
}

struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.system(size: 11, weight: .semibold)).foregroundStyle(Ink.dim).accessibilityAddTraits(.isHeader)
    }
}

struct Rule: View {
    var body: some View { Rectangle().fill(Ink.line).frame(height: 1).accessibilityHidden(true) }
}

/// Tells what goes here and how to start.
struct EmptyNote: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.body13).foregroundStyle(Ink.dim)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 8)
    }
}

/// A list row. The main area is one button; its extra actions sit beside it.
struct Row<Main: View, Extra: View>: View {
    var selected = false
    let name: String
    let action: () -> Void
    @ViewBuilder let main: () -> Main
    @ViewBuilder let extra: () -> Extra
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 4) {
            Button(action: action) {
                HStack(spacing: 8) { main() }
                    .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(name)
            extra()
        }
        .padding(.horizontal, 8)
        .background(RoundedRectangle(cornerRadius: 8).fill(selected || hovering ? Ink.hover : .clear))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(selected ? Ink.dim : .clear, lineWidth: 1))
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

extension Row where Extra == EmptyView {
    init(selected: Bool = false, name: String, action: @escaping () -> Void, @ViewBuilder main: @escaping () -> Main) {
        self.init(selected: selected, name: name, action: action, main: main, extra: { EmptyView() })
    }
}

/// Rows that follow the keyboard selection.
struct Rows<Content: View>: View {
    let selected: String?
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 2) { content() }
            }
            .onChange(of: selected) { _, id in
                if let id { reader.scrollTo(id) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

/// One line in, one task or note out. Return saves and stays for the next one.
struct CaptureBar: View {
    @ObservedObject var model: PanelModel
    var choosable = true
    @FocusState private var focused: Bool

    var body: some View {
        let task = model.capturing == "task"
        HStack(spacing: 6) {
            if choosable {
                Segments(options: [(value: "task", label: "Task"), (value: "note", label: "Note")], chosen: model.captureKind) { model.captureKind = $0 }
            }
            TextField(task ? "New task" : "New note", text: $model.captureText, prompt: prompt(!task ? "Add a note" : choosable ? "Add a task" : "Add a task, end with ! for high priority"))
                .textFieldStyle(FieldStyle()).focused($focused).onSubmit { model.saveCapture() }
            PanelButton("Save") { model.saveCapture() }
                .disabled(model.captureText.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityLabel(task ? "Save task" : "Save note")
        }
        .onAppear { moveFocus() }
        .onDisappear { model.captureFocused = false }
        .onChange(of: focused) { _, now in model.captureFocused = now }
        .onChange(of: model.wantsField) { moveFocus() }
    }

    private func moveFocus() {
        guard model.wantsField == .capture else { return }
        model.wantsField = nil
        // The field may only just be appearing.
        DispatchQueue.main.async { focused = true }
    }
}

/// Said of a new task or note only while the server cannot be reached.
struct Queued: View {
    let record: SyncRecord
    @ObservedObject var sync: SyncManager
    var body: some View {
        if sync.link != .online && sync.waiting.contains(record.id) {
            Text(Workspace.keptHere).font(.small11).foregroundStyle(Ink.dim)
        }
    }
}

/// How long to mute for.
struct MuteChoice: View {
    @ObservedObject var model: PanelModel
    let rule: String

    var body: some View {
        HStack(spacing: 6) {
            PanelButton("Mute for 30 minutes") { mute(1800) }.keyboardShortcut(.defaultAction)
            PanelButton("Mute for 2 hours") { mute(7200) }
            PanelButton("Cancel") { model.muting = nil }
        }
    }

    private func mute(_ seconds: Int) {
        model.workspace.mute(rule, seconds: seconds)
        model.muting = nil
    }
}

struct TwoLines: View {
    let title: String
    let detail: String
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.body13).foregroundStyle(Ink.text).lineLimit(1).truncationMode(.middle)
            Text(detail).font(.small11).foregroundStyle(Ink.dim).lineLimit(1)
        }
        .padding(.vertical, 5)
    }
}

struct Meter: View {
    let label: String
    let value: Double
    var detail = ""

    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Text(label).font(.body13).foregroundStyle(Ink.text)
                Spacer()
                if !detail.isEmpty { Text(detail).font(.small11).foregroundStyle(Ink.dim).monospacedDigit() }
                Text("\(Int(value.rounded()))%").font(.strong13).foregroundStyle(Ink.level(value)).monospacedDigit().frame(width: 44, alignment: .trailing)
            }
            GeometryReader { box in
                ZStack(alignment: .leading) {
                    Capsule().fill(Ink.track)
                    Capsule().fill(Ink.level(value)).frame(width: box.size.width * min(1, max(0, value / 100)))
                }
            }
            .frame(height: 4)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue("\(Int(value.rounded())) percent")
    }
}

/// A label with its value. Raised once the value itself is the problem.
struct Figure: View {
    let label: String
    let value: String
    var raised = false
    var body: some View {
        HStack {
            Text(label).font(.body13).foregroundStyle(Ink.dim).lineLimit(1)
            Spacer(minLength: 8)
            Text(value).font(raised ? .strong13 : .body13).foregroundStyle(raised ? Ink.warn : Ink.text).monospacedDigit().lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}

struct FieldStyle: TextFieldStyle {
    func _body(configuration: TextField<Self._Label>) -> some View {
        configuration.textFieldStyle(.plain).font(.body13).foregroundStyle(Ink.text).modifier(FieldBox())
    }
}

struct FieldBox: ViewModifier {
    @FocusState private var focused: Bool
    func body(content: Content) -> some View {
        content
            .focused($focused)
            .padding(.horizontal, 9)
            .frame(minHeight: 30)
            .background(RoundedRectangle(cornerRadius: 7).fill(Ink.hover))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(focused ? Ink.text : Ink.line, lineWidth: 1))
    }
}

/// Placeholder text at a readable contrast; the system's own is too faint here.
func prompt(_ text: String) -> Text { Text(text).foregroundStyle(Ink.dim) }

struct SwitchRow: View {
    let label: String
    var detail = ""
    @Binding var isOn: Bool
    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 1) {
                Text(label).font(.body13).foregroundStyle(Ink.text)
                if !detail.isEmpty { Text(detail).font(.small11).foregroundStyle(Ink.dim) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
        .controlSize(.small)
        .frame(minHeight: 32)
    }
}
