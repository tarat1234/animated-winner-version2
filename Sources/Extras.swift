import SwiftUI

struct Scrubber: View {
    @EnvironmentObject var player: Player
    @ObservedObject var clock: PlayClock
    @State var left = false
    private func stamp(_ s: Double) -> String { String(format: "%d:%02d", Int(s) / 60, Int(s) % 60) }
    var body: some View {
        VStack(spacing: 2) {
            Slider(value: Binding(get: { min(clock.time, player.duration) }, set: { player.seek($0) }), in: 0...player.duration)
            HStack {
                Text(stamp(clock.time))
                Spacer()
                Text(left ? "-" + stamp(max(0, player.duration - clock.time)) : stamp(player.duration)).onTapGesture { left.toggle() }
            }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
    }
}

struct UpNext: View {
    @EnvironmentObject var player: Player
    var body: some View {
        List {
            ForEach(Array(player.upNext.prefix(40))) { song in
                Button { player.queue.removeAll { $0 == song }; player.start(song, fade: player.autoMix ? 5 : 0) } label: {
                    HStack {
                        Cover(art: song.art, radius: 10).frame(width: 44, height: 44)
                        VStack(alignment: .leading) {
                            Text(song.title).lineLimit(1)
                            Text(song.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
                .listRowBackground(Color.clear)
                .contextMenu { SongMenu(song: song) }
            }
        }.listStyle(.plain).scrollContentBackground(.hidden).melt()
    }
}

struct EqualizerView: View {
    @EnvironmentObject var player: Player
    let presets: [(String, [Double])] = [
        ("Flat", [0, 0, 0, 0, 0, 0, 0, 0]), ("Bass Boost", [7, 5, 2, 0, 0, 0, 0, 0]), ("Deep", [9, 6, 1, -1, 0, 0, 0, 0]),
        ("Vocal", [-3, -2, 0, 3, 4, 2, 0, -1]), ("Acoustic", [4, 3, 1, 0, 2, 2, 3, 2]), ("Classical", [4, 3, 0, 0, 0, 0, 2, 3]),
        ("Jazz", [3, 2, 1, 2, -1, -1, 1, 3]), ("Rock", [5, 3, -1, -2, 0, 2, 4, 4]), ("Pop", [-1, 1, 3, 4, 2, 0, -1, -1]),
        ("Hip-Hop", [6, 5, 1, -1, -1, 1, 2, 3]), ("R&B", [5, 6, 2, -2, -1, 2, 2, 3]), ("Electronic", [5, 4, 0, -2, 1, 2, 4, 5]),
        ("Lo-Fi", [3, 3, 1, 0, -1, -4, -7, -10]), ("Chill", [3, 2, 0, -1, -1, -2, -3, -4]), ("Late Night", [-4, -2, 1, 2, 2, 1, -1, -3]),
        ("Loudness", [6, 4, 0, -1, 0, 1, 4, 5])]
    var body: some View {
        ScrollView {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack { ForEach(presets, id: \.0) { p in Button(p.0) { player.gains = p.1 }.buttonStyle(.glass) } }.padding(.horizontal, 24)
            }.melt(horizontal: true)
            ForEach(0..<8, id: \.self) { i in
                HStack {
                    Text(Player.bands[i] < 1000 ? "\(Int(Player.bands[i]))" : "\(Int(Player.bands[i] / 1000))k").font(.caption).frame(width: 34)
                    Slider(value: $player.gains[i], in: -12...12)
                }
            }
        }
        .contentMargins(.vertical, 24, for: .scrollContent)
        .melt()
    }
}

struct Lyrics: View {
    @EnvironmentObject var player: Player
    let song: Song
    @ObservedObject var clock: PlayClock
    @State var lines: [(at: Double, text: String)] = []
    @State var note = "Looking for lyrics…"

    private struct Hit: Decodable { let duration: Double?; let syncedLyrics: String?; let plainLyrics: String? }

    var body: some View {
        let active = lines.lastIndex { $0.at >= 0 && $0.at <= clock.time + 0.25 } ?? -1
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) {
                    if lines.isEmpty { Text(note).foregroundStyle(.secondary) }
                    ForEach(lines.indices, id: \.self) { i in
                        Text(lines[i].text).font(.title.weight(.bold))
                            .opacity(i == active || lines[i].at < 0 ? 1 : 0.3)
                                                        .id(i)
                            .onTapGesture { if lines[i].at >= 0 { player.seek(lines[i].at) } }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 40)
            }
            .melt()
            .onChange(of: active) { _, i in if i >= 0 { withAnimation(.smooth) { proxy.scrollTo(i, anchor: .center) } } }
        }
        .task { await load() }
    }

    private func load() async {
        var url = URLComponents(string: "https://lrclib.net/api/search")!
        url.queryItems = [URLQueryItem(name: "track_name", value: song.title), URLQueryItem(name: "artist_name", value: song.artist)]
        guard let (data, _) = try? await URLSession.shared.data(from: url.url!),
              let hits = try? JSONDecoder().decode([Hit].self, from: data) else { note = "No lyrics right now. Check your connection."; return }
        let length = player.duration
        let close = hits.filter { abs(($0.duration ?? 0) - length) < 4 }.sorted { abs(($0.duration ?? 0) - length) < abs(($1.duration ?? 0) - length) }
        if let synced = close.compactMap(\.syncedLyrics).first(where: { !$0.isEmpty }) {
            lines = synced.split(separator: "\n").compactMap { row in
                let parts = row.dropFirst().split(separator: "]", maxSplits: 1, omittingEmptySubsequences: false)
                let stamp = parts[0].split(separator: ":")
                guard parts.count == 2, stamp.count == 2, let m = Double(stamp[0]), let s = Double(stamp[1]) else { return nil }
                let words = parts[1].trimmingCharacters(in: .whitespaces)
                return (at: m * 60 + s, text: words.isEmpty ? "♪" : words)
            }
        } else if let plain = close.compactMap(\.plainLyrics).first {
            lines = plain.split(separator: "\n").map { (at: -1.0, text: String($0)) }
        }
        if lines.isEmpty { note = "No lyrics found." }
    }
}
