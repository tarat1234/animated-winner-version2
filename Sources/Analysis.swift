import AVFoundation

struct BeatGrid: Codable { var bpm, first, bpmEnd, last, end, gain: Double }

// Listens to both ends of a song once, in the background, and remembers the result.
enum Analyzer {
    private static var cache = (UserDefaults.standard.data(forKey: "grids")).flatMap { try? JSONDecoder().decode([String: BeatGrid].self, from: $0) } ?? [:]
    private static var busy = Set<String>()

    static func grid(_ song: Song) -> BeatGrid? {
        if let g = cache[song.id] { return g }
        if busy.insert(song.id).inserted {
            let url = song.url, id = song.id
            Task.detached(priority: .utility) {
                let found = analyze(url)
                DispatchQueue.main.async {
                    guard let found else { return }
                    cache[id] = found
                    UserDefaults.standard.set(try? JSONEncoder().encode(cache), forKey: "grids")
                }
            }
        }
        return nil
    }
    private static func analyze(_ url: URL) -> BeatGrid? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let total = Double(file.length) / file.processingFormat.sampleRate
        guard total > 40, let head = listen(file, from: 0), let tail = listen(file, from: total - 30) else { return nil }
        return BeatGrid(bpm: head.bpm, first: head.beat, bpmEnd: tail.bpm, last: total - 30 + tail.beat,
                        end: total - 30 + tail.end, gain: min(1, max(0.55, 0.14 / max(0.01, (head.level + tail.level) / 2))))
    }
    private static func listen(_ file: AVAudioFile, from: Double) -> (bpm: Double, beat: Double, end: Double, level: Double)? {
        let rate = file.processingFormat.sampleRate, hop = AVAudioFrameCount(rate / 100)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: hop) else { return nil }
        file.framePosition = AVAudioFramePosition(from * rate)
        var energy: [Double] = []
        while energy.count < 3000, file.framePosition < file.length {
            guard (try? file.read(into: buffer, frameCount: hop)) != nil, buffer.frameLength > 0, let data = buffer.floatChannelData else { break }
            var sum: Float = 0
            for i in 0..<Int(buffer.frameLength) { sum += data[0][i] * data[0][i] }
            energy.append(Double((sum / Float(buffer.frameLength)).squareRoot()))
        }
        guard energy.count > 1000, let peak = energy.max(), peak > 0 else { return nil }
        let on = energy.indices.map { $0 == 0 ? 0 : max(0, energy[$0] - energy[$0 - 1]) }
        var best = 0.0, coarse = 0.0
        for lag in 34...100 {
            var s = 0.0
            for i in lag..<on.count { s += on[i] * on[i - lag] }
            let octave = log2(6000 / Double(lag) / 120) / 0.9
            s *= exp(-0.5 * octave * octave) / Double(on.count - lag)
            if s > best { best = s; coarse = 6000 / Double(lag) }
        }
        guard coarse > 0 else { return nil }
        var strongest = -1.0, bpm = coarse, beat = 0.0
        for b in stride(from: coarse - 2, through: coarse + 2, by: 0.1) {
            let period = 6000 / b
            for phase in 0..<Int(period) {
                var s = 0.0, k = 0.0, i = Double(phase)
                while i < Double(on.count) { s += on[Int(i)]; i += period; k += 1 }
                if s / k > strongest { strongest = s / k; bpm = b; beat = Double(phase) / 100 }
            }
        }
        let end = Double((energy.lastIndex { $0 > peak * 0.1 } ?? energy.count - 1) + 1) / 100
        return (bpm, beat, end, energy.reduce(0, +) / Double(energy.count))
    }
}
