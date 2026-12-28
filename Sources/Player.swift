import AVFoundation
import MediaPlayer
import SwiftUI

struct Song: Identifiable, Hashable {
    let id: String              // file name: stays valid across reinstalls
    let url: URL
    var title: String
    var artist = "Unknown Artist"
    var album = "Unknown Album"
    var genre = "Unknown Genre"
    var art: UIImage?
    var quality: String?          // set for lossless files
    var colors: [Color] = [.brown, .indigo, .black, .gray]
    static func == (a: Song, b: Song) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }
}

final class PlayClock: ObservableObject { @Published var time = 0.0 }

final class Deck {
    let node = AVAudioPlayerNode(), input = AVAudioMixerNode(), filter = AVAudioUnitEQ(numberOfBands: 1), pitch = AVAudioUnitTimePitch(), mixer = AVAudioMixerNode()
    var file: AVAudioFile?
    var gain: Float = 1
    var rate: Float = 1 { didSet { pitch.rate = rate } }
    private var offset = 0.0, held = 0.0
    var duration: Double { file.map { Double($0.length) / $0.processingFormat.sampleRate } ?? 0 }
    var position: Double {
        if let t = node.lastRenderTime, let p = node.playerTime(forNodeTime: t) { held = offset + max(0, Double(p.sampleTime) / p.sampleRate) }
        return held
    }
    func schedule(from seconds: Double) {
        node.stop()
        guard let file else { return }
        let rate = file.processingFormat.sampleRate
        let start = min(AVAudioFramePosition(max(0, seconds) * rate), max(0, file.length - 1))
        offset = Double(start) / rate; held = offset
        node.scheduleSegment(file, startingFrame: start, frameCount: AVAudioFrameCount(file.length - start), at: nil)
    }
    func bass(cut frequency: Float?) {
        let band = filter.bands[0]
        band.filterType = .highPass
        band.frequency = frequency ?? 20
        band.bypass = frequency == nil
    }
}

final class Player: ObservableObject {
    @Published var songs: [Song] = []
    @Published var current: Song?
    @Published var playing = false { didSet { if playing != oldValue { run(playing) } } }
    @Published var problem: String?
    @Published var queue: [Song] = []
    @Published var order: [Song] = []
    @Published var shuffle = false { didSet { reorder() } }
    @Published var repeatMode = 0
    @Published var autoMix = UserDefaults.standard.object(forKey: "mix") as? Bool ?? true { didSet { UserDefaults.standard.set(autoMix, forKey: "mix") } }
    @Published var liked = Set(UserDefaults.standard.stringArray(forKey: "liked") ?? []) { didSet { UserDefaults.standard.set(Array(liked), forKey: "liked") } }
    @Published var playlists = UserDefaults.standard.dictionary(forKey: "lists") as? [String: [String]] ?? [:] { didSet { UserDefaults.standard.set(playlists, forKey: "lists") } }
    @Published var gains = UserDefaults.standard.array(forKey: "eq") as? [Double] ?? Array(repeating: 0, count: 8) { didSet { applyEQ() } }
    @Published var sleepAt: Date?
    let clock = PlayClock()
    static let bands: [Float] = [60, 150, 400, 1000, 2400, 6000, 10000, 15000]

    private let engine = AVAudioEngine(), sum = AVAudioMixerNode(), eq = AVAudioUnitEQ(numberOfBands: 8)
    private let decks = [Deck(), Deck()]
    private var active = 0
    private var mix: (t: Double, length: Double, style: Int)?
    private var lastStyle = 0
    private var context: [Song] = []
    private var timer: Timer?
    private var ticks = 0
    private var deck: Deck { decks[active] }
    private var other: Deck { decks[1 - active] }
    var duration: Double { max(deck.duration, 1) }
    private let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]

    init() {
        for n in [sum, eq] as [AVAudioNode] { engine.attach(n) }
        for d in decks {
            for n in [d.node, d.input, d.pitch, d.filter, d.mixer] as [AVAudioNode] { engine.attach(n) }
            engine.connect(d.node, to: d.input, format: nil)
            engine.connect(d.input, to: d.pitch, format: nil)
            engine.connect(d.pitch, to: d.filter, format: nil)
            d.pitch.bypass = true
            engine.connect(d.filter, to: d.mixer, format: nil)
            engine.connect(d.mixer, to: sum, format: nil)
            d.bass(cut: nil)
        }
        engine.connect(sum, to: eq, format: nil)
        engine.connect(eq, to: engine.mainMixerNode, format: nil)
        applyEQ()
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        remote()
    }

    private func run(_ on: Bool) {
        timer?.invalidate(); timer = nil
        guard on else { return }
        let t = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in self?.tick() }
        t.tolerance = 0.01
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func applyEQ() {
        for (i, band) in eq.bands.enumerated() where i < gains.count {
            band.filterType = .parametric; band.frequency = Self.bands[i]; band.bandwidth = 1
            band.gain = Float(gains[i]); band.bypass = false
        }
        eq.bypass = gains.allSatisfy { $0 == 0 }      // flat means untouched audio
        eq.globalGain = Float(-max(0, gains.max() ?? 0) / 2)
        UserDefaults.standard.set(gains, forKey: "eq")
    }

    // MARK: playback
    func play(_ song: Song, in list: [Song]) { context = list; reorder(keeping: song); start(song, fade: autoMix && playing ? 6 : 0) }

    private func reorder(keeping first: Song? = nil) {
        guard shuffle else { order = context; return }
        let head = first ?? current
        order = (head.map { [$0] } ?? []) + context.filter { $0 != head }.shuffled()
    }

    var upNext: [Song] {
        guard let current else { return queue }
        let i = order.firstIndex(of: current) ?? -1
        var rest = Array(order.dropFirst(i + 1))
        if repeatMode == 1 { rest += order.prefix(max(0, i)) }
        return queue + rest
    }

    func start(_ song: Song, fade: Double) {
        guard let file = try? AVAudioFile(forReading: song.url), file.length > 0, file.processingFormat.channelCount <= 2 else {
            problem = "\(song.title) is in a format this app can't play yet."; return }
        try? AVAudioSession.sharedInstance().setActive(true)
        guard startEngine() else { return }
        let blend = fade > 0 && playing && mix == nil
        if blend { active = 1 - active } else { finishMix(); other.node.stop(); deck.node.stop() }
        let d = deck
        d.file = file
        engine.connect(d.node, to: d.input, format: file.processingFormat)
        // line the two songs up beat for beat when their tempos are close enough
        let into = Analyzer.grid(song)
        var begin = 0.0, delay = 0.0, length = fade
        d.rate = 1
        d.gain = Float(into?.gain ?? 1)
        if blend, let into, let old = current, let from = Analyzer.grid(old) {
            var ratio = from.bpmEnd * Double(other.rate) / into.bpm
            while ratio > 1.5 { ratio /= 2 }
            while ratio < 0.67 { ratio *= 2 }
            if abs(ratio - 1) < 0.07 {
                d.rate = Float(ratio)
                let beat = 60 / from.bpmEnd
                var wait = (from.last - other.position).truncatingRemainder(dividingBy: beat)
                if wait < 0 { wait += beat }
                delay = wait / Double(other.rate)
                begin = into.first
                if fade >= 8 { length = min(18, max(9, 32 * 60 / from.bpmEnd)) }
            }
        }
        d.pitch.bypass = !blend; other.pitch.bypass = !blend
        d.schedule(from: begin)
        d.mixer.outputVolume = blend ? 0 : d.gain
        d.bass(cut: nil)
        if blend {
            lastStyle = (lastStyle + Int.random(in: 1...3)) % 4     // never the same twice in a row
            mix = (0, length, lastStyle)
        }
        if delay > 0 { d.node.play(at: AVAudioTime(hostTime: mach_absolute_time() + AVAudioTime.hostTime(forSeconds: delay))) }
        else { d.node.play() }
        current = song; playing = true; clock.time = 0; publish()
    }

    func next(fade: Double? = nil) {
        let list = upNext
        guard let song = list.first ?? (repeatMode == 1 ? order.first : nil) else { pause(); return }
        if queue.first == song { queue.removeFirst() }
        start(song, fade: fade ?? (autoMix && playing ? 4 : 0))
    }
    func previous() {
        if deck.position > 3 { seek(0); return }
        if let current, let i = order.firstIndex(of: current), i > 0 { start(order[i - 1], fade: 0) } else { seek(0) }
    }
    func toggle() { playing ? pause() : resume() }
    private func startEngine() -> Bool {
        if !engine.isRunning { engine.prepare(); try? engine.start() }
        if !engine.isRunning { problem = "Audio couldn't start. Close other audio apps and try again." }
        return engine.isRunning
    }
    func pause() { finishMix(); deck.node.pause(); playing = false; publish() }
    func resume() {
        guard current != nil else { if let s = songs.first { play(s, in: songs) }; return }
        if !engine.isRunning { let at = clock.time; guard startEngine() else { return }; deck.schedule(from: at) }
        deck.node.play(); playing = true; publish()
    }
    func seek(_ to: Double) {
        finishMix()
        deck.schedule(from: to); if playing { deck.node.play() }
        clock.time = to; publish()
    }

    private func finishMix() {
        guard mix != nil else { return }
        mix = nil
        other.node.stop(); deck.mixer.outputVolume = deck.gain; deck.bass(cut: nil); other.bass(cut: nil)
    }

    private func tick() {
        guard playing else { return }
        ticks += 1
        if let end = sleepAt, Date() >= end { sleepAt = nil; pause(); return }
        if var m = mix {
            m.t += 0.05; mix = m
            let x = min(1, m.t / m.length)
            var out = cos(x * .pi / 2), into = sin(x * .pi / 2)
            switch m.style {
            case 1:     // bass swap
                out = x < 0.5 ? 1 : cos((x - 0.5) * .pi); into = sin(min(1, x * 1.6) * .pi / 2)
                other.bass(cut: x > 0.5 ? 250 : nil); deck.bass(cut: x < 0.5 ? 250 : nil)
            case 2:     // filter sweep
                other.bass(cut: Float(30 * pow(50, x)))
            case 3:     // slow wash
                let s = x * x * (3 - 2 * x)
                out = cos(s * .pi / 2); into = sin(s * .pi / 2)
            default: break
            }
            other.mixer.outputVolume = Float(out) * other.gain; deck.mixer.outputVolume = Float(into) * deck.gain
            if x >= 1 { finishMix() }
        }
        let at = deck.position, total = deck.duration
        if ticks % 4 == 0 { clock.time = min(at, total) }
        if ticks % 40 == 0, autoMix, let next = upNext.first { _ = Analyzer.grid(next) }
        if mix == nil, deck.rate != 1 {      // drift back to the song's own tempo
            deck.rate = abs(deck.rate - 1) < 0.002 ? 1 : deck.rate + (deck.rate > 1 ? -0.0006 : 0.0006)
            if deck.rate == 1 { deck.pitch.bypass = true }      // back to untouched audio
        }
        if repeatMode == 2 { if at >= total - 0.15 { seek(0) }; return }
        guard mix == nil, total > 0 else { return }
        var end = total
        if autoMix, total > 40, let current, let g = Analyzer.grid(current) { end = max(total - 30, min(total, g.end)) }
        if autoMix, total > 30, at >= end - 10, !upNext.isEmpty { next(fade: min(10, max(2, total - at))) }
        else if at >= total - 0.15 { next(fade: 0) }
    }

    // MARK: system
    private func remote() {
        let r = MPRemoteCommandCenter.shared()
        r.playCommand.addTarget { [weak self] _ in self?.resume(); return .success }
        r.pauseCommand.addTarget { [weak self] _ in self?.pause(); return .success }
        r.togglePlayPauseCommand.addTarget { [weak self] _ in self?.toggle(); return .success }
        r.nextTrackCommand.addTarget { [weak self] _ in self?.next(); return .success }
        r.previousTrackCommand.addTarget { [weak self] _ in self?.previous(); return .success }
        r.changePlaybackPositionCommand.addTarget { [weak self] e in
            if let e = e as? MPChangePlaybackPositionCommandEvent { self?.seek(e.positionTime) }
            return .success
        }
        let n = NotificationCenter.default
        n.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            guard let self, self.playing else { return }
            let at = self.clock.time
            if self.startEngine() { self.deck.schedule(from: at); self.deck.node.play() } else { self.playing = false }
        }
        n.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            if note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue { self?.pause() }
        }
        n.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            if note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue { self?.pause() }
        }
    }
    private func publish() {
        guard let s = current else { return }
        var info: [String: Any] = [MPMediaItemPropertyTitle: s.title, MPMediaItemPropertyArtist: s.artist,
            MPMediaItemPropertyPlaybackDuration: duration, MPNowPlayingInfoPropertyElapsedPlaybackTime: deck.position,
            MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0]
        if let art = s.art { info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: art.size) { _ in art } }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    // MARK: library
    @MainActor func reload() async {
        let types = ["mp3", "m4a", "aac", "wav", "flac", "aiff"]
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        var found: [Song] = []
        for url in files where types.contains(url.pathExtension.lowercased()) {
            var s = Song(id: url.lastPathComponent, url: url, title: url.deletingPathExtension().lastPathComponent)
            let asset = AVURLAsset(url: url)
            for item in (try? await asset.load(.commonMetadata)) ?? [] {
                if item.commonKey == .commonKeyTitle, let v = try? await item.load(.stringValue) { s.title = v }
                if item.commonKey == .commonKeyArtist, let v = try? await item.load(.stringValue) { s.artist = v }
                if item.commonKey == .commonKeyAlbumName, let v = try? await item.load(.stringValue) { s.album = v }
                if item.commonKey == .commonKeyArtwork, let d = try? await item.load(.dataValue),
                   let art = UIImage(data: d)?.preparingThumbnail(of: CGSize(width: 600, height: 600)) { s.art = art; s.colors = art.palette }
            }
            for item in (try? await asset.load(.metadata)) ?? [] where item.identifier == .iTunesMetadataUserGenre || item.identifier == .id3MetadataContentType {
                if let v = try? await item.load(.stringValue) { s.genre = v }
            }
            let tags = await Task.detached(priority: .userInitiated) { Tags(url: url) }.value
            s.title = tags.title ?? s.title; s.artist = tags.artist ?? s.artist
            s.album = tags.album ?? s.album; s.genre = tags.genre ?? s.genre
            if s.art == nil, let d = tags.art, let art = UIImage(data: d)?.preparingThumbnail(of: CGSize(width: 600, height: 600)) {
                s.art = art; s.colors = art.palette
            }
            // untagged "Artist - Title" file names still read nicely
            let parts = s.title.components(separatedBy: " - ")
            if s.artist == "Unknown Artist", parts.count == 2 { s.artist = parts[0]; s.title = parts[1] }
            if let f = try? AVAudioFile(forReading: url) {
                let info = f.fileFormat.streamDescription.pointee
                if [kAudioFormatLinearPCM, kAudioFormatFLAC, kAudioFormatAppleLossless].contains(info.mFormatID) {
                    let khz = info.mSampleRate / 1000
                    let bits = info.mBitsPerChannel > 0 ? "\(info.mBitsPerChannel)-bit · " : ""
                    s.quality = "Lossless · \(bits)\(khz.formatted(.number.precision(.fractionLength(0...1)))) kHz"
                }
            }
            found.append(s)
        }
        songs = found.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }
    @MainActor func add(_ urls: [URL]) async {
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            try? FileManager.default.copyItem(at: url, to: folder.appendingPathComponent(url.lastPathComponent))
            if scoped { url.stopAccessingSecurityScopedResource() }
        }
        await reload()
    }
}

extension UIImage {
    // four colours from the corners of the cover
    var palette: [Color] {
        var px = [UInt8](repeating: 0, count: 16)
        guard let cg = cgImage, let ctx = CGContext(data: &px, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return [.brown, .indigo, .black, .gray] }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 2, height: 2))
        return (0..<4).map { i in Color(red: Double(px[i * 4]) / 255, green: Double(px[i * 4 + 1]) / 255, blue: Double(px[i * 4 + 2]) / 255) }
    }
}
