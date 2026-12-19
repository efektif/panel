import SwiftUI

struct PlaceholderPage: View {
    let title: String
    var body: some View {
        VStack(spacing: 8) {
            Spacer()
            Image(systemName: "square.dashed")
                .font(.system(size: 22))
                .foregroundStyle(.white.opacity(0.4))
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white.opacity(0.7))
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}

struct NowPlayingPage: View { @ObservedObject var model: PanelModel; var body: some View { PlaceholderPage(title: "Now Playing") } }
struct TodayPage: View { @ObservedObject var model: PanelModel; var body: some View { PlaceholderPage(title: "Today") } }
struct TasksPage: View { @ObservedObject var model: PanelModel; var body: some View { PlaceholderPage(title: "Tasks") } }
struct NotesPage: View { @ObservedObject var model: PanelModel; var body: some View { PlaceholderPage(title: "Notes") } }
struct FocusPage: View { @ObservedObject var model: PanelModel; var body: some View { PlaceholderPage(title: "Focus") } }
struct UsagePage: View { @ObservedObject var model: PanelModel; var body: some View { PlaceholderPage(title: "Usage") } }
struct SystemPage: View { @ObservedObject var model: PanelModel; var body: some View { PlaceholderPage(title: "System") } }
struct ServerPage: View { @ObservedObject var model: PanelModel; var body: some View { PlaceholderPage(title: "Server") } }
struct ShelfPage: View { @ObservedObject var model: PanelModel; var body: some View { PlaceholderPage(title: "Shelf") } }
struct SettingsPage: View { @ObservedObject var model: PanelModel; var body: some View { PlaceholderPage(title: "Settings") } }
