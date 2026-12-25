import PanelCore
import SwiftUI

struct MusicPage: View {
    @ObservedObject var model: PanelModel
    @AppStorage("panel.onlineLyrics") private var onlineLyrics = false
    @State private var dragged: Double?

    private var media: MediaService { model.media }

    var body: some View {
        let track = media.track
        if track.title.isEmpty {
            VStack(spacing: 6) {
                Text("Nothing playing").font(.system(size: 16, weight: .semibold)).foregroundStyle(Ink.text)
                Text("Play something here or on your other machines.").font(.body13).foregroundStyle(Ink.dim)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 12) {
                HStack(spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8).fill(Ink.track)
                        if let art = media.artwork, !media.remoteActive { Image(nsImage: art).resizable().scaledToFill() }
                        else { Image(systemName: "music.note").font(.system(size: 28)).foregroundStyle(Ink.dim) }
                    }
                    .frame(width: 96, height: 96)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title).font(.system(size: 17, weight: .semibold)).foregroundStyle(Ink.text).lineLimit(2)
                        if !track.artist.isEmpty { Text(track.artist).font(.body13).foregroundStyle(Ink.text).lineLimit(1) }
                        if !track.album.isEmpty { Text(track.album).font(.body13).foregroundStyle(Ink.dim).lineLimit(1) }
                        Text("On \(track.source)").font(.small11).foregroundStyle(Ink.dim)
                    }
                    Spacer(minLength: 0)
                }
                position(track)
                if media.controllable {
                    HStack(spacing: 10) {
                        IconButton("backward.fill", "Previous track") { media.previous() }
                        Button { media.playPause() } label: {
                            Label(track.playing ? "Pause" : "Play", systemImage: track.playing ? "pause.fill" : "play.fill").frame(width: 72)
                        }
                        .buttonStyle(PanelButtonStyle(primary: true))
                        IconButton("forward.fill", "Next track") { media.next() }
                    }
                }
                Rule()
                lyrics
            }
        }
    }

    private func position(_ track: MediaService.Track) -> some View {
        let length = Double(track.durationMs)
        let at = min(dragged ?? Double(media.positionMs), max(length, 1))
        return HStack(spacing: 8) {
            Text(Format.clock(Int((dragged ?? Double(media.positionMs)) / 1000))).frame(minWidth: 36, alignment: .leading)
            if media.canSeek {
                Slider(value: Binding(get: { at }, set: { dragged = $0 }), in: 0...max(length, 1)) { editing in
                    if !editing, let target = dragged { media.seek(toMs: Int64(target)); dragged = nil }
                }
                .controlSize(.mini)
                .tint(Ink.text)
                .accessibilityLabel("Track position")
            } else {
                ProgressLine(value: length > 0 ? at / length : 0)
            }
            Text(length > 0 ? Format.clock(Int(length / 1000)) : "Live").frame(minWidth: 36, alignment: .trailing)
        }
        .font(.small11)
        .monospacedDigit()
        .foregroundStyle(Ink.text)
    }

    @ViewBuilder private var lyrics: some View {
        if !media.lyrics.isEmpty {
            // Five fixed lines with the sung one in the middle, so nothing jumps.
            let current = Lyrics.index(in: media.lyrics, at: media.positionMs + 150) ?? -1
            VStack(spacing: 6) {
                ForEach(-2..<3) { offset in
                    let at = current + offset
                    let words = media.lyrics.indices.contains(at) ? media.lyrics[at].text : " "
                    Text(words.isEmpty ? "♪" : words)
                        .font(.system(size: offset == 0 ? 16 : 13, weight: offset == 0 ? .semibold : .regular))
                        .foregroundStyle(offset == 0 ? Ink.text : Ink.dim)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .frame(maxWidth: .infinity)
                        .frame(height: 24)
                        .accessibilityHidden(offset != 0)
                }
                Spacer(minLength: 0)
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                EmptyNote(media.instrumental ? "Instrumental track."
                    : onlineLyrics ? "No synced lyrics for this track."
                    : "Synced lyrics are looked up on lrclib.net, which receives the track title and artist.")
                if !onlineLyrics { PanelButton("Turn on lyrics lookup") { onlineLyrics = true; media.findLyrics() } }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
