import Foundation

// Reads the tags and cover art that iOS skips in FLAC and WAV (and ID3 generally).
struct Tags {
    var title, artist, album, genre: String?
    var art: Data?

    init(url: URL) {
        guard let d = try? Data(contentsOf: url, options: .mappedIfSafe), d.count > 16 else { return }
        if d.starts(with: Array("fLaC".utf8)) { flac(d) }
        else if d.starts(with: Array("RIFF".utf8)) { wav(d) }
        else if d.starts(with: Array("ID3".utf8)) { id3(d) }
    }
    private func be(_ d: Data, _ at: Int, _ n: Int) -> Int { (0..<n).reduce(0) { $0 << 8 | Int(d[at + $1]) } }
    private func le(_ d: Data, _ at: Int) -> Int { (0..<4).reversed().reduce(0) { $0 << 8 | Int(d[at + $1]) } }
    private func take(_ d: Data, _ at: Int, _ n: Int) -> Data? { at >= 0 && n >= 0 && at + n <= d.count ? d.subdata(in: at..<at + n) : nil }

    private mutating func set(_ key: String, _ value: String?) {
        guard let v = value?.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters)), !v.isEmpty else { return }
        switch key.uppercased() {
        case "TITLE", "INAM", "TIT2": title = v
        case "ARTIST", "IART", "TPE1": artist = v
        case "ALBUM", "IPRD", "TALB": album = v
        case "GENRE", "IGNR", "TCON": genre = v
        default: break
        }
    }
    private mutating func flac(_ d: Data) {
        var at = 4
        while at + 4 <= d.count {
            let head = Int(d[at]), size = be(d, at + 1, 3)
            guard let block = take(d, at + 4, size) else { return }
            if head & 0x7F == 4, block.count > 8 {
                var p = 4 + le(block, 0)
                guard p + 4 <= block.count else { return }
                let count = le(block, p); p += 4
                for _ in 0..<min(count, 200) {
                    guard p + 4 <= block.count, let raw = take(block, p + 4, le(block, p)) else { break }
                    p += 4 + raw.count
                    let pair = String(decoding: raw.prefix(2000), as: UTF8.self).split(separator: "=", maxSplits: 1)
                    if pair.count == 2 { set(String(pair[0]), String(pair[1])) }
                }
            }
            if head & 0x7F == 6, art == nil { picture(block) }
            if head & 0x80 != 0 { return }
            at += 4 + size
        }
    }
    private mutating func picture(_ b: Data) {
        guard b.count > 32 else { return }
        var p = 8 + be(b, 4, 4)
        guard p + 4 <= b.count else { return }
        p += 4 + be(b, p, 4) + 16
        guard p + 4 <= b.count else { return }
        art = take(b, p + 4, be(b, p, 4))
    }
    private mutating func wav(_ d: Data) {
        var at = 12
        while at + 8 <= d.count {
            let name = String(decoding: d.subdata(in: at..<at + 4), as: UTF8.self), size = le(d, at + 4)
            if name.lowercased() == "id3 ", let c = take(d, at + 8, size) { id3(c) }
            if name == "LIST", size > 4, let c = take(d, at + 8, size), c.starts(with: Array("INFO".utf8)) {
                var p = 4
                while p + 8 <= c.count {
                    let key = String(decoding: c.subdata(in: p..<p + 4), as: UTF8.self), n = le(c, p + 4)
                    guard let v = take(c, p + 8, n) else { break }
                    set(key, String(data: v, encoding: .utf8) ?? String(data: v, encoding: .isoLatin1))
                    p += 8 + n + n % 2
                }
            }
            at += 8 + size + size % 2
        }
    }
    private mutating func id3(_ d: Data) {
        guard d.count > 10 else { return }
        let version = d[3]
        func safe(_ at: Int) -> Int { (0..<4).reduce(0) { $0 << 7 | Int(d[at + $1] & 0x7F) } }
        var p = 10
        let end = min(d.count, 10 + safe(6))
        while p + 10 <= end {
            let key = String(decoding: d.subdata(in: p..<p + 4), as: UTF8.self)
            let n = version == 4 ? safe(p + 4) : be(d, p + 4, 4)
            guard n > 1, let body = take(d, p + 10, n) else { return }
            if key == "APIC" {
                if let start = body.range(of: Data([0xFF, 0xD8, 0xFF]))?.lowerBound ?? body.range(of: Data([0x89, 0x50, 0x4E, 0x47]))?.lowerBound {
                    art = body.subdata(in: start..<body.endIndex)
                }
            } else if key.hasPrefix("T") {
                let encodings: [String.Encoding] = [.isoLatin1, .utf16, .utf16BigEndian, .utf8]
                if body[0] < 4 { set(key, String(data: body.subdata(in: 1..<body.count), encoding: encodings[Int(body[0])])) }
            }
            p += 10 + n
        }
    }
}
