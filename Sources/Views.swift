import SwiftUI
import AVKit

struct SongMenu: View {
    @EnvironmentObject var player: Player
    let song: Song
    var body: some View {
        Button("Play Next", systemImage: "text.insert") { player.queue.insert(song, at: 0) }
        Button("Add to Queue", systemImage: "text.append") { player.queue.append(song) }
        Button(player.liked.contains(song.id) ? "Unfavorite" : "Favorite", systemImage: "heart") {
            if player.liked.remove(song.id) == nil { player.liked.insert(song.id) }
        }
        Menu("Add to Playlist", systemImage: "music.note.list") {
            ForEach(player.playlists.keys.sorted(), id: \.self) { name in Button(name) { player.playlists[name, default: []].append(song.id) } }
            Button("New Playlist", systemImage: "plus") { player.playlists["Playlist \(player.playlists.count + 1)"] = [song.id] }
        }
    }
}

struct SongGrid: View {
    @EnvironmentObject var player: Player
    let songs: [Song]
    var body: some View {
        ScrollView {
            if songs.isEmpty {
                ContentUnavailableView("Nothing Here Yet", systemImage: "music.note", description: Text("Tap + to add songs from Files."))
            } else {
                HStack {
                    Button { player.shuffle = false; player.play(songs[0], in: songs) } label: { Label("Play", systemImage: "play.fill").frame(maxWidth: .infinity) }
                    Button { player.shuffle = true; player.play(songs.randomElement()!, in: songs) } label: { Label("Shuffle", systemImage: "shuffle").frame(maxWidth: .infinity) }
                }
                .buttonStyle(.glass).controlSize(.large).padding(.horizontal)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 14)], spacing: 18) {
                    ForEach(songs) { song in
                        Button { player.play(song, in: songs) } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Cover(art: song.art, radius: 20)
                                Text(song.title).font(.footnote.weight(.semibold)).lineLimit(1)
                                Text(song.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        .buttonStyle(.plain)
                        .contextMenu { SongMenu(song: song) }
                    }
                }.padding()
            }
        }
    }
}

struct Groups: View {
    @EnvironmentObject var player: Player
    let key: KeyPath<Song, String>
    var body: some View {
        let groups = Dictionary(grouping: player.songs) { $0[keyPath: key] }
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 16)], spacing: 20) {
                ForEach(groups.keys.sorted(), id: \.self) { name in
                    NavigationLink {
                        SongGrid(songs: groups[name] ?? []).navigationTitle(name).softEdges().background { Aura(colors: groups[name]?.first?.colors ?? [.brown, .indigo, .black, .gray]).ignoresSafeArea() }
                    } label: {
                        VStack(alignment: .leading) {
                            Cover(art: groups[name]?.first?.art, radius: 26)
                            Text(name).font(.subheadline.weight(.semibold)).lineLimit(1)
                        }
                    }.buttonStyle(.plain)
                }
            }.padding()
        }
    }
}

struct LibraryList: View {
    @EnvironmentObject var player: Player
    var body: some View {
        List {
            NavigationLink { Groups(key: \.artist).navigationTitle("Artists").softEdges() } label: { Label("Artists", systemImage: "music.mic") }
            NavigationLink { Groups(key: \.genre).navigationTitle("Genres").softEdges() } label: { Label("Genres", systemImage: "guitars") }
            NavigationLink { SongGrid(songs: player.songs.filter { player.liked.contains($0.id) }).navigationTitle("Favorites").softEdges() } label: { Label("Favorites", systemImage: "heart") }
            Section("Playlists") {
                ForEach(player.playlists.keys.sorted(), id: \.self) { name in
                    NavigationLink(name) {
                        SongGrid(songs: (player.playlists[name] ?? []).compactMap { id in player.songs.first { $0.id == id } }).navigationTitle(name).softEdges()
                    }
                    .swipeActions { Button("Delete", role: .destructive) { player.playlists[name] = nil } }
                }
            }
        }
        .scrollContentBackground(.hidden)
    }
}

struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView { let v = AVRoutePickerView(); v.tintColor = .white; return v }
    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
}

struct NowPlaying: View {
    @EnvironmentObject var player: Player
    @Environment(\.dismiss) var dismiss
    @State var panel = 0

    var body: some View {
        let song = player.current
        VStack(spacing: 18) {
            Button { dismiss() } label: { Capsule().fill(.white.opacity(0.4)).frame(width: 44, height: 5).padding(10) }
            Group {
                if panel == 1, let song { Lyrics(song: song, clock: player.clock).id(song.id) }
                else if panel == 2 { UpNext() }
                else if panel == 3 { EqualizerView() }
                else {
                    Sleeve(art: song?.art, playing: player.playing)
                }
            }.frame(maxHeight: .infinity)
            HStack {
                VStack(alignment: .leading) {
                    Text(song?.title ?? "").font(.system(.title, design: .serif).italic()).lineLimit(1)
                    Text(song?.artist ?? "").foregroundStyle(.secondary).lineLimit(1)
                    if let quality = song?.quality {
                        Label(quality, systemImage: "waveform").font(.caption2.weight(.medium)).foregroundStyle(.secondary)
                            .padding(.horizontal, 7).padding(.vertical, 3).background(.white.opacity(0.1), in: .capsule)
                    }
                }
                Spacer()
                if let song {
                    let loved = player.liked.contains(song.id)
                    Button { if loved { _ = player.liked.remove(song.id) } else { _ = player.liked.insert(song.id) } } label: {
                        Image(systemName: loved ? "heart.fill" : "heart").foregroundStyle(.white).frame(width: 24, height: 24)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .buttonStyle(.glass).sensoryFeedback(.selection, trigger: loved)
                    Menu { SongMenu(song: song) } label: { Image(systemName: "ellipsis").frame(width: 24, height: 24) }.buttonStyle(.glass)
                }
            }
            Scrubber(clock: player.clock)
            GlassEffectContainer(spacing: 20) {
                HStack(spacing: 22) {
                    Button { player.previous() } label: { Image(systemName: "backward.fill").font(.title2).frame(width: 40, height: 40) }
                    Button { player.toggle() } label: { Image(systemName: player.playing ? "pause.fill" : "play.fill").font(.largeTitle).frame(width: 62, height: 62).contentTransition(.symbolEffect(.replace)) }
                    Button { player.next() } label: { Image(systemName: "forward.fill").font(.title2).frame(width: 40, height: 40) }
                }.buttonStyle(.glass).buttonBorderShape(.circle)
            }
            HStack {
                toggle("shuffle", player.shuffle) { player.shuffle.toggle() }
                toggle(player.repeatMode == 2 ? "repeat.1" : "repeat", player.repeatMode > 0) { player.repeatMode = (player.repeatMode + 1) % 3 }
                toggle("waveform.path", player.autoMix) { player.autoMix.toggle() }
                Menu {
                    ForEach([15, 30, 60], id: \.self) { m in Button("\(m) minutes") { player.sleepAt = Date().addingTimeInterval(Double(m) * 60) } }
                    Button("Off") { player.sleepAt = nil }
                } label: { Image(systemName: player.sleepAt == nil ? "moon" : "moon.fill").frame(maxWidth: .infinity) }
                RoutePicker().frame(width: 36, height: 36).frame(maxWidth: .infinity)
            }
            HStack {
                toggle("quote.bubble", panel == 1) { panel = panel == 1 ? 0 : 1 }
                toggle("list.bullet", panel == 2) { panel = panel == 2 ? 0 : 2 }
                toggle("slider.vertical.3", panel == 3) { panel = panel == 3 ? 0 : 3 }
            }
            .padding(.vertical, 12)
            .glassEffect(.regular.interactive(), in: .capsule)
        }
        .padding(.horizontal, 28)
        .foregroundStyle(.white)
        .background { Aura(colors: song?.colors ?? [.brown, .indigo, .black, .gray]).ignoresSafeArea() }
        .animation(.smooth, value: panel)
    }

    private func toggle(_ icon: String, _ on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).opacity(on ? 1 : 0.4).frame(maxWidth: .infinity, minHeight: 24) }
            .sensoryFeedback(.selection, trigger: on)
    }
}

// The cover as a record sleeve: the vinyl slides out and turns while music plays.
struct Sleeve: View {
    let art: UIImage?
    let playing: Bool
    @State private var turn = 0.0
    var body: some View {
        GeometryReader { g in
            let side = min(g.size.width * 0.82, g.size.height * 0.95)
            ZStack {
                ZStack {
                    Circle().fill(Color(white: 0.04))
                    ForEach(1..<5) { i in Circle().strokeBorder(.white.opacity(0.07)).padding(side * 0.05 * CGFloat(i)) }
                    Cover(art: art, radius: side).padding(side * 0.31)
                    Circle().fill(.black).frame(width: 8, height: 8)
                }
                .rotationEffect(.degrees(turn))
                .frame(width: side * 0.94, height: side * 0.94)
                .offset(x: playing ? side * 0.19 : 0)
                Cover(art: art, radius: 26).frame(width: side, height: side)
                    .offset(x: playing ? -side * 0.08 : 0)
                    .shadow(color: .black.opacity(0.4), radius: 14, x: 6)
            }
            .frame(width: g.size.width, height: g.size.height)
            .animation(.spring(duration: 0.8, bounce: 0.2), value: playing)
        }
        .onAppear { spin() }
        .onChange(of: playing) { spin() }
    }
    private func spin() {
        if playing { withAnimation(.linear(duration: 7).repeatForever(autoreverses: false)) { turn += 360 } }
        else { withAnimation(.easeOut(duration: 0.8)) { turn += 20 } }
    }
}
