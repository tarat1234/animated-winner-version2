import SwiftUI
import UniformTypeIdentifiers

let ivory = Color(red: 0.93, green: 0.90, blue: 0.85)

@main struct MusicamenteApp: App {
    @StateObject private var player = Player()
    var body: some Scene {
        WindowGroup { Root().environmentObject(player).preferredColorScheme(.dark).tint(ivory).fontDesign(.rounded) }
    }
}

struct Cover: View {
    let art: UIImage?
    var radius: CGFloat = 16
    var body: some View {
        Color.white.opacity(0.07).aspectRatio(1, contentMode: .fit)
            .overlay {
                if let art { Image(uiImage: art).resizable().scaledToFill() }
                else { Image(systemName: "music.note").foregroundStyle(.secondary) }
            }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(.white.opacity(0.14)))
    }
}

struct Root: View {
    @EnvironmentObject var player: Player
    @State private var full = false
    @State private var query = ""
    @Namespace private var space

    var body: some View {
        TabView {
            Tab("Songs", systemImage: "music.note") { page("Songs") { SongGrid(songs: player.songs) } }
            Tab("Albums", systemImage: "square.stack") { page("Albums") { Groups(key: \.album) } }
            Tab("Library", systemImage: "books.vertical") { page("Library") { LibraryList() } }
            Tab(role: .search) {
                page("Search") {
                    SongGrid(songs: player.songs.filter { query.isEmpty || "\($0.title) \($0.artist) \($0.album)".localizedCaseInsensitiveContains(query) })
                }.searchable(text: $query)
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .tabViewBottomAccessory { mini }
        .fullScreenCover(isPresented: $full) {
            NowPlaying().environmentObject(player).navigationTransition(.zoom(sourceID: "now", in: space))
        }
        .alert("Can't play", isPresented: Binding(get: { player.problem != nil }, set: { if !$0 { player.problem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(player.problem ?? "") }
        .task { await player.reload() }
    }

    private func page<V: View>(_ title: String, @ViewBuilder content: () -> V) -> some View {
        NavigationStack {
            content()
                .background { Aura(colors: player.current?.colors ?? [.brown, .indigo, .black, .gray]).ignoresSafeArea() }
                .navigationTitle(title)
                .toolbarTitleDisplayMode(.inlineLarge)
                .softEdges()
                .toolbar { ImportButton() }
        }
    }

    private var mini: some View {
        HStack(spacing: 12) {
            Cover(art: player.current?.art, radius: 8).frame(width: 30, height: 30)
            Text(player.current?.title ?? "Not Playing").lineLimit(1)
            Spacer()
            Button { player.toggle() } label: { Image(systemName: player.playing ? "pause.fill" : "play.fill") }
            Button { player.next() } label: { Image(systemName: "forward.fill") }
        }
        .padding(.horizontal, 16)
        .contentShape(Rectangle())
        .onTapGesture { if player.current != nil { full = true } }
        .matchedTransitionSource(id: "now", in: space)
    }
}

struct ImportButton: View {
    @EnvironmentObject var player: Player
    @State private var importing = false
    var body: some View {
        Button("Add songs", systemImage: "plus") { importing = true }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.audio] + ["flac", "wav"].compactMap { UTType(filenameExtension: $0) }, allowsMultipleSelection: true) { r in
                if case .success(let urls) = r { Task { await player.add(urls) } }
            }
    }
}
