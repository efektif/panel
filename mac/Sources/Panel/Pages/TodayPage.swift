import PanelCore
import SwiftUI

struct TodayPage: View {
    @ObservedObject var model: PanelModel
    @ObservedObject private var calendar = CalendarService.shared

    private var workspace: Workspace { model.workspace }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text(Date(timeIntervalSince1970: Double(model.now) / 1000).formatted(.dateTime.weekday(.wide).day().month(.wide)))
                        .font(.system(size: 17, weight: .semibold)).foregroundStyle(Ink.text).accessibilityAddTraits(.isHeader)
                    Spacer()
                    if let next = model.nextPrayer {
                        Text("\(next.label) in \(Format.until(next.at - model.now))").font(.body13).foregroundStyle(Ink.text).monospacedDigit()
                    }
                }
                prayers
                Rule()
                CaptureBar(model: model)
                ForEach(model.alerts.prefix(2)) { alert in
                    Row(name: "\(alert.title). Open Server", action: { model.page = .server }) {
                        Image(systemName: "exclamationmark.circle").foregroundStyle(Ink.level(alert.level))
                        TwoLines(title: alert.title, detail: Format.oneLine(alert.body))
                    }
                }
                focus
                music
                tasks
                events
                if model.sync.serverStateAt != nil { server }
            }
        }
        .onAppear { calendar.load() }
    }

    @ViewBuilder private var prayers: some View {
        if let prayer = workspace.prayer {
            HStack(spacing: 0) {
                ForEach(prayer.five, id: \.name) { time in
                    let isNext = time == model.nextPrayer
                    VStack(alignment: .leading, spacing: 1) {
                        Text(time.label).font(.system(size: 11, weight: isNext ? .semibold : .regular)).foregroundStyle(isNext ? Ink.text : Ink.dim)
                        Text(prayer.clock(time)).font(isNext ? .strong13 : .body13).monospacedDigit()
                            .foregroundStyle(isNext || time.at > model.now ? Ink.text : Ink.dim)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }
            }
            if model.nextPrayer == nil { EmptyNote("These times have passed. New ones load once the server is reachable.") }
        } else if workspace.prayerKnown {
            PanelButton("Set prayer location") { model.page = .settings; model.wantsField = .city }
        }
    }

    private var focus: some View {
        let state = workspace.timer.state
        return Row(name: "Open Focus", action: { model.page = .focus }) {
            Image(systemName: "timer").frame(width: 18)
            Text(state.active ? state.mode.label : "Focus")
            if state.active { Text(Format.clock(workspace.focusSeconds) + (state.running ? "" : " paused")).fontWeight(.semibold).monospacedDigit() }
            Text("\(state.sessionsToday) of \(state.dailyGoal) today").foregroundStyle(Ink.dim)
        } extra: {
            PanelButton(state.running ? "Pause" : state.active ? "Resume" : "Start focus") { model.startOrPause() }
        }
        .font(.body13)
    }

    @ViewBuilder private var music: some View {
        let track = model.media.track
        if !track.title.isEmpty {
            Row(name: "Open Music", action: { model.page = .music }) {
                Image(systemName: "music.note").frame(width: 18)
                Text(track.title).lineLimit(1)
                Spacer(minLength: 8)
                Text(track.artist).foregroundStyle(Ink.dim).lineLimit(1)
            } extra: {
                if model.media.controllable { IconButton(track.playing ? "pause.fill" : "play.fill", track.playing ? "Pause" : "Play") { model.media.playPause() } }
            }
            .font(.body13)
        }
    }

    @ViewBuilder private var tasks: some View {
        let open = model.sync.tasks.filter { !$0.flag("done") }
        ForEach(open.prefix(3)) { task in
            Row(name: "Complete \(task.text("title"))", action: { model.toggleDone(task) }) { TaskLabel(task: task, now: model.now, sync: model.sync) }
        }
        PanelButton(open.count > 3 ? "Show all \(open.count) tasks" : "Tasks and notes") {
            model.page = .tasks
            model.tasksSection = .tasks
        }
    }

    @ViewBuilder private var events: some View {
        if !calendar.events.isEmpty {
            SectionTitle("Calendar").padding(.top, 4)
            ForEach(calendar.events) { event in
                Figure(label: event.title, value: event.allDay ? "All day" : "\(event.start.formatted(date: .omitted, time: .shortened)) to \(event.end.formatted(date: .omitted, time: .shortened))")
            }
        } else if calendar.canAsk {
            PanelButton("Show calendar events") { calendar.ask() }
        }
    }

    private var server: some View {
        let online = model.sync.link == .online
        let down = model.sync.services.filter(\.down)
        let muted = down.allSatisfy { model.sync.snoozes.mutes($0.rule, at: model.now) }
        return Row(name: "Open Server", action: { model.page = .server }) {
            Text(model.sync.serverState["hostname"] as? String ?? "Server").lineLimit(1)
            Spacer()
            if !online { Text(model.sync.link == .offline ? "Offline" : "Not connected").foregroundStyle(Ink.dim) }
            else if !down.isEmpty { Text(ServiceHealth.downLabel(down)).fontWeight(.semibold).foregroundStyle(muted ? Ink.text : Ink.alert).lineLimit(1) }
            ForEach(online ? [("CPU", "cpuPercent"), ("Mem", "memPercent"), ("Disk", "diskPercent")] : [], id: \.0) { label, key in
                let value = (model.sync.serverState[key] as? NSNumber)?.doubleValue ?? 0
                Text("\(label) \(Int(value.rounded()))%").foregroundStyle(value >= 85 ? Ink.level(value) : Ink.dim).monospacedDigit()
            }
        }
        .font(.body13)
    }
}
