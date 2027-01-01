import AVFoundation
import SwiftUI

// What we remember about each file, so it is only read once.
private struct Entry: Codable {
    var stamp: Double
    var title, artist, album, genre: String
    var quality: String?
    var colors: [Double]?
}

private let memory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("library")
private var indexFile: URL { memory.appendingPathComponent("index.json") }
private func artFile(_ id: String) -> URL { memory.appendingPathComponent(id + ".art.jpg") }

extension Player {
    @MainActor func reload() async {
        try? FileManager.default.createDirectory(at: memory, withIntermediateDirectories: true)
        var index = (try? Data(contentsOf: indexFile)).flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
        let types = ["mp3", "m4a", "aac", "wav", "flac", "aiff"]
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
            .filter { types.contains($0.pathExtension.lowercased()) }
        func stamp(_ url: URL) -> Double {
            (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate?.timeIntervalSince1970) ?? 0
        }
        func sorted(_ list: [Song]) -> [Song] { list.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending } }
        func remembered(_ url: URL) -> Song? {
            let id = url.lastPathComponent
            guard let e = index[id], e.stamp == stamp(url) else { return nil }
            var s = Song(id: id, url: url, title: e.title)
            s.artist = e.artist; s.album = e.album; s.genre = e.genre; s.quality = e.quality
            if let c = e.colors, c.count == 12 {
                s.art = UIImage(contentsOfFile: artFile(id).path)
                s.colors = (0..<4).map { Color(red: c[$0 * 3], green: c[$0 * 3 + 1], blue: c[$0 * 3 + 2]) }
            }
            return s
        }
        var found = files.compactMap(remembered)
        songs = sorted(found)                    // what we already know appears at once
        let known = Set(found.map(\.id))
        for url in files where !known.contains(url.lastPathComponent) {
            let song = await read(url)
            var colors: [Double]?
            if let art = song.art, let jpeg = art.jpegData(compressionQuality: 0.85) {
                try? jpeg.write(to: artFile(song.id))
                colors = song.colors.flatMap { c -> [Double] in
                    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                    UIColor(c).getRed(&r, green: &g, blue: &b, alpha: &a)
                    return [Double(r), Double(g), Double(b)]
                }
            }
            index[song.id] = Entry(stamp: stamp(url), title: song.title, artist: song.artist, album: song.album,
                                   genre: song.genre, quality: song.quality, colors: colors)
            found.append(song)
        }
        if found.count != known.count { songs = sorted(found) }
        try? JSONEncoder().encode(index).write(to: indexFile)
    }
}

extension View {
    // Content dissolves at the edges, so no scrolling area ends in a straight line.
    func melt(horizontal: Bool = false) -> some View {
        mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.09),
                                    .init(color: .black, location: 0.88), .init(color: .clear, location: 1)],
                            startPoint: horizontal ? .leading : .top, endPoint: horizontal ? .trailing : .bottom))
    }
    // The same for full pages: a blurred fade under the floating title, no header bar.
    func softEdges() -> some View {
        scrollEdgeEffectStyle(.soft, for: .all).toolbarBackgroundVisibility(.hidden, for: .navigationBar)
    }
}
