import SwiftUI
import AppKit

struct NowPlayingPage: View {
    @ObservedObject var model: PanelModel
    @ObservedObject var media = MediaService.shared
    @State private var scrubbing = false
    @State private var scrubValue: Double = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            PageHeader(title: "Now Playing", subtitle: media.source.isEmpty ? "system-wide" : media.source)
            if !media.available || (media.title.isEmpty && !media.playing) {
                VStack(spacing: 8) {
                    Spacer(minLength: 40)
                    Image(systemName: "music.note.list")
                        .font(.system(size: 26))
                        .foregroundStyle(.white.opacity(0.35))
                    Text(media.available ? "Nothing playing" : "MediaRemote unavailable")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.6))
                    Text("Spotify, YouTube in a browser, Music, Podcasts — whatever plays shows here.")
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.35))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 30)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            } else {
                VStack(spacing: 12) {
                    artwork
                    VStack(spacing: 3) {
                        Text(media.title)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                        Text(media.artist)
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.65))
                            .lineLimit(1)
                        if !media.album.isEmpty {
                            Text(media.album)
                                .font(.system(size: 10))
                                .foregroundStyle(.white.opacity(0.4))
                                .lineLimit(1)
                        }
                    }
                    scrubber
                    controls
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.bottom, 8)
    }

    private var artwork: some View {
        Group {
            if let img = media.artwork {
                Image(nsImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    LinearGradient(colors: [.gray.opacity(0.5), .black.opacity(0.8)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "music.note")
                        .font(.system(size: 34))
                        .foregroundStyle(.white.opacity(0.4))
                }
            }
        }
        .frame(width: 180, height: 180)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: .black.opacity(0.5), radius: 12, y: 4)
    }

    private var scrubber: some View {
        VStack(spacing: 3) {
            Slider(
                value: Binding(
                    get: { scrubbing ? scrubValue : media.elapsed },
                    set: { newValue in
                        scrubValue = newValue
                        if !scrubbing { media.elapsed = newValue }
                    }
                ),
                in: 0...max(media.duration, 1),
                onEditingChanged: { editing in
                    if editing {
                        scrubbing = true
                        scrubValue = media.elapsed
                    } else {
                        scrubbing = false
                        media.seek(to: scrubValue)
                    }
                }
            )
            .controlSize(.mini)
            .disabled(media.duration <= 0)
            HStack {
                Text(formatClock(Int(scrubbing ? scrubValue : media.elapsed)))
                Spacer()
                Text(media.duration > 0 ? formatClock(Int(media.duration)) : "--:--")
            }
            .font(.system(size: 10, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(.white.opacity(0.5))
        }
        .padding(.horizontal, 18)
    }

    private var controls: some View {
        HStack(spacing: 32) {
            Button { media.previous() } label: {
                Image(systemName: "backward.fill").font(.system(size: 17))
            }
            Button { media.playPause() } label: {
                Image(systemName: media.playing ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: 40))
            }
            Button { media.next() } label: {
                Image(systemName: "forward.fill").font(.system(size: 17))
            }
        }
        .foregroundStyle(.white)
        .buttonStyle(.plain)
    }
}
